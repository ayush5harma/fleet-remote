import FleetRemoteKit
import SwiftUI

extension View {
    /// One loop for each host, hung on the list: a row's own task ends when the
    /// row scrolls away, and a section passes its modifiers to each row.
    func keepsRefreshing(_ hosts: [HostModel]) -> some View {
        task(id: hosts.map { "\($0.id) \($0.generation)" }) {
            await withTaskGroup(of: Void.self) { group in
                for host in hosts { group.addTask { await host.keepRefreshing() } }
            }
        }
    }
}

@MainActor func refreshAll(_ hosts: [HostModel]) async {
    await withTaskGroup(of: Void.self) { group in
        // A host that refused is asked again only from its own notice.
        for host in hosts where !host.isStopped { group.addTask { await host.refresh() } }
    }
}

struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add a Mac", systemImage: "plus") { model.sheet = .add }
                .keyboardShortcut("n", modifiers: .command)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("More", systemImage: "ellipsis") {
                Button("This Device's Key", systemImage: "key") { model.sheet = .key }
            }
            .accessibilityIdentifier("main-more")
        }
    }
}

/// A shortcut inside a closed menu may not be there to press.
struct KeyShortcut: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Open Device Key") { model.sheet = .key }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .opacity(0)
            .accessibilityHidden(true)
    }
}

struct NoHostsView: View {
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
            Label("No Macs Yet", systemImage: "desktopcomputer")
        } description: {
            Text("Add a Mac that is on the same private network as this \(Device.name).")
        } actions: {
            Button("Add a Mac") { model.sheet = .add }.buttonStyle(.prominent)
        }
    }
}

/// Saved entries that could not be read are never dropped in silence: the user
/// would add the Mac again and trust its key anew.
struct UnreadableNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.book.unreadableEntries
        if count > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    count == 1 ? "A saved Mac could not be read" : "\(count) saved Macs could not be read",
                    systemImage: "exclamationmark.triangle"
                ).font(.headline)
                Text("The others are fine. If you add it again, compare its key as if it were new.")
                    .foregroundStyle(.secondary)
                Button { model.setAsideUnreadable() } label: {
                    Text("Remove From the List").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .font(.subheadline)
            .padding(14)
            .background(Color(.card), in: .rect(cornerRadius: 24))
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
            .confirmationDialog("Remove \(host.host.name)?", isPresented: $asking, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { model.remove(host.id) }
            } message: {
                Text(
                    "The app forgets this Mac and its key. Its sessions keep running, and this \(Device.name)'s key stays in its authorized_keys."
                )
            }
    }
}
