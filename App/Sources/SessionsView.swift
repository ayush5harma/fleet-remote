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
                } else if !listing.panes.isEmpty {
                    Section {
                        rows(listing.panes, showsState: false)
                    } footer: {
                        Text("This Mac has no phone-access command, so what each session is doing is not known.")
                    }
                }
            }
        }
        .refreshable { host.isStopped ? host.tryAgain() : await host.refresh() }
        .overlay {
            if host.listing == nil, host.problem == nil {
                ProgressView("Connecting")
            } else if host.listing?.panes.isEmpty == true, host.problem == nil {
                ContentUnavailableView {
                    Label("No Sessions", systemImage: "rectangle.split.2x2")
                } description: {
                    Text("Start a session on \(host.host.name) and it appears here.")
                } actions: {
                    Button("Check Again") { Task { await host.refresh() } }.buttonStyle(.prominent)
                }
            }
        }
        .navigationTitle(host.host.name)
        .navigationSubtitle(host.connection)
        .navigationBarTitleDisplayMode(.inline)
        .background { RefreshShortcut { await host.refresh() } }
        .task(id: host.generation) { await host.keepRefreshing() }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ state: PaneState, in listing: SessionListing) -> some View {
        let panes = listing.panes.filter { $0.state == state }
        if !panes.isEmpty {
            Section {
                rows(panes, showsState: true)
            } header: {
                if state == .needsYou { NeedsYouHeader(count: panes.count) } else { Text(title) }
            }
        }
    }

    private func rows(_ panes: [RemotePane], showsState: Bool) -> some View {
        ForEach(panes) { pane in
            Button {
                model.openPane = host.route(to: pane)
            } label: {
                PaneRow(pane: pane, showsState: showsState)
            }
            .buttonStyle(.plain)
            .waitingBackground(showsState && pane.state == .needsYou)
        }
    }
}

extension HostModel {
    func route(to pane: RemotePane) -> PaneRoute {
        PaneRoute(host: id, pane: pane.id, source: listing?.source ?? .tmux, title: pane.displayTitle)
    }

    var waiting: [RemotePane] { listing?.panes.filter { $0.state == .needsYou } ?? [] }

    /// The host's state in a few words, quiet when all is well.
    var connection: String {
        switch problem {
        case .confirmKey: return "Confirm its key"
        case .keyNotAccepted: return "Does not know this \(Device.name)"
        case .refused, .other: return "Not connected"
        case nil: break
        }
        guard listing != nil else { return "Connecting" }
        return switch network {
        case .tailscale, .netbird: "Connected over \(network?.label ?? "")"
        default: "Connected"
        }
    }
}

struct NeedsYouHeader: View {
    let count: Int

    var body: some View {
        Label("Needs You", systemImage: PaneState.needsYou.symbol)
            .font(.headline)
            .foregroundStyle(PaneState.needsYou.color)
            .textCase(nil)
            .accessibilityValue("\(count)")
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The faint ground of a row that waits for the user, on a list whose rows
    /// cannot be selected: a row's own background would hide the selection.
    @ViewBuilder
    func waitingBackground(_ waits: Bool) -> some View {
        if waits {
            listRowBackground(
                Color(.secondarySystemGroupedBackground).overlay(Color(.needsYou).opacity(0.1)))
        } else {
            self
        }
    }
}

struct PaneRow: View {
    let pane: RemotePane
    let showsState: Bool
    /// Given where rows of several hosts are mixed.
    var hostName: String? = nil
    /// The sidebar's open row, on whose wash grey text does not read.
    var isOpen = false
    /// What the row is called by a test.
    var kind = "pane"

    var body: some View {
        PaneRowContent(pane: pane, showsState: showsState, hostName: hostName, quiet: isOpen ? .primary : .secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(kind)-\(pane.displayTitle)")
    }
}

/// Every colour is named: the sidebar turns unnamed text white on the row it
/// takes for selected, and the wash drawn there is pale.
private struct PaneRowContent: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth = 24
    let pane: RemotePane
    let showsState: Bool
    let hostName: String?
    /// The colour of what is second to the title.
    let quiet: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if showsState {
                StateSymbol(state: pane.state)
                    .font(.body.weight(.medium))
                    .foregroundStyle(stateColor)
                    .frame(width: symbolWidth)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(pane.displayTitle)
                    .font(.body.weight(pane.state == .needsYou ? .semibold : .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                detail
                    .font(.subheadline)
                    .foregroundStyle(quiet)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                if let step = pane.planStep {
                    HStack(spacing: 8) {
                        ProgressView(value: Double(step.done), total: Double(step.total))
                            .tint(Color(.highlight))
                            .frame(maxWidth: 140)
                            .accessibilityHidden(true)
                        Text("\(step.done)/\(step.total)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(quiet)
                            .accessibilityLabel("Step \(step.done) of \(step.total)")
                    }
                }
                // Beside the title it would leave large text no room.
                if typeSize.isAccessibilitySize { time }
            }
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize { time }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
    }

    /// A quiet state takes the quiet colour, which the open row darkens.
    private var stateColor: Color {
        pane.state == .done || pane.state == .unknown ? quiet : pane.state.color
    }

    private var detail: Text {
        // Among several hosts, which one is all there is room to say.
        let place =
            hostName
            ?? [pane.command, "\(pane.sessionName):\(pane.windowIndex)"].filter { !$0.isEmpty }.joined(separator: " · ")
        guard showsState else { return Text(place) }
        let word = Text(pane.state.word).fontWeight(pane.state == .needsYou ? .semibold : .regular)
            .foregroundStyle(stateColor)
        return Text("\(word) · \(place)")
    }

    @ViewBuilder
    private var time: some View {
        if let activity = pane.activity {
            LastOutput(date: activity).font(.subheadline).foregroundStyle(quiet)
        }
    }
}

/// Command-R where there is a keyboard; the finger pulls the list instead.
struct RefreshShortcut: View {
    let refresh: () async -> Void

    var body: some View {
        Button("Refresh") { Task { await refresh() } }
            .keyboardShortcut("r", modifiers: .command)
            .hidden()
    }
}

/// The one filled button of a state, in the green that white text reads on.
extension PrimitiveButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}

struct ProminentButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(.borderedProminent)
            .tint(Color(.accentFill))
            .controlSize(.large)
    }
}

