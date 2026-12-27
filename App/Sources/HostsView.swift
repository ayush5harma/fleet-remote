import FleetRemoteKit
import SwiftUI

/// The first screen on iPhone.
struct HostsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            UnreadableNotice()
            ForEach(model.hosts) { host in
                Button {
                    model.openHost = host.id
                } label: {
                    HostRow(host: host)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("host-\(host.host.name)")
                .removable(host)
                .task(id: host.generation) { await host.keepRefreshing() }
            }
        }
        .refreshable { await refreshAll(model.hosts) }
        .overlay { if model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } }
        .navigationTitle("Macs")
        .toolbar { MainToolbar() }
    }
}

/// The iPad sidebar: each host with its sessions under it.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.openPane) {
            UnreadableNotice()
            ForEach(model.hosts) { host in
                Section {
                    ForEach(host.listing?.panes ?? []) { pane in
                        PaneRow(pane: pane, showsState: host.listing?.source == .phoneAccess)
                            .tag(host.route(to: pane))
                    }
                    if host.problem == nil, host.listing?.panes.isEmpty != false {
                        Text(host.listing == nil ? "Connecting" : "No sessions").foregroundStyle(.secondary)
                    }
                    HostNotice(host: host)
                } header: {
                    HStack {
                        Text(host.host.name)
                        Spacer()
                        NetworkBadge(network: host.network)
                    }
                    .removable(host)
                }
            }
        }
        .listStyle(.sidebar)
        // On the list, because a section passes its modifiers to its rows: one
        // loop would run for each of them.
        .task(id: model.hosts.map { "\($0.id) \($0.generation)" }) {
            await withTaskGroup(of: Void.self) { group in
                for host in model.hosts { group.addTask { await host.keepRefreshing() } }
            }
        }
        .refreshable { await refreshAll(model.hosts) }
        .overlay { if model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } }
        .navigationTitle("Fleet Remote")
        .toolbar { MainToolbar() }
    }
}

@MainActor private func refreshAll(_ hosts: [HostModel]) async {
    await withTaskGroup(of: Void.self) { group in
        // A host that refused is asked again only from its own notice.
        for host in hosts where !host.isStopped { group.addTask { await host.refresh() } }
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("This Device's Key", systemImage: "key") { model.sheet = .key }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add a Mac", systemImage: "plus") { model.sheet = .add }
        }
    }
}

private struct NoHostsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.book.readFailure {
        case nil: empty
        case .unavailable:
            ContentUnavailableView {
                Label("Your Macs Could Not Be Read", systemImage: "lock")
            } description: {
                Text("They are still saved. This happens when the app starts while the device is locked. Nothing can be added until they are read.")
            } actions: {
                Button("Try Again") { model.reloadIfNeeded() }.buttonStyle(.borderedProminent)
            }
        case .damaged:
            ContentUnavailableView {
                Label("The List of Macs Is Damaged", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The app will not write over it. With a new list you add each Mac again and compare its key again. A copy of the damaged file is kept.")
            } actions: {
                Button("Start a New List") { model.setAsideUnreadable() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Macs Yet", systemImage: "desktopcomputer")
        } description: {
            Text("Add a Mac or Linux host that runs sshd and tmux, on a private network this device is on too.")
        } actions: {
            Button("Add a Mac") { model.sheet = .add }.buttonStyle(.borderedProminent)
        }
    }
}

/// Saved entries that could not be read are never dropped in silence: the user
/// would add the Mac again and trust its key anew.
private struct UnreadableNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.book.unreadableEntries
        if count > 0 {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label(
                        count == 1 ? "A saved Mac could not be read" : "\(count) saved Macs could not be read",
                        systemImage: "exclamationmark.triangle"
                    ).font(.headline)
                    Text("The others are fine. If you add it again, compare its key as if it were new.")
                        .foregroundStyle(.secondary)
                    Button("Remove From the List") { model.setAsideUnreadable() }.buttonStyle(.bordered)
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
        }
    }
}

private struct HostRow: View {
    let host: HostModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(host.host.name).font(.headline)
                Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            NetworkBadge(network: host.network)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    private var summary: String {
        switch host.problem {
        case .confirmKey: return "New host: confirm its key"
        case .keyNotAccepted: return "Does not know this device yet"
        case .refused, .other: return "Not connected"
        case nil: break
        }
        guard let panes = host.listing?.panes else { return "Connecting" }
        let waiting = panes.count { $0.state == .needsYou }
        let total = panes.count == 1 ? "1 session" : "\(panes.count) sessions"
        return waiting == 0 ? total : "\(waiting) \(waiting == 1 ? "needs" : "need") you, \(total)"
    }
}

/// The network the connection went over, once there is one.
struct NetworkBadge: View {
    let network: NetworkKind?

    var body: some View {
        if let network {
            Label(network.label, systemImage: "network")
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.medium))
                .textCase(nil)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: .capsule)
                .accessibilityLabel("Connected over \(network.label)")
        }
    }
}

extension View {
    func removable(_ host: HostModel) -> some View { modifier(Removable(host: host)) }
}

private struct Removable: ViewModifier {
    @Environment(AppModel.self) private var model
    let host: HostModel
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { asking = true } }
            .swipeActions { Button("Remove", systemImage: "trash") { asking = true }.tint(.red) }
            .confirmationDialog("Remove \(host.host.name)?", isPresented: $asking, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { model.remove(host.id) }
            } message: {
                Text(
                    "The app forgets this host and its key. Its sessions keep running, and this device's key stays in its authorized_keys."
                )
            }
    }
}
