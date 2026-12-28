import FleetRemoteKit
import SwiftUI
import VisionKit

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

    /// Both halves of pairing on the first screen, in the order they are done.
    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Add your Mac, on the same private network as this \(Device.name).")
                    .foregroundStyle(.secondary)
                step(1, "Let the Mac accept this device") {
                    Text("On a Mac set up by fleet, run `phone-access add-key`, paste the key and do the step it prints.")
                    if case .success(let key) = model.key {
                        CopyKeyButton(line: key.authorizedKeysLine, title: "Copy This Device's Key")
                            .buttonStyle(.prominent)
                    } else {
                        Button("This Device's Key", systemImage: "key") { model.sheet = .key }
                            .buttonStyle(.prominent)
                    }
                }
                step(2, "Pair") {
                    Text("Run `phone-access pair`. It shows a code to scan and a link to paste.")
                    if DataScannerViewController.isSupported {
                        Button("Scan the Code", systemImage: "qrcode.viewfinder") { model.sheet = .scan }
                            .buttonStyle(.prominent)
                    }
                    Button("Paste a Link or Type It In", systemImage: "link") { model.sheet = .add }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            }
            .padding()
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StepTitle(number: number, title: title)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.card), in: .rect(cornerRadius: 22))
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