/// What is in the way of this host, and the button that gets it out of the way.
struct HostNotice: View {
    @Environment(AppModel.self) private var model
    let host: HostModel
    /// In the sidebar, under the Mac's name: the words and the button.
    var compact = false

    var body: some View {
        if let problem = host.problem {
            // The sidebar has the host's section already.
            if compact { notice(problem) } else { Section { notice(problem) } }
        }
    }

    private func notice(_ problem: HostModel.Problem) -> some View {
                VStack(alignment: .leading, spacing: 12) {
                    switch problem {
                    case .confirmKey(let key): FirstKey(host: host, key: key, compact: compact)
                    case .keyNotAccepted:
                        NoticeTitle("This Mac does not know this \(Device.name)", symbol: "key", compact: compact)
                        Text("Add this \(Device.name)'s public key on the Mac, then try again. The app does not retry by itself, because the Mac locks out a device that is refused too often.")
                            .foregroundStyle(.secondary)
                        if case .success(let key) = model.key { CodeText(text: key.authorizedKeysLine) }
                        Button { model.sheet = .key } label: { Text("Copy or Scan the Key").frame(maxWidth: .infinity) }
                            .buttonStyle(.prominent)
                        Button { host.tryAgain() } label: { Text("Try Again").frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.borderless)
                    case .refused(let message):
                        if !compact { NoticeTitle("Not connected", symbol: "exclamationmark.shield", compact: false) }
                        Text(message).foregroundStyle(.secondary)
                        tryAgain
                    case .other(let message):
                        if !compact { NoticeTitle("Not connected", symbol: "wifi.exclamationmark", compact: false) }
                        Text(message).foregroundStyle(.secondary)
                        tryAgain
                    }
                }
                .font(.subheadline)
                .padding(.vertical, compact ? 4 : 8)
    }

    private var tryAgain: some View {
        Button { host.tryAgain() } label: { Text("Try Again").frame(maxWidth: .infinity) }
            .buttonStyle(.prominent)
    }
}

/// The symbol above the words, so that large text has the whole width.
private struct NoticeTitle: View {
    let title: LocalizedStringKey
    let symbol: String
    let tint: Color
    let compact: Bool

    init(_ title: LocalizedStringKey, symbol: String, tint: Color = .secondary, compact: Bool) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.compact = compact
    }

    var body: some View {
        if !compact { Image(systemName: symbol).font(.title).foregroundStyle(tint).accessibilityHidden(true) }
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

/// The key of a host that has none pinned, and what is already known about it.
private struct FirstKey: View {
    @Environment(AppModel.self) private var model
    let host: HostModel
    let key: PresentedHostKey
    let compact: Bool
    @State private var askingAgain = false

    var body: some View {
        let contact = model.book.firstContact(key, for: host.id)
        switch contact {
        case .new:
            NoticeTitle("Is this your Mac?", symbol: "lock.shield", compact: compact)
            Text("This is the first connection. The Mac shows this key:")
        case .known(let saved):
            NoticeTitle("You know this Mac", symbol: "checkmark.shield", compact: compact)
            Text("It shows the key you already trust for \(saved.name):")
        case .contradicts(let saved):
            NoticeTitle("This is not the key of \(saved.name)", symbol: "exclamationmark.shield", tint: .red, compact: compact)
            Text("\(saved.name) is saved at this address, and you trust this key for it:")
            ForEach(saved.pinnedKeys, id: \.self) { CodeText(text: $0.description) }
            Text("Now this address shows another key:")
        }
        CodeText(text: key.fingerprint.description)
            .accessibilityIdentifier("fingerprint")
        if case .contradicts = contact {
            Text("Unless you reinstalled the Mac, something else is answering here. Do not trust it.")
            Button { askingAgain = true } label: { Text("Trust the Other Key").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large).tint(.red)
                .confirmationDialog("Trust a different key?", isPresented: $askingAgain, titleVisibility: .visible) {
                    Button("Trust the Other Key", role: .destructive) {
                        model.trust(key, for: host.id, doubleChecked: true)
                    }
                } message: {
                    Text("Whoever holds this key will see what you type.")
                }
        } else {
            Text("Compare it with the output of `ssh-keygen -lf` on the Mac's public key in `/etc/ssh`. Later connections are refused if the key changes.")
                .foregroundStyle(.secondary)
            Button { model.trust(key, for: host.id, doubleChecked: false) } label: {
                Text("Trust This Key").frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
        }
    }
}
