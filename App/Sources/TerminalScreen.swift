import FleetRemoteKit
import GameController
import SwiftTerm
import SwiftUI

struct TerminalScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(.coversTerminal) private var coversTerminal
    @AppStorage(TerminalAppearance.key) private var appearance = TerminalAppearance.dark
    /// The column's height under the bars and the keyboard too, so that neither
    /// changes what it decides.
    @State private var height = 0.0
    /// What an iPad window's own buttons take of the top left corner.
    @State private var windowButtons = 0.0
    /// Where a half-open fold lies across the screen, in the window's points.
    @State private var fold: ClosedRange<Double>?
    /// Where the safe area ends: above the keyboard or the home indicator.
    @State private var safeBottom = 0.0
    /// Where the column ends, under both.
    @State private var columnBottom = 0.0
    @State private var columnWidth = 0.0
    @Bindable var controller: TerminalController

    private var scheme: ColorScheme { appearance.scheme ?? systemScheme }

    var body: some View {
        screen
            .navigationTitle(controller.title)
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // The system's back button takes no count, so with others waiting
            // this screen has its own, and the edge swipe with it.
            .navigationBarBackButtonHidden(othersWaiting > 0)
            .gesture(EdgeSwipeBack(isOn: othersWaiting > 0) { dismiss() })
            // The pill and the count are about every Mac. One that had a pane
            // waiting stays asked, so neither offers what was answered at the
            // desk; the rest are asked once, when this pane got its answer.
            .task(id: waitingElsewhere) { await keepRefreshing(waitingElsewhere) }
            .onChange(of: controller.shownPane?.state) { old, new in
                if old == .needsYou, new != .needsYou { askTheOthersOnce() }
            }
            // A low window has no room for a title over a keyboard. The row of
            // controls then puts the keyboard down, which brings the bar back.
            .toolbarVisibility(hidesTopBar ? .hidden : .automatic, for: .navigationBar)
            // Beside a sidebar the bar follows the system: a dark one turned the
            // status bar white over the light sidebar too, app name and all
            // (seen on an iPad in light mode).
            .toolbarColorScheme(width == .compact ? appearance.scheme : nil, for: .navigationBar)
            .sheet(isPresented: $controller.showsOptions) {
                TerminalOptionsView(controller: controller, mayBeHalfHeight: width == .compact)
            }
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
            // Without the bar the first line is under the screen's edge, or in
            // a low iPad window under the window's own buttons.
            .padding(.top, hidesTopBar ? max(4, windowButtons) : 0)
            .overlay(alignment: .top) { StatusBanner(controller: controller) }
            .overlay {
                // iOS photographs the app when it leaves the screen, keeps the
                // picture on disk and shows it to whoever opens the switcher.
                if coversTerminal, scenePhase != .active { Cover().ignoresSafeArea() }
            }
            .safeAreaBar(edge: .bottom) { controls }
            .background { shortcuts }
            .background {
                Color.clear.onGeometryChange(for: Double.self) {
                    $0.frame(in: .global).maxY
                } action: { safeBottom = $0 }
                .onGeometryChange(for: Double.self) { $0.size.width } action: { columnWidth = $0 }
                // Asked of the frame inside the safe area, which a phone's
                // round corners do not reach; a window's buttons do.
                .onGeometryChange(for: Double.self) { $0.containerCornerInsets.topLeading.height } action: {
                    windowButtons = $0
                }
            }
            .background {
                Color.clear
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
                    .onGeometryChange(for: Double.self) { $0.frame(in: .global).maxY } action: { columnBottom = $0 }
                    .readsFold($fold)
                    .ignoresSafeArea()
            }
            // Under the keyboard as well, whose corners are round, and beside a
            // camera area (a large iPhone on its side showed a white strip there).
            // Not under a sidebar: that is translucent and would take its colour.
            // Nor under the bar beside one in light, which the system colours:
            // in dark it was a black band over the terminal.
            .background {
                Color(.terminalGround).ignoresSafeArea(
                    edges: width == .compact ? .all : systemScheme == .dark && scheme == .dark ? [.top, .bottom, .trailing] : [.bottom, .trailing])
            }
            .environment(\.colorScheme, scheme)
    }

    /// Read off the safe area and not from the keyboard's notifications, which
    /// a turn that made the screen anew could miss (seen on a Pro Max: two
    /// rows of controls over the keyboard, and three lines of terminal). The
    /// home indicator and the bar of a hardware keyboard are both lower.
    private var keyboardIsUp: Bool { safeBottom > 0 && columnBottom - safeBottom > 120 }

    /// Not while the controls are away: their row is what would put the
    /// keyboard down.
    private var hidesTopBar: Bool {
        keyboardIsUp && !controller.controlsAreHidden
            && ControlsLayout.isShort(height, covered: covered, width: columnWidth)
    }

    private var covered: Double { keyboardIsUp ? columnBottom - safeBottom : 0 }

    /// With the fold half open and lying across the screen the terminal stays
    /// above it and the controls begin under it.
    private var controls: some View {
        let under = fold.flatMap {
            ControlsLayout.heightUnderFold(top: $0.lowerBound, bottom: $0.upperBound, in: safeBottom)
        }
        let crease = under == nil ? 0 : (fold.map { $0.upperBound - $0.lowerBound } ?? 0)
        return InputBar(
            controller: controller, isHidden: $controller.controlsAreHidden, keyboardIsUp: keyboardIsUp, height: height,
            covered: covered
        )
        .padding(.top, crease)
        .frame(minHeight: under.map { CGFloat($0) }, alignment: .top)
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
        if othersWaiting > 0 {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.backward") { dismiss() }
                    .badge(othersWaiting)
                    .accessibilityValue("\(othersWaiting) waiting elsewhere")
                    .accessibilityIdentifier("back-waiting")
            }
        }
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
                    controller.controlsAreHidden = false
                    controller.startTyping()
                }
            }
            Button(
                controller.controlsAreHidden ? "Show Controls" : "Hide Controls",
                systemImage: controller.controlsAreHidden ? "chevron.up" : "chevron.down"
            ) {
                toggleControls()
            }
            // The pane bar gives way to the keyboard, and in a low narrow window
            // to the answers, so the panes are here as well.
            if let window = controller.window, window.panes.count > 1 {
                Section {
                    Button("Previous Pane", systemImage: "chevron.left") {
                        controller.control(.select, pane: window.neighbour(-1))
                    }
                    Button("Next Pane", systemImage: "chevron.right") {
                        controller.control(.select, pane: window.neighbour(1))
                    }
                }
            }
            Button("Terminal Options", systemImage: "textformat.size") { controller.showsOptions = true }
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
            Button("Terminal Options") { controller.showsOptions = true }.keyboardShortcut(",", modifiers: .command)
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
        controller.controlsAreHidden.toggle()
        if GCKeyboard.coalesced == nil {
            if controller.controlsAreHidden { controller.closeKeyboard() }
        } else if !controller.controlsAreHidden {
            controller.startTyping()
        }
    }

    private var subtitle: Text {
        let name = controller.host.host.name
        // What an answer set going says so.
        if controller.shownPane?.state == .working {
            return Text("Working · \(name)").foregroundStyle(Color(.highlight))
        }
        return Text([name, controller.shownPane?.command ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    /// Beside a sidebar the list shows who waits, and there is no way back.
    private var othersWaiting: Int {
        guard width == .compact else { return 0 }
        return model.inbox.waiting(besides: .init(host: controller.host.id, pane: controller.pane)).count
    }

    /// The other Macs with a pane that waits.
    private var waitingElsewhere: [RemoteHost.ID] {
        guard width == .compact else { return [] }
        return model.hosts.filter { $0.id != controller.host.id && !$0.waiting.isEmpty }.map(\.id)
    }

    private func keepRefreshing(_ ids: [RemoteHost.ID]) async {
        let hosts = ids.compactMap(model.host)
        await withTaskGroup(of: Void.self) { group in
            for host in hosts { group.addTask { await host.keepRefreshing() } }
        }
    }

    private func askTheOthersOnce() {
        guard width == .compact else { return }
        for host in model.hosts where host.id != controller.host.id && !host.isStopped {
            Task { await host.refresh() }
        }
    }

    private var questionTitle: String {
        switch controller.question {
        case .paste(_, let lines): lines.count == 1 ? "Paste a line that ends with Return?" : "Paste \(lines.count) lines?"
        case .open(let link): "Open \(link.host)?"
        case nil: ""
        }
    }
}

extension View {
    /// The fold of a half-open iPhone Duo where it lies across this view, with
    /// its margins. Fully open it is not active, and nothing moves for it.
    fileprivate func readsFold(_ fold: Binding<ClosedRange<Double>?>) -> some View {
        onGeometryChange(for: ClosedRange<Double>?.self) { proxy in
            guard #available(iOS 27.1, *),
                let crease = proxy.reservedRegions(kind: .division).first(where: {
                    $0.isActive && $0.frame.width > $0.frame.height
                })
            else { return nil }
            let top = proxy.frame(in: .global).minY
            return (top + crease.frame.minY)...(top + crease.frame.maxY)
        } action: { fold.wrappedValue = $0 }
    }
}

/// The swipe in from the leading edge, which a hidden back button takes away.
private struct EdgeSwipeBack: UIGestureRecognizerRepresentable {
    /// Off while the system's own is there.
    let isOn: Bool
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = .left
        recognizer.isEnabled = isOn
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isOn
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        if recognizer.state == .ended, recognizer.translation(in: recognizer.view).x > 80 { action() }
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
            Task { [controller] in controller.giveKeyboardBack() }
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
