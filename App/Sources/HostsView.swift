import FleetRemoteKit
import SwiftUI

/// The first screen on iPhone: what waits for the user on any host, then the
/// hosts.
struct HostsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            UnreadableNotice()
            WaitingSection(selectable: false)
            Section {
                ForEach(model.hosts) { host in
                    Button {
                        model.openHost = host.id
                    } label: {
                        HostRow(host: host)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("host-\(host.host.name)")
                    .removable(host)
                }
            }
        }
        .keepsRefreshing(model.hosts)
        .refreshable { await refreshAll(model.hosts) }
        .overlay { if model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } }
        .navigationTitle("Macs")
        .background { RefreshShortcut { await refreshAll(model.hosts) } }
        .toolbar { MainToolbar() }
    }
}

/// The iPad sidebar: what waits, then each host with its other sessions.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.openPane) {
            UnreadableNotice()
            WaitingSection(selectable: true)
            ForEach(model.hosts) { host in
                let panes = host.listing?.panes ?? []
                // The section above leaves out a host that stopped answering.
                let others = host.problem == nil ? panes.filter { $0.state != .needsYou } : panes
                Section {
                    ForEach(others) { pane in
                        PaneRow(pane: pane, showsState: host.listing?.source == .phoneAccess)
                            .tag(host.route(to: pane))
                            .sidebarBackground(open: model.openPane == host.route(to: pane))
                    }
                    if host.problem == nil, others.isEmpty {
                        Text(host.listing == nil ? "Connecting" : panes.isEmpty ? "No sessions" : "Nothing else is running")
                            .foregroundStyle(.secondary)
                    }
                    HostNotice(host: host)
                } header: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            // The colours by name: a sidebar header greys the
                            // levels below them once more.
                            Text(host.host.name).font(.headline).foregroundStyle(Color.primary)
                            Text(host.connection).font(.footnote).foregroundStyle(Color.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        ApprovalsButton(host: host).labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                    }
                    .textCase(nil)
                    .removable(host)
                }
            }
        }
        .listStyle(.sidebar)
        .keepsRefreshing(model.hosts)
        .refreshable { await refreshAll(model.hosts) }
        .overlay { if model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } }
        .navigationTitle("Fleet Remote")
        .background { RefreshShortcut { await refreshAll(model.hosts) } }
        .toolbar { MainToolbar() }
    }
}

/// The panes of every host that wait for the user.
private struct WaitingSection: View {
    @Environment(AppModel.self) private var model
    let selectable: Bool

    private struct Waiting: Identifiable {
        let host: HostModel
        let pane: RemotePane
        var id: String { "\(host.id) \(pane.id)" }
    }

    var body: some View {
        // A list that is old, because the host no longer answers, says nothing
        // about what waits now.
        let waiting = model.hosts.filter { $0.problem == nil }.flatMap { host in
            host.waiting.map { Waiting(host: host, pane: $0) }
        }
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { item in
                    let row = PaneRow(
                        pane: item.pane, showsState: true,
                        hostName: selectable && model.hosts.count == 1 ? nil : item.host.host.name,
                        // The sidebar's row is the pane's only one; the home
                        // screen's is a second way to it.
                        kind: selectable ? "pane" : "waiting")
                    if selectable {
                        row.tag(item.host.route(to: item.pane))
                            .sidebarBackground(open: model.openPane == item.host.route(to: item.pane))
                    } else {
                        Button {
                            model.openPane = item.host.route(to: item.pane)
                        } label: {
                            row
                        }
                        .buttonStyle(.plain)
                        .waitingBackground(true)
                    }
                }
            } header: {
                NeedsYouHeader(count: waiting.count)
            }
        }
    }
}

extension View {
    /// The open pane's row, as a wash of the accent. The system's own fill is
    /// the accent itself, on which no state's colour reads, and these rows did
    /// not see backgroundProminence rise on it (iPadOS 27, cause not found).
    /// No focus ring: it is square around a row background of one's own, and
    /// the selection follows the keyboard, so the wash already says where it is.
    fileprivate func sidebarBackground(open: Bool) -> some View {
        focusEffectDisabled().listRowBackground(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(open ? Color.accentColor.opacity(0.18) : .clear))
    }
}

extension View {
    /// One loop for each host, hung on the list: a row's own task ends when the
    /// row scrolls away, and a section passes its modifiers to each row.
    fileprivate func keepsRefreshing(_ hosts: [HostModel]) -> some View {
        task(id: hosts.map { "\($0.id) \($0.generation)" }) {
            await withTaskGroup(of: Void.self) { group in
                for host in hosts { group.addTask { await host.keepRefreshing() } }
            }
        }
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
                .keyboardShortcut("k", modifiers: [.command, .shift])
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add a Mac", systemImage: "plus") { model.sheet = .add }
                .keyboardShortcut("n", modifiers: .command)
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
                Button("Try Again") { model.reloadIfNeeded() }.buttonStyle(.prominent)
            }
        case .damaged:
            ContentUnavailableView {
                Label("The List of Macs Is Damaged", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The app will not write over it. With a new list you add each Mac again and compare its key again. A copy of the damaged file is kept.")
            } actions: {
                Button("Start a New List") { model.setAsideUnreadable() }.buttonStyle(.prominent)
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Macs Yet", systemImage: "apple.terminal")
        } description: {
            Text("Add a Mac or Linux host that runs sshd and tmux, on a private network this device is on too.")
        } actions: {
            Button("Add a Mac") { model.sheet = .add }.buttonStyle(.prominent)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    let host: HostModel

    var body: some View {
        HStack(spacing: 12) {
            // Large text needs the width more than the picture.
            if !typeSize.isAccessibilitySize {
                Image(systemName: "desktopcomputer")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(host.host.name).font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if host.problem != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(PaneState.needsYou.color)
                            .accessibilityHidden(true)
                    }
                    Text(summary).foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
    }

    private var summary: String {
        guard host.problem == nil, let panes = host.listing?.panes else { return host.connection }
        let total = panes.count == 1 ? "1 session" : "\(panes.count) sessions"
        return switch host.network {
        case .tailscale, .netbird: "\(total) · \(host.network?.label ?? "")"
        default: total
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
            .contextMenu {
                ApprovalsButton(host: host)
                Button("Remove", systemImage: "trash", role: .destructive) { asking = true }
            }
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
