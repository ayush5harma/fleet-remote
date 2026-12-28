import FleetRemoteKit
import Network
import Observation
import SwiftTerm
import SwiftUI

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
    let host: HostModel
    /// The pane in front. It starts as the route's and follows the window, which
    /// anyone attached to it can change.
    private(set) var pane: RemotePane.ID
    private(set) var window: WindowPanes?
    private(set) var inputMode: InputMode
    private(set) var isSending = false
    private(set) var phase: Phase = .connecting
    var question: Question?
    /// Shown for a few seconds.
    private(set) var note: String?
    private(set) var controlIsDown = false
    /// Kept here and not in the SwiftUI view, so that the screen's contents
    /// survive a change between the narrow and the wide layout.
    @ObservationIgnored let view: AskingTerminalView
    @ObservationIgnored let places = NSHashTable<UIView>.weakObjects()
    @ObservationIgnored private var painted: [Bool] = []

    @ObservationIgnored private var relay: TerminalRelay?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var networkWatch: Task<Void, Never>?
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var input: AsyncStream<Input>.Continuation?
    @ObservationIgnored private var size = TerminalSize(columns: 80, rows: 24)
    /// The keys and the message field, put away to read. Here and not on the
    /// screen, which a fold or a resize makes anew.
    var controlsAreHidden = false
    /// What had the keyboard left the window: a turn or a fold that changes the
    /// width's class makes the screen anew, and nothing would focus it.
    @ObservationIgnored private var hadKeyboard = false
    /// Whether Terminal Options is open. A screen made anew by a turn (a large
    /// iPhone, on its side, has two columns) closed a sheet of its own.
    var showsOptions = false
    /// Every message field made. A change between the narrow and the wide layout
    /// makes several, so the composer is the one that is on screen.
    @ObservationIgnored let composers = NSHashTable<UITextView>.weakObjects()
    var composer: UITextView? { composers.allObjects.first { $0.window != nil } }
    /// What the user wants to see, for when the terminal attaches again.
    @ObservationIgnored private var wantsFullScreen: Bool
    /// Counts the questions about the window, so that a slow answer to an old
    /// one does not undo what a newer one said.
    @ObservationIgnored private var questionsAsked = 0
    @ObservationIgnored private var leaving: Task<Void, Never>?

    private enum Input: Sendable {
        case bytes([UInt8])
        case resize(TerminalSize)
    }

    init(host: HostModel, route: PaneRoute) {
        self.host = host
        self.route = route
        pane = route.pane
        wantsFullScreen = Setting.opensFullScreen.isOn
        window = host.listing?.window(around: route.pane, zoomed: Setting.opensFullScreen.isOn)
        inputMode = InputMode.initial(for: host.listing?.panes.first { $0.id == route.pane }) {
            Setting.inputMode(on: host.id, agent: $0)
        }
        view = AskingTerminalView(frame: .zero, font: .monospacedSystemFont(ofSize: Self.savedFontSize, weight: .regular))
        // A program's own colours were chosen for some other background: the
        // view moves the ones that would not read.
        view.minimumContrastRatio = 4.5
        // The 256 colours as every terminal has them, not mixed from the 16.
        view.ansi256PaletteStrategy = .xterm
        if UIAccessibility.isReduceMotionEnabled { view.setCursorStyle(.steadyBlock) }
        // The app has a key row of its own.
        view.inputAccessoryView = nil
        view.accessibilityIdentifier = "terminal"
        view.ask = { [weak self] in self?.question = .paste($0, $1) }
        view.takesKeys = inputMode == .keys
        view.leftWithKeyboard = { [weak self] in self?.keyboardLeftTheWindow() }
        let relay = TerminalRelay(controller: self)
        self.relay = relay
        view.terminalDelegate = relay
        paint(dark: true, highContrast: false)
        NotificationCenter.default.addObserver(
            relay, selector: #selector(TerminalRelay.controlWasUsed), name: .terminalViewControlModifierReset, object: view)
    }

    /// Colours the terminal. The screen says which, and says it again when the
    /// system's appearance or its contrast changes.
    func paint(dark: Bool, highContrast: Bool) {
        let look = [dark, highContrast]
        guard look != painted else { return }
        painted = look
        let traits = UITraitCollection {
            $0.userInterfaceStyle = dark ? .dark : .light
            $0.accessibilityContrast = highContrast ? .high : .normal
        }
        func color(_ resource: ColorResource) -> UIColor { UIColor(resource: resource).resolvedColor(with: traits) }
        view.overrideUserInterfaceStyle = traits.userInterfaceStyle
        view.keyboardAppearance = dark ? .dark : .light
        view.installColors(
            (dark ? TerminalPalette.dark : TerminalPalette.light).colors.map { hex in
                // 0...255 to 0...65535.
                func part(_ shift: UInt32) -> UInt16 { UInt16(hex >> shift & 255) * 257 }
                return SwiftTerm.Color(red: part(16), green: part(8), blue: part(0))
            })
        view.nativeForegroundColor = color(.terminalText)
        // Not backgroundColor as well: the view then draws default cells black.
        view.nativeBackgroundColor = color(.terminalGround)
        view.caretColor = color(.accent)
        view.selectedTextBackgroundColor = color(.accent).withAlphaComponent(0.35)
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
        leaving?.cancel()
        loop?.cancel()
        networkWatch?.cancel()
        pause?.cancel()
        settling?.cancel()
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

    // MARK: Leaving the app

    /// tmux gives a window one size and one zoom, so while this stays attached
    /// the host is stuck with the phone's. iOS lets the app run for about half a
    /// minute after the user leaves; a short look at another app should not
    /// cost a reconnection.
    private static let staysAttached = Duration.seconds(15)

    func appLeft() {
        guard loop != nil, leaving == nil else { return }
        if case .ended = phase { return }
        let time = BackgroundTime { [weak self] in self?.detach() }
        leaving = Task { [weak self] in
            defer { time.end() }
            try? await Task.sleep(for: Self.staysAttached)
            guard !Task.isCancelled else { return }
            self?.detach()
            // The goodbye has to be on its way before iOS stops the app.
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Lets go of the terminal and keeps everything else, for `appReturned`.
    private func detach() {
        loop?.cancel()
        loop = nil
        phase = .connecting
        DevelopmentLog.note("Detached while away")
    }

    func appReturned() {
        leaving?.cancel()
        leaving = nil
        guard loop == nil, networkWatch != nil else { return checkConnection() }
        view.resetToInitialState()
        loop = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        var attempt = 0
        phase = .connecting
        while !Task.isCancelled {
            do {
                guard let client = host.client else { throw SSHFailure.closed }
                let terminal = try await client.attach(
                    to: pane, source: route.source, fullScreen: wantsFullScreen, size: size)
                guard !Task.isCancelled else { return await terminal.close() }
                // Modes left on by the lost connection, such as mouse reports,
                // would garble the new one.
                if attempt > 0 { view.resetToInitialState() }
                attempt = 0
                phase = .live
                DevelopmentLog.note("Terminal attached")
                // The list may still be waiting before it tries once more.
                host.askSoonIfUnreachable()
                try await relay(terminal)
                guard !Task.isCancelled else { return }
                phase = .ended(
                    terminal.exitStatus == 0
                        ? "The terminal was detached or its session ended." : "This pane could not be opened. It may be gone.")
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
        var watcher: Task<Void, Never>?
        defer {
            input.finish()
            writer.cancel()
            watcher?.cancel()
            self.input = nil
        }
        try await withTaskCancellationHandler {
            for try await bytes in terminal.output {
                view.feed(byteArray: bytes[...])
                // Not before tmux has drawn: until then it is still zooming.
                if watcher == nil { watcher = Task { [weak self] in await self?.watchWindow() } }
            }
        } onCancel: {
            Task { await terminal.close() }
        }
    }

    // MARK: Panes

    var shownPane: RemotePane? { host.listing?.panes.first { $0.id == pane } }

    var title: String {
        shownPane?.displayTitle ?? (pane == route.pane ? route.title : "Pane \(window?.position ?? 1)")
    }

    func control(_ control: PaneControl, pane target: RemotePane.ID? = nil) {
        switch control {
        case .showOnly: wantsFullScreen = true
        case .showAll: wantsFullScreen = false
        case .look, .select: break
        }
        Task {
            do {
                try await ask(control, target ?? pane)
            } catch HostClient.Failure.paneNotFound {
                await look()
            } catch {
                show("That did not reach the Mac. \(error.localizedDescription)")
            }
        }
    }

    private func watchWindow() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(4))
        }
    }

    private func look() async {
        // The pane may have closed; the window is then found by another one.
        for id in [pane] + (window?.panes ?? []).filter({ $0 != pane }) {
            do {
                try await ask(.look, id)
                return
            } catch HostClient.Failure.paneNotFound {
                continue
            } catch {
                return
            }
        }
        window = nil
    }

    private func ask(_ control: PaneControl, _ target: RemotePane.ID) async throws {
        guard let client = host.client else { throw SSHFailure.closed }
        questionsAsked += 1
        let question = questionsAsked
        let answer = try await client.control(control, pane: target)
        guard question == questionsAsked, !Task.isCancelled else { return }
        if window != answer { window = answer }
        guard pane != answer.active else { return }
        pane = answer.active
        use(InputMode.initial(for: shownPane) { Setting.inputMode(on: host.id, agent: $0) })
    }

    // MARK: Input

    func send(_ bytes: [UInt8]) { input?.yield(.bytes(bytes)) }

    func press(_ key: TerminalKey) { send(key.bytes) }

    /// The message field belongs to the pane it names.
    var draft: String {
        get { host.drafts[pane] ?? "" }
        set { host.drafts[pane] = newValue.isEmpty ? nil : newValue }
    }

    /// An answer to a program that waits for one.
    func reply(_ reply: QuickReply) {
        deliver { [pane] in try await $0.press(reply, in: pane) }
    }

    func sendDraft() {
        guard !isSending, let message = ComposedMessage(draft) else { return }
        isSending = true
        let (target, sent) = (pane, draft)
        deliver {
            try await $0.type(message, into: target)
        } done: { arrived in
            self.isSending = false
            // What was not sent stays in the field, and so does what was
            // written in the meantime.
            if arrived, self.host.drafts[target] == sent { self.host.drafts[target] = nil }
        }
    }

    /// Goes on when the user leaves the terminal meanwhile.
    private func deliver(
        _ body: @escaping @Sendable (HostClient) async throws -> Void, done: @escaping (Bool) -> Void = { _ in }
    ) {
        Task {
            do {
                guard let client = host.client else { throw SSHFailure.closed }
                try await body(client)
                done(true)
            } catch HostClient.Failure.mayHaveArrived {
                show(HostClient.Failure.mayHaveArrived.localizedDescription)
                done(false)
            } catch {
                show("Not sent. \(error.localizedDescription)")
                done(false)
            }
        }
    }

    /// The user's choice, remembered for this host and kind of pane.
    func choose(_ mode: InputMode) {
        Setting.setInputMode(mode, on: host.id, agent: shownPane?.runsAgent == true)
        use(mode)
    }

    /// The keyboard passes straight from the terminal to the message field and
    /// back. If it closed in between, the terminal would change size twice.
    private func use(_ mode: InputMode) {
        guard inputMode != mode else { return }
        let wasTyping = isTyping
        view.takesKeys = mode == .keys
        if wasTyping, mode == .keys { _ = view.becomeFirstResponder() }
        inputMode = mode
        guard mode == .composer else { return }
        guard wasTyping else { return }
        Task {
            // The field exists only after the next layout.
            for _ in 0..<10 where composer?.window == nil { try? await Task.sleep(for: .milliseconds(20)) }
            if inputMode == .composer, composer?.becomeFirstResponder() != true { _ = view.resignFirstResponder() }
        }
    }

    private var isTyping: Bool { view.isFirstResponder || composer?.isFirstResponder == true }

    func startTyping() {
        if inputMode == .keys {
            _ = view.becomeFirstResponder()
        } else if let composer {
            composer.becomeFirstResponder()
        } else {
            Task {
                // The field exists only after the next layout.
                for _ in 0..<10 where composer == nil { try? await Task.sleep(for: .milliseconds(20)) }
                composer?.becomeFirstResponder()
            }
        }
    }

    func toggleKeyboard() {
        if isTyping { closeKeyboard() } else { startTyping() }
    }

    func keyboardLeftTheWindow() {
        hadKeyboard = true
        // After the change of layout, when the new screen may be there already.
        Task { giveKeyboardBack() }
    }

    /// Called again by whatever comes on screen later.
    func giveKeyboardBack() {
        guard hadKeyboard, !controlsAreHidden else { return }
        if inputMode == .keys {
            guard view.window != nil, view.becomeFirstResponder() else { return }
        } else {
            guard composer?.becomeFirstResponder() == true else { return }
        }
        hadKeyboard = false
    }

    func closeKeyboard() {
        hadKeyboard = false
        _ = view.resignFirstResponder()
        composer?.resignFirstResponder()
    }

    func resized(columns: Int, rows: Int) {
        let new = TerminalSize(columns: columns, rows: rows)
        guard new != size else { return }
        size = new
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settlesAfter)
            guard !Task.isCancelled, let self else { return }
            input?.yield(.resize(size))
        }
    }

    /// A layout can pass through several sizes at once, and only the last one
    /// may reach the host: tmux 3.8 missed every size that came within 60 ms of
    /// another, and went on drawing for the one before.
    private static let settlesAfter = Duration.milliseconds(200)

    func toggleControl() {
        controlIsDown.toggle()
        view.controlModifier = controlIsDown
    }

    /// Control counts for the text field as well, where a letter would
    /// otherwise become part of the message.
    /// - Returns: whether `text` was sent as a control character.
    func sentWithControl(_ text: String) -> Bool {
        guard controlIsDown else { return false }
        toggleControl()
        guard text.count == 1, let bytes = TerminalKey.control(Character(text)) else { return false }
        send(bytes)
        return true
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
        switch HostCopy.decide(content, allowed: Setting.hostMayCopy.isOn) {
        case .copy(let text):
            UIPasteboard.general.string = text
            show("The Mac copied text to this \(Device.name)'s clipboard.")
        case .notAllowed:
            show("The Mac tried to copy text to this \(Device.name). You can allow it in Terminal Options.")
        case .tooLarge: show("The Mac tried to copy too much text to this \(Device.name).")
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
    private static var savedFontSize: CGFloat {
        let saved = UserDefaults.standard.double(forKey: fontKey)
        return saved == 0 ? 12 : min(max(saved, 7), 28)
    }
    private(set) var fontSize = TerminalController.savedFontSize

    func changeFontSize(by step: CGFloat) {
        fontSize = min(max(fontSize + step, 7), 28)
        UserDefaults.standard.set(Double(fontSize), forKey: Self.fontKey)
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
}

/// The time iOS gives an app to finish after the user left it.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(runsOut: @escaping @MainActor () -> Void) {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            runsOut()
            self?.end()
        }
    }

    func end() {
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// A switch in Terminal Options.
enum Setting: String {
    case hostMayCopy, coversTerminal, opensFullScreen

    var standard: Bool { self != .hostMayCopy }
    var isOn: Bool { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? standard }

    // MARK: The way of writing, per host

    private static func inputKey(_ host: RemoteHost.ID, _ agent: Bool) -> String {
        "inputMode.\(agent ? "agents" : "others").\(host)"
    }

    static func inputMode(on host: RemoteHost.ID, agent: Bool) -> InputMode? {
        UserDefaults.standard.string(forKey: inputKey(host, agent)).flatMap(InputMode.init)
    }
    static func setInputMode(_ mode: InputMode?, on host: RemoteHost.ID, agent: Bool) {
        UserDefaults.standard.set(mode?.rawValue, forKey: inputKey(host, agent))
    }
}

extension AppStorage where Value == Bool {
    init(_ setting: Setting) { self.init(wrappedValue: setting.standard, setting.rawValue) }
}

/// Stops text that would run by itself on its way to the host. Everything that
/// can carry several lines at once ends in one of these two methods: the key
/// row, Cmd-V, the edit menu, and text the keyboard inserts in one piece.
final class AskingTerminalView: TerminalView {
    var ask: ((String, LinesToPaste) -> Void)?
    /// Off while the text field is in use: a tap here would otherwise bring up
    /// a keyboard that types past the message.
    var takesKeys = true
    var leftWithKeyboard: (() -> Void)?
    override func willMove(toWindow window: UIWindow?) {
        if window == nil, isFirstResponder { leftWithKeyboard?() }
        super.willMove(toWindow: window)
    }
    override var canBecomeFirstResponder: Bool { takesKeys && super.canBecomeFirstResponder }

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

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard !TerminalReport.isSize(data) else { return }
        controller?.send(Array(data))
    }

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
