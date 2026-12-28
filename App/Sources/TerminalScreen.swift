import FleetRemoteKit
import GameController
import SwiftTerm
import SwiftUI

struct TerminalScreen: View {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(.coversTerminal) private var coversTerminal
    @AppStorage(TerminalAppearance.key) private var appearance = TerminalAppearance.dark
    @State private var showsOptions = false
    /// The keys and the message field, put away to read.
    @State private var controlsAreHidden = false
    @State private var keyboardIsUp = false
    @Bindable var controller: TerminalController

    private var scheme: ColorScheme { appearance.scheme ?? systemScheme }

    var body: some View {
        screen
            .navigationTitle(controller.title)
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .tracksKeyboard($keyboardIsUp)
            .toolbarColorScheme(appearance.scheme, for: .navigationBar)
            .sheet(isPresented: $showsOptions) { TerminalOptionsView(controller: controller) }
            // The states behind the pane bar and the quick replies.
            .task(id: controller.host.generation) { await controller.host.keepRefreshing() }
            .sensoryFeedback(trigger: controller.shownPane?.state, Self.feedback)
            .alert(questionTitle, isPresented: isAsking, presenting: controller.question) { question in
                answers(to: question)
            } message: { question in
                details(of: question)
            }
    }

    /// The terminal and what lies over and under it. The screen is in parts
    /// because an older compiler gives up on the whole (seen on the CI runner).
    private var screen: some View {
        TerminalHost(controller: controller, dark: scheme == .dark, highContrast: contrast == .increased)
            .padding(.horizontal, 8)
            .overlay(alignment: .top) { StatusBanner(controller: controller) }
            .overlay {
                // iOS photographs the app when it leaves the screen, keeps the
                // picture on disk and shows it to whoever opens the switcher.
                if coversTerminal, scenePhase != .active { Cover().ignoresSafeArea() }
            }
            .safeAreaBar(edge: .bottom) {
                InputBar(controller: controller, isHidden: $controlsAreHidden, keyboardIsUp: keyboardIsUp)
            }
            .background { shortcuts }
            // Under the keyboard as well, whose corners are round, but not under
            // a sidebar: that is translucent and would take its colour.
            .background { Color(.terminalGround).ignoresSafeArea(edges: width == .compact ? .all : .vertical) }
            .environment(\.colorScheme, scheme)
    }

    /// Only a change on this screen: a pane brought to the front already
    /// waiting is no news.
    private static func feedback(_ old: PaneState?, _ new: PaneState?) -> SensoryFeedback? {
        guard old == .working, new == .needsYou else { return nil }
        return .warning
    }

