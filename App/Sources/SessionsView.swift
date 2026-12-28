import FleetRemoteKit
import SwiftUI

/// One host's sessions, on iPhone.
struct SessionsView: View {
    @Environment(AppModel.self) private var model
    let host: HostModel

    var body: some View {
        List {
            HostNotice(host: host)
            if let listing = host.listing {
                if listing.source == .phoneAccess {
                    section("Needs You", .needsYou, in: listing)
                    section("Working", .working, in: listing)
                    section("Done", .done, in: listing)
                    section("Other Sessions", .unknown, in: listing)
                } else {
                    Section {
                        rows(listing.panes, showsState: false)
                    } footer: {
                        if !listing.panes.isEmpty {
                            Text("This host has no phone-access command, so what each session is doing is not known.")
                        }
                    }
                }
            }
        }
        .refreshable { host.isStopped ? host.tryAgain() : await host.refresh() }
        .overlay {
            if host.listing == nil, host.problem == nil {
                ProgressView("Connecting")
            } else if host.listing?.panes.isEmpty == true, host.problem == nil {
                ContentUnavailableView(
                    "No Sessions", systemImage: "rectangle.split.2x2",
                    description: Text("tmux is not running anything on this host."))
            }
        }
        .navigationTitle(host.host.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NetworkBadge(network: host.network) }
                .sharedBackgroundVisibility(.hidden)
        }
        .task(id: host.generation) { await host.keepRefreshing() }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ state: PaneState, in listing: SessionListing) -> some View {
        let panes = listing.panes.filter { $0.state == state }
        if !panes.isEmpty { Section(title) { rows(panes, showsState: true) } }
    }

    private func rows(_ panes: [RemotePane], showsState: Bool) -> some View {
        ForEach(panes) { pane in
            Button {
                model.openPane = host.route(to: pane)
            } label: {
                PaneRow(pane: pane, showsState: showsState)
            }
            .buttonStyle(.plain)
        }
    }
}

extension HostModel {
    func route(to pane: RemotePane) -> PaneRoute {
        PaneRoute(host: id, pane: pane.id, source: listing?.source ?? .tmux, title: pane.displayTitle)
    }
}

struct PaneRow: View {
    let pane: RemotePane
    let showsState: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(pane.displayTitle).font(.body.weight(.medium)).lineLimit(2)
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                if let step = pane.planStep {
                    ProgressView(value: Double(step.done), total: Double(step.total)) {
                        Text("Step \(step.done) of \(step.total)").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 220)
                }
            }
            Spacer(minLength: 0)
            if showsState { StateWord(state: pane.state) }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pane-\(pane.displayTitle)")
    }

    private var detail: String {
        [pane.command, "\(pane.sessionName):\(pane.windowIndex)"].filter { !$0.isEmpty }.joined(separator: " in ")
    }
}

struct StateWord: View {
    let state: PaneState
    /// Raised on the row that is selected in the sidebar, whose fill the
    /// state's colour cannot be read on.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Text(state.word).font(.subheadline.weight(.semibold))
            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(state.color))
    }
}

extension PaneState {
    var word: LocalizedStringKey {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .unknown: "Open"
        }
    }

    // Darker than the system colours in light mode: small orange or green text
    // on white is hard to read.
    var color: Color {
        switch self {
        case .needsYou: Color(light: 0xB34700, dark: 0xFFB05C)
        case .working: Color(light: 0x0A5FB4, dark: 0x7ABBFF)
        case .done: Color(light: 0x1D7A36, dark: 0x6FD88A)
        case .unknown: .secondary
        }
    }
}

extension Color {
    fileprivate init(light: UInt32, dark: UInt32) {
        self.init(
            uiColor: UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
            })
    }
}

/// What is in the way of this host, and the button that gets it out of the way.
struct HostNotice: View {
    @Environment(AppModel.self) private var model
    let host: HostModel

    var body: some View {
        if let problem = host.problem {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    switch problem {
                    case .confirmKey(let key): FirstKey(host: host, key: key)
                    case .keyNotAccepted:
                        Label("This host does not know this device", systemImage: "key").font(.headline)
                        Text("Add this device's public key on the host, then try again. The app does not retry by itself, because sshd locks out a device that is refused too often.")
                            .foregroundStyle(.secondary)
                        if case .success(let key) = model.key { CodeText(text: key.authorizedKeysLine) }
                        HStack {
                            Button("Try Again") { host.tryAgain() }.buttonStyle(.borderedProminent)
                            Button("Copy or Scan the Key") { model.sheet = .key }.buttonStyle(.bordered)
                        }
                    case .refused(let message):
                        Label("Not connected", systemImage: "exclamationmark.shield").font(.headline)
                        Text(message).foregroundStyle(.secondary)
                        Button("Try Again") { host.tryAgain() }.buttonStyle(.bordered)
                    case .other(let message):
                        Label("Not connected", systemImage: "wifi.exclamationmark").font(.headline)
                        Text(message).foregroundStyle(.secondary)
                        Button("Try Again") { host.tryAgain() }.buttonStyle(.bordered)
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
        }
    }
}

/// The key of a host that has none pinned, and what is already known about it.
private struct FirstKey: View {
    @Environment(AppModel.self) private var model
    let host: HostModel
    let key: PresentedHostKey
    @State private var askingAgain = false

    var body: some View {
        let contact = model.book.firstContact(key, for: host.id)
        switch contact {
        case .new:
            Label("Is this your host?", systemImage: "lock.shield").font(.headline)
            Text("This is the first connection. The host shows this key:")
        case .known(let saved):
            Label("You know this machine", systemImage: "checkmark.shield").font(.headline)
            Text("It shows the key you already trust for \(saved.name):")
        case .contradicts(let saved):
            Label("This is not the key of \(saved.name)", systemImage: "exclamationmark.shield").font(.headline)
                .foregroundStyle(.red)
            Text("\(saved.name) is saved at this address, and you trust this key for it:")
            ForEach(saved.pinnedKeys, id: \.self) { CodeText(text: $0.description) }
            Text("Now this address shows another key:")
        }
        CodeText(text: key.fingerprint.description)
            .accessibilityIdentifier("fingerprint")
        if case .contradicts = contact {
            Text("Unless you reinstalled the machine, something else is answering here. Do not trust it.")
            Button("Trust the Other Key") { askingAgain = true }.buttonStyle(.bordered).tint(.red)
                .confirmationDialog("Trust a different key?", isPresented: $askingAgain, titleVisibility: .visible) {
                    Button("Trust the Other Key", role: .destructive) {
                        model.trust(key, for: host.id, doubleChecked: true)
                    }
                } message: {
                    Text("Whoever holds this key will see what you type.")
                }
        } else {
            Text("Compare it with the output of `ssh-keygen -lf` on the host's public key in `/etc/ssh`. Later connections are refused if the key changes.")
                .foregroundStyle(.secondary)
            Button("Trust This Key") { model.trust(key, for: host.id, doubleChecked: false) }
                .buttonStyle(.borderedProminent)
        }
    }
}
