import FleetRemoteKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case add, key
        var id: Self { self }
    }

    var body: some View {
        @Bindable var model = model
        Group {
            if width == .compact { compact } else { wide }
        }
        .environment(\.showSheet) { sheet = $0 }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: AddHostView()
            case .key: DeviceKeyView()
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
        .onChange(of: scenePhase) {
            guard scenePhase == .active else { return }
            model.reloadKeyIfNeeded()
            model.checkConnections()
        }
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
                        if let host = model.host(id) { SessionsView(host: host) }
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
                    ContentUnavailableView(
                        "No Session Open", systemImage: "rectangle.split.2x2",
                        description: Text("Choose a session in the sidebar."))
                }
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var showSheet: @MainActor (RootView.Sheet) -> Void = { _ in }
}
