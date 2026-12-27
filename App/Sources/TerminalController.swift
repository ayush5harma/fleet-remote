import FleetRemoteKit
import Network
import Observation
import SwiftTerm
import UIKit

/// One attached pane: the terminal view, the connection behind it, and the loop
/// that attaches again whenever that connection is lost.
@MainActor @Observable
final class TerminalController {
    enum Phase: Equatable {
        case connecting
        case live
        /// tmux keeps running on the host, so this is an interruption, not a loss.
        case interrupted(String)
        case ended(String)
    }

    /// Something the terminal wants to do that the user has to agree to first.
    enum Question: Equatable {
        case paste(String, LinesToPaste)
        case open(OutsideLink)
    }

    let route: PaneRoute
    private(set) var phase: Phase = .connecting
    var question: Question?
    /// Shown for a few seconds.
    private(set) var note: String?
    private(set) var controlIsDown = false
    /// Kept here and not in the SwiftUI view, so that the screen's contents
    /// survive a change between the narrow and the wide layout.
    @ObservationIgnored let view: AskingTerminalView

    @ObservationIgnored private let host: HostModel
    @ObservationIgnored private var relay: TerminalRelay?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var networkWatch: Task<Void, Never>?
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var input: AsyncStream<Input>.Continuation?
    @ObservationIgnored private var size = TerminalSize(columns: 80, rows: 24)

    private enum Input: Sendable {
        case bytes([UInt8])
        case resize(TerminalSize)
    }

    init(host: HostModel, route: PaneRoute) {
        self.host = host
        self.route = route
        view = AskingTerminalView(frame: .zero, font: .monospacedSystemFont(ofSize: Self.fontSize, weight: .regular))
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        view.overrideUserInterfaceStyle = .dark
        view.keyboardAppearance = .dark
        if UIAccessibility.isReduceMotionEnabled { view.setCursorStyle(.steadyBlock) }
        // The app has a key row of its own.
        view.inputAccessoryView = nil
        view.accessibilityIdentifier = "terminal"
        view.ask = { [weak self] in self?.question = .paste($0, $1) }
        let relay = TerminalRelay(controller: self)
        self.relay = relay
        view.terminalDelegate = relay
        NotificationCenter.default.addObserver(
            relay, selector: #selector(TerminalRelay.controlWasUsed), name: .terminalViewControlModifierReset, object: view)
    }

    /// Called when the view has a size, so that tmux draws once and at the
    /// right one.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in await self?.run() }
        networkWatch = Task { [weak self] in
            let monitor = NWPathMonitor()
            var first = true
            for await path in monitor {
                // The first report only describes the present.
                if first { first = false; continue }
                if path.status == .satisfied { self?.checkConnection() }
            }
        }
    }

    func stop() {
        loop?.cancel()
        networkWatch?.cancel()
        pause?.cancel()
        input?.finish()
        closeView()
    }

