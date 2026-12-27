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

    /// SwiftUI can still hold the old wrapper when the layout changes, so the
    /// terminal is moved into a new one instead of being shared.
    final class Container: UIView {
        var controller: TerminalController?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let controller, controller.view.superview === self, bounds.width > 0, bounds.height > 0 else { return }
            controller.view.frame = bounds
            controller.start()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // With a hardware keyboard, typing should just work. Without one, the
            // on-screen keyboard would cover what the user came to read.
            if window != nil, GCKeyboard.coalesced != nil { controller?.startTyping() }
        }
    }

    func makeUIView(context: Context) -> Container {
        let container = Container()
        container.controller = controller
        container.addSubview(controller.view)
        return container
    }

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
