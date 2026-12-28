import FleetRemoteKit
import GameController
import SwiftTerm
import SwiftUI

struct TerminalScreen: View {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(.coversTerminal) private var coversTerminal
    @State private var showsOptions = false
    @Bindable var controller: TerminalController

    var body: some View {
        TerminalHost(controller: controller)
            .padding(.horizontal, 4)
            .overlay(alignment: .top) { StatusBanner(controller: controller) }
            .overlay {
                // iOS photographs the app when it leaves the screen, keeps the
                // picture on disk and shows it to whoever opens the switcher.
                if coversTerminal, scenePhase != .active { Cover().ignoresSafeArea() }
            }
            .safeAreaBar(edge: .top) { PaneBar(controller: controller) }
            .safeAreaBar(edge: .bottom) { InputBar(controller: controller) }
            // Under the keyboard as well, whose corners are round, but not under
            // a sidebar: that is translucent and would turn dark with it.
            .background { Color.black.ignoresSafeArea(edges: width == .compact ? .all : .vertical) }
            .navigationTitle(controller.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Terminal Options", systemImage: "textformat.size") { showsOptions = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Keyboard", systemImage: "keyboard") { controller.toggleKeyboard() }
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
            .sheet(isPresented: $showsOptions) { TerminalOptionsView(controller: controller) }
            // The states behind the pane bar and the quick replies.
            .task(id: controller.host.generation) { await controller.host.keepRefreshing() }
            .alert(
                questionTitle, isPresented: Binding(get: { controller.question != nil }, set: { if !$0 { controller.question = nil } }),
                presenting: controller.question
            ) { question in
                switch question {
                case .paste: Button("Paste") { controller.agree(to: question) }
                case .open: Button("Open in Browser") { controller.agree(to: question) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { question in
                switch question {
                case .paste(_, let lines):
                    Text("Each line may run as soon as it arrives. The first one is:\n\(lines.first)")
                case .open(let link): Text(link.url.absoluteString.prefix(300))
                }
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

private struct Cover: View {
    var body: some View {
        ZStack {
            Color.black
            Label("Hidden in the app switcher", systemImage: "eye.slash").foregroundStyle(.white.opacity(0.7))
        }
    }
}

private struct TerminalHost: UIViewRepresentable {
    let controller: TerminalController

    /// A place for the terminal on screen. When the window changes between the
    /// narrow and the wide layout, SwiftUI makes several of these, and the last
    /// one made is not always the one that stays. So the terminal goes to
    /// whichever comes on screen, and back when that one leaves.
    final class Container: UIView {
        private let controller: TerminalController

        init(controller: TerminalController) {
            self.controller = controller
            super.init(frame: .zero)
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

    func updateUIView(_ container: Container, context: Context) {}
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
                Text("The session is still running on the host. \(reason)").font(.footnote)
                Button("Reconnect Now") { controller.retry() }.buttonStyle(.bordered)
            }
        case .ended(let reason):
            banner {
                Label("Not attached", systemImage: "rectangle.slash").font(.headline)
                Text(reason).font(.footnote)
                Button("Attach Again") { controller.retry() }.buttonStyle(.bordered)
            }
        }
    }

    private func banner(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 8, content: content)
            .multilineTextAlignment(.center)
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding()
            .environment(\.colorScheme, .dark)
    }
}