    /// SwiftTerm refuses while the GPU still draws a frame, and asks to be told
    /// again.
    private func closeView() {
        guard !view.updateUiClosed() else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            closeView()
        }
    }

    func retry() {
        guard case .ended = phase else { pause?.cancel(); return }
        loop?.cancel()
        loop = Task { [weak self] in await self?.run() }
    }

    /// After a change of network or a return to the app: a socket can look open
    /// and lead nowhere.
    func checkConnection() {
        switch phase {
        case .live: Task { [client = host.client] in _ = await client?.checkAlive() }
        case .interrupted: pause?.cancel()
        case .connecting, .ended: break
        }
    }

    private func run() async {
        var attempt = 0
        phase = .connecting
        while !Task.isCancelled {
            do {
                guard let client = host.client else { throw SSHFailure.closed }
                let terminal = try await client.attach(to: route.pane, source: route.source, fullScreen: true, size: size)
                guard !Task.isCancelled else { return await terminal.close() }
                // Modes left on by the lost connection, such as mouse reports,
                // would garble the new one.
                if attempt > 0 { view.resetToInitialState() }
                attempt = 0
                phase = .live
                DevelopmentLog.note("Terminal attached")
                try await relay(terminal)
                guard !Task.isCancelled else { return }
                phase = .ended(
                    terminal.exitStatus == 0
                        ? "The terminal was detached or its session ended." : "tmux could not open this pane. It may be gone.")
                return
            } catch let failure as SSHFailure where failure.needsTheUser {
                phase = .ended(failure.localizedDescription)
                return
            } catch {
                guard !Task.isCancelled else { return }
                phase = .interrupted(error.localizedDescription)
                DevelopmentLog.note("Terminal interrupted: \(error)")
                attempt += 1
                let delay = Duration.seconds(min(1 << min(attempt - 1, 4), 15))
                let pause = Task { _ = try? await Task.sleep(for: delay) }
                self.pause = pause
                await withTaskCancellationHandler { await pause.value } onCancel: { pause.cancel() }
            }
        }
    }

    private func relay(_ terminal: any SSHTerminal) async throws {
        // One queue and one reader: separate tasks per keystroke could overtake
        // each other. It exists only while live, so that nothing typed at a
        // frozen screen arrives later in a place the user cannot see.
        let (stream, input) = AsyncStream.makeStream(of: Input.self)
        self.input = input
        let writer = Task {
            for await item in stream {
                switch item {
                case .bytes(let bytes): try? await terminal.send(bytes)
                case .resize(let size): try? await terminal.resize(to: size)
                }
            }
        }
        // The view may have changed size while this was connecting.
        input.yield(.resize(size))
        defer {
            input.finish()
            writer.cancel()
            self.input = nil
        }
        try await withTaskCancellationHandler {
            for try await bytes in terminal.output { view.feed(byteArray: bytes[...]) }
        } onCancel: {
            Task { await terminal.close() }
        }
    }

    // MARK: Input

    func send(_ bytes: [UInt8]) { input?.yield(.bytes(bytes)) }

    func resized(columns: Int, rows: Int) {
        let new = TerminalSize(columns: columns, rows: rows)
        guard new != size else { return }
        size = new
        input?.yield(.resize(new))
    }

    func toggleControl() {
        controlIsDown.toggle()
        view.controlModifier = controlIsDown
    }

    fileprivate func controlWasUsed() { controlIsDown = false }

    // MARK: Asking first

    func paste(_ text: String) { view.pasteOrAsk(text) }

    func agree(to question: Question) {
        switch question {
        case .paste(let text, _): view.pasteText(text)
        case .open(let link): UIApplication.shared.open(link.url)
        }
    }

    fileprivate func hostCopied(_ content: Data) {
        switch HostCopy.decide(content, allowed: UserDefaults.standard.bool(forKey: Setting.hostMayCopy)) {
        case .copy(let text):
            UIPasteboard.general.string = text
            show("The host copied text to this device's clipboard.")
        case .notAllowed:
            show("The host tried to copy text to this device. You can allow it in Terminal Options.")
        case .tooLarge: show("The host tried to copy too much text to this device.")
        case .notText: break
        }
    }

    private func show(_ text: String) {
        note = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.note == text { self?.note = nil }
        }
    }

    // MARK: Text size

    private static let fontKey = "terminalFontSize"
    static var fontSize: CGFloat {
        let saved = UserDefaults.standard.double(forKey: fontKey)
        return saved == 0 ? 12 : min(max(saved, 7), 28)
    }

    func changeFontSize(by step: CGFloat) {
        let size = min(max(Self.fontSize + step, 7), 28)
        UserDefaults.standard.set(Double(size), forKey: Self.fontKey)
        view.font = .monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

enum Setting {
    static let hostMayCopy = "hostMayCopy"
    static let coversTerminal = "coversTerminal"
}

/// Stops text that would run by itself on its way to the host. Everything that
/// can carry several lines at once ends in one of these two methods: the key
/// row, Cmd-V, the edit menu, and text the keyboard inserts in one piece.
final class AskingTerminalView: TerminalView {
    var ask: ((String, LinesToPaste) -> Void)?

    func pasteOrAsk(_ text: String) {
        if let lines = LinesToPaste(text) { ask?(text, lines) } else { pasteText(text) }
    }

    override func paste(_ sender: Any?) {
        if let text = UIPasteboard.general.string { pasteOrAsk(text) }
    }

    override func insertText(_ text: String) {
        // A single character is a key: Return has to stay Return.
        if text.count > 1, let lines = LinesToPaste(text) { ask?(text, lines) } else { super.insertText(text) }
    }
}

/// SwiftTerm's delegate, apart from the controller to keep that free of the
/// callbacks this app has no use for.
@MainActor
private final class TerminalRelay: NSObject, TerminalViewDelegate {
    private weak var controller: TerminalController?

    init(controller: TerminalController) {
        self.controller = controller
    }

    @objc func controlWasUsed() { controller?.controlWasUsed() }

    func send(source: TerminalView, data: ArraySlice<UInt8>) { controller?.send(Array(data)) }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        controller?.resized(columns: newCols, rows: newRows)
    }

    /// A program can put any text and any scheme in a link; only web pages leave
    /// the app, and only once the user saw where they lead.
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        if let link = OutsideLink(request.link) { controller?.question = .open(link) }
    }

    /// Text copied in tmux on the host arrives here. The other direction stays
    /// off: a program on the host must not read this device's clipboard.
    func clipboardCopy(source: TerminalView, content: Data) {
        controller?.hostCopied(content)
    }
    func clipboardRead(source: TerminalView) -> Data? { nil }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func bell(source: TerminalView) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
