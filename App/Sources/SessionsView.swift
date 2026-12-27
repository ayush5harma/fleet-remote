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
        .refreshable { await host.refresh() }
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

    var body: some View {
        Text(word).font(.subheadline.weight(.semibold)).foregroundStyle(color)
    }

    private var word: LocalizedStringKey {
        switch state {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .unknown: "Open"
        }
    }

    // Darker than the system colours in light mode: small orange or green text
    // on white is hard to read.
    private var color: Color {
        switch state {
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
    @Environment(\.showSheet) private var showSheet
    let host: HostModel

    var body: some View {
        if let problem = host.problem {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    switch problem {
                    case .confirmKey(let key):
                        Label("Is this your host?", systemImage: "lock.shield").font(.headline)
                        Text("This is the first connection. The host shows this key:")
                        CodeText(text: key.fingerprint.description)
                            .accessibilityIdentifier("fingerprint")
                        Text("Compare it with the output of `ssh-keygen -lf` on the host's public key in `/etc/ssh`. Later connections are refused if the key changes.")
                            .foregroundStyle(.secondary)
                        Button("Trust This Key") { model.trust(key, for: host.id) }
                            .buttonStyle(.borderedProminent)
                    case .keyNotAccepted:
                        Label("This host does not know this device", systemImage: "key").font(.headline)
                        Text("Add this device's public key on the host. The app keeps trying.")
                            .foregroundStyle(.secondary)
                        Button("Show the Key") { showSheet(.key) }.buttonStyle(.borderedProminent)
                    case .other(let message):
                        Label("Not connected", systemImage: "wifi.exclamationmark").font(.headline)
                        Text(message).foregroundStyle(.secondary)
                        Button("Try Again") { Task { await host.refresh() } }.buttonStyle(.bordered)
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
        }
    }
}