    /// A phone's bar has room for the title and one button, so while the
    /// keyboard is up that button puts it down.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if keyboardIsUp {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { controller.closeKeyboard() }
            }
        }
        if !(keyboardIsUp && width == .compact) {
            ToolbarItem(placement: .topBarTrailing) { more }
        }
    }

    private var more: some View {
        Menu("More", systemImage: "ellipsis") {
            if !keyboardIsUp {
                Button("Show Keyboard", systemImage: "keyboard") {
                    controlsAreHidden = false
                    controller.startTyping()
                }
            }
            Button(
                controlsAreHidden ? "Show Controls" : "Hide Controls",
                systemImage: controlsAreHidden ? "chevron.up" : "chevron.down"
            ) {
                toggleControls()
            }
            Button("Terminal Options", systemImage: "textformat.size") { showsOptions = true }
        }
        .accessibilityIdentifier("terminal-more")
    }

    private var isAsking: Binding<Bool> {
        Binding(get: { controller.question != nil }, set: { if !$0 { controller.question = nil } })
    }

    @ViewBuilder
    private func answers(to question: TerminalController.Question) -> some View {
        switch question {
        case .paste: Button("Paste") { controller.agree(to: question) }
        case .open: Button("Open in Browser") { controller.agree(to: question) }
        }
        Button("Cancel", role: .cancel) {}
    }

    @ViewBuilder
    private func details(of question: TerminalController.Question) -> some View {
        switch question {
        case .paste(_, let lines):
            Text("Each line may run as soon as it arrives. The first one is:\n\(lines.first)")
        case .open(let link): Text(link.url.absoluteString.prefix(300))
        }
    }

    /// Apart from the controls they press: a shortcut on a button that is put
    /// away, or inside a closed menu, may not be there to press.
    private var shortcuts: some View {
        ZStack {
            Button("Hide or Show Controls") { toggleControls() }.keyboardShortcut("\\", modifiers: .command)
            Button("Terminal Options") { showsOptions = true }.keyboardShortcut(",", modifiers: .command)
            Group {
                Button("Show Previous Pane") { controller.control(.select, pane: controller.window?.neighbour(-1)) }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Show Next Pane") { controller.control(.select, pane: controller.window?.neighbour(1)) }
                    .keyboardShortcut("]", modifiers: .command)
                Button("Zoom In or Out") { controller.control(controller.window?.isZoomed == true ? .showAll : .showOnly) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            .disabled(controller.phase != .live || (controller.window?.panes.count ?? 0) < 2)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Reading needs no keyboard. A hardware one covers nothing, so it keeps the
    /// terminal, and gets the message field back with the controls.
    private func toggleControls() {
        controlsAreHidden.toggle()
        if GCKeyboard.coalesced == nil {
            if controlsAreHidden { controller.closeKeyboard() }
        } else if !controlsAreHidden {
            controller.startTyping()
        }
    }

    private var subtitle: String {
        [controller.host.host.name, controller.shownPane?.command ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var questionTitle: String {
        switch controller.question {
        case .paste(_, let lines): lines.count == 1 ? "Paste a line that ends with Return?" : "Paste \(lines.count) lines?"
        case .open(let link): "Open \(link.host)?"
        case nil: ""
        }
    }
}

private struct Cover: View {
    var body: some View {
        ZStack {
            Color(.terminalGround)
            Label("Hidden in the app switcher", systemImage: "eye.slash").foregroundStyle(.secondary)
        }
    }
}

private struct TerminalHost: UIViewRepresentable {
    let controller: TerminalController
    let dark: Bool
    let highContrast: Bool

    /// A place for the terminal on screen. When the window changes between the
    /// narrow and the wide layout, SwiftUI makes several of these, and the last
    /// one made is not always the one that stays. So the terminal goes to
    /// whichever comes on screen, and back when that one leaves.
    final class Container: UIView {
        private let controller: TerminalController

        init(controller: TerminalController) {
            self.controller = controller
            super.init(frame: .zero)
            // With no height left the terminal keeps its last size, and would
            // show behind the controls.
            clipsToBounds = true
            controller.places.add(self)
        }

        required init?(coder: NSCoder) { nil }

        private func take() {
            guard controller.view.superview !== self else { return }
            addSubview(controller.view)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard controller.view.superview === self, bounds.width > 0, bounds.height > 0 else { return }
            controller.view.frame = bounds
            controller.start()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                guard controller.view.superview === self else { return }
                for case let place as Container in controller.places.allObjects where place.window != nil {
                    return place.take()
                }
                return
            }
            take()
            // With a hardware keyboard, typing should just work. Without one, the
            // on-screen keyboard would cover what the user came to read.
            if GCKeyboard.coalesced != nil { controller.startTyping() }
        }
    }

    func makeUIView(context: Context) -> Container { Container(controller: controller) }

    func updateUIView(_ container: Container, context: Context) {
        controller.paint(dark: dark, highContrast: highContrast)
    }
}

private struct StatusBanner: View {
    let controller: TerminalController

    var body: some View {
        switch controller.phase {
        case .live:
            if let note = controller.note { banner { Text(note).font(.footnote) } }
        case .connecting:
            banner { Label { Text("Connecting") } icon: { ProgressView() } }
        case .interrupted(let reason):
            banner {
                Label("Connection lost. Reconnecting.", systemImage: "wifi.exclamationmark").font(.headline)
                Text("The session is still running on the Mac. \(reason)").font(.footnote).foregroundStyle(.secondary)
                Button("Reconnect Now") { controller.retry() }.buttonStyle(.prominent)
            }
        case .ended(let reason):
            banner {
                Label("Not attached", systemImage: "rectangle.slash").font(.headline)
                Text(reason).font(.footnote).foregroundStyle(.secondary)
                Button("Attach Again") { controller.retry() }.buttonStyle(.prominent)
            }
        }
    }

    private func banner(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 12, content: content)
            .multilineTextAlignment(.center)
            .padding(20)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .frame(maxWidth: 420)
            .padding()
    }
}
