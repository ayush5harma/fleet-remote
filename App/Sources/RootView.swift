import FleetRemoteKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        Group {
            if width == .compact { compact } else { wide }
        }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .add: AddHostView()
            case .key: DeviceKeyView()
            case .approvals(let id):
                if let host = model.host(id) { ApprovalsView(host: host).environment(model.approvals) }
            }
        }
        // On top of whichever sheet is open: a code scanned with the Camera app
        // can arrive at any moment.
        .sheet(item: $model.pendingLink) { pending in
            ConfirmPairingView(link: pending.link)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }),
            presenting: model.problem
        ) { _ in
        } message: {
            Text($0)
        }
        // A new pane that waits is the one change worth a tap on the wrist.
        .sensoryFeedback(trigger: waiting) { old, new in new.subtracting(old).isEmpty ? nil : .warning }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active:
                model.reloadIfNeeded()
                model.checkConnections()
            case .background: model.appLeft()
            default: break
            }
        }
    }

    private var waiting: Set<String> {
        Set(model.hosts.flatMap { host in host.waiting.map { "\(host.id) \($0.id)" } })
    }

    // MARK: iPhone: hosts, then sessions, then the terminal

    private enum Step: Hashable {
        case host(RemoteHost.ID)
        case pane(PaneRoute)
    }

    private var path: Binding<[Step]> {
        Binding {
            var steps: [Step] = []
            if let pane = model.openPane {
                steps = [.host(pane.host), .pane(pane)]
            } else if let host = model.openHost {
                steps = [.host(host)]
            }
            return steps
        } set: { steps in
            var host: RemoteHost.ID?
            var pane: PaneRoute?
            for step in steps {
                switch step {
                case .host(let id): host = id
                case .pane(let route): pane = route
                }
            }
            model.openHost = host
            model.openPane = pane
        }
    }

    private var compact: some View {
        NavigationStack(path: path) {
            HostsView()
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .host(let id):
                        if let host = model.host(id) {
                            // A link can open another Mac's page in place of
                            // this one, which would keep this one's tasks.
                            SessionsView(host: host)
                                .id(host.id)
                                .toolbar { ToolbarItem(placement: .topBarTrailing) { ApprovalsButton(host: host) } }
                        }
                    case .pane:
                        if let terminal = model.terminal { TerminalScreen(controller: terminal) }
                    }
                }
        }
    }

    // MARK: iPad: everything in the sidebar, the terminal beside it

    private var wide: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 420)
        } detail: {
            NavigationStack {
                if let terminal = model.terminal {
                    TerminalScreen(controller: terminal).id(terminal.route)
                } else {
                    NothingOpen()
                }
            }
        }
    }
}

/// The detail column before a session is chosen. What waits is one click away.
private struct NothingOpen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // With no Mac there is nothing in the sidebar to choose, and the sidebar
        // may be shut.
        if model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } else { choose }
    }

    private var choose: some View {
        let waiting = model.hosts.first { $0.problem == nil && !$0.waiting.isEmpty }
        return ContentUnavailableView {
            Label("No Session Open", systemImage: "sidebar.leading")
        } description: {
            // With no Mac reached, the sidebar says why, and offers nothing.
            if model.hosts.contains(where: { $0.problem == nil }) { Text("Choose a session in the sidebar.") }
        } actions: {
            if let waiting, let pane = waiting.waiting.first {
                Button("Open the One That Needs You") { model.openPane = waiting.route(to: pane) }
                    .buttonStyle(.prominent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }
}
