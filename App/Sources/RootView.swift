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
            case .scan: AddHostView(startsScanning: true)
            case .key: DeviceKeyView()
            case .mac(let id):
                if let host = model.host(id) { MacSheet(host: host) }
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
        // A session chosen on a Mac's sheet is behind it.
        .onChange(of: model.openPane) { if case .mac = model.sheet { model.sheet = nil } }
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

    // MARK: iPhone: the inbox, then the terminal, or a Mac's page

    private enum Step: Hashable {
        case host(RemoteHost.ID)
        case pane(PaneRoute)
    }

    private var path: Binding<[Step]> {
        Binding {
            var steps: [Step] = []
            // A session opened from the inbox goes back to the inbox.
            if let host = model.openHost, model.openPane == nil || model.openPane?.host == host { steps.append(.host(host)) }
            if let pane = model.openPane { steps.append(.pane(pane)) }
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
            InboxView(inSidebar: false)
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
                        // The next waiting one takes this one's place in the
                        // stack, and needs a screen of its own.
                        if let terminal = model.terminal { TerminalScreen(controller: terminal).id(terminal.route) }
                    }
                }
        }
    }

    // MARK: iPad: the inbox in the sidebar, the terminal beside it

    private var wide: some View {
        NavigationSplitView {
            InboxView(inSidebar: true)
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

/// A Mac's page over the iPad's inbox.
private struct MacSheet: View {
    @Environment(\.dismiss) private var dismiss
    let host: HostModel

    var body: some View {
        NavigationStack {
            SessionsView(host: host)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { ApprovalsButton(host: host) }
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
        Group {
            if model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } else { choose }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.ground))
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
