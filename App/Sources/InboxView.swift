import FleetRemoteKit
import SwiftUI

extension AppModel {
    /// The sessions of every Mac that still answers.
    var inbox: Inbox {
        Inbox(hosts.map { .init(host: $0.id, name: $0.host.name, panes: $0.listing?.panes ?? [], isLive: $0.problem == nil) })
    }

    func open(_ item: Inbox.Item) {
        guard let host = host(item.host) else { return }
        // Back goes to the list it was opened from, not to a Mac's page.
        if openHost != item.host { openHost = nil }
        openPane = host.route(to: item.pane)
    }
}

/// The first screen on iPhone and the sidebar on iPad: what waits for the user
/// on any Mac, then what works, then the rest, and the Macs.
struct InboxView: View {
    @Environment(AppModel.self) private var model
    let inSidebar: Bool
    /// The order the waiting ones were first seen in, which they keep.
    @State private var order: [Inbox.Item.ID] = []
    /// Off for a moment after the cards changed, so that an answer cannot land
    /// on what has only just moved under the finger.
    @State private var hasSettled = false

    var body: some View {
        let inbox = model.inbox
        let waiting = inbox.needsYou(keeping: order)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                UnreadableNotice()
                // On iPhone a Mac's page has its notice; the sidebar has no
                // pages.
                if inSidebar {
                    ForEach(model.hosts.filter { $0.problem != nil }) { ProblemCard(host: $0) }
                }
                if !waiting.isEmpty {
                    SectionHead("Needs You", symbol: PaneState.needsYou.symbol, color: PaneState.needsYou.color, count: waiting.count)
                    ForEach(waiting) { item in
                        NeedCard(
                            item: item, isOpen: isOpen(item), kind: inSidebar ? "pane" : "waiting", inSidebar: inSidebar,
                            hasSettled: hasSettled)
                    }
                }
                if !inbox.working.isEmpty {
                    SectionHead("Working", count: inbox.working.count)
                    RowGroup(items: inbox.working) { WorkingRow(item: $0, isOpen: isOpen($0)) }
                }
                if !inbox.quiet.isEmpty {
                    SectionHead("Done and Other", count: inbox.quiet.count)
                    RowGroup(items: inbox.quiet) { QuietRow(item: $0, isOpen: isOpen($0)) }
                }
                if !model.hosts.isEmpty {
                    if waiting.isEmpty, inbox.working.isEmpty, inbox.quiet.isEmpty { empty }
                    SectionHead("Macs", count: model.hosts.count)
                    MacPills(inSidebar: inSidebar)
                }
            }
            .padding(.horizontal, inSidebar ? 12 : 16)
            .padding(.bottom, 16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.ground))
        .onChange(of: inbox.needsYou.map(\.id), initial: true) { order = inbox.needsYou(keeping: order).map(\.id) }
        .keepsRefreshing(model.hosts)
        // A loop for each Mac with a pane that waits, so that a slow one holds
        // up only itself. The others are not asked for anything more.
        .task(id: waiting.map(\.id)) { await keepReading(Set(waiting.map(\.host))) }
        .task(id: shape(of: waiting)) {
            hasSettled = false
            try? await Task.sleep(for: .milliseconds(700))
            hasSettled = !Task.isCancelled
        }
        .refreshable { await refreshAll(model.hosts) }
        // Two columns have it beside the list, also when the list is shut.
        .overlay { if !inSidebar, model.hosts.isEmpty, model.book.unreadableEntries == 0 { NoHostsView() } }
        .navigationTitle("Sessions")
        // With a subtitle the bar otherwise sets the title small.
        .toolbarTitleDisplayMode(.inlineLarge)
        .navigationSubtitle(model.hosts.isEmpty ? "" : subtitle(of: inbox))
        .background {
            RefreshShortcut { await refreshAll(model.hosts) }
            KeyShortcut()
        }
        .toolbar { MainToolbar() }
    }

    /// What decides where each card and its answers stand.
    private func shape(of waiting: [Inbox.Item]) -> [String] {
        waiting.map { item in
            let lines = model.host(item.host)?.screens[item.pane.id]?.lines.map(\.text) ?? []
            return "\(item.host) \(item.pane.id) \(lines.joined(separator: "\n"))"
        }
    }

    private func keepReading(_ ids: Set<RemoteHost.ID>) async {
        await withTaskGroup(of: Void.self) { group in
            for host in ids.compactMap(model.host) {
                group.addTask {
                    while !Task.isCancelled {
                        await host.readScreens()
                        try? await Task.sleep(for: .seconds(4))
                    }
                }
            }
        }
    }

    private func isOpen(_ item: Inbox.Item) -> Bool {
        inSidebar && model.openPane?.host == item.host && model.openPane?.pane == item.pane.id
    }

    private var empty: some View {
        let listed = model.hosts.allSatisfy { $0.listing != nil || $0.problem != nil }
        return Text(listed ? "No sessions to show. Start one on a Mac and it appears here." : "Connecting")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
    }

    private func subtitle(of inbox: Inbox) -> String {
        var parts: [String] = []
        if !inbox.needsYou.isEmpty { parts.append("\(inbox.needsYou.count) \(inbox.needsYou.count == 1 ? "needs" : "need") you") }
        if !inbox.working.isEmpty { parts.append("\(inbox.working.count) working") }
        // Beside a terminal the scrolled bar cut it off; the Macs are listed below.
        if !inSidebar { parts.append(model.hosts.count == 1 ? "1 Mac" : "\(model.hosts.count) Macs") }
        return parts.joined(separator: " · ")
    }
}

private struct SectionHead: View {
    let title: LocalizedStringKey
    let symbol: String?
    let color: Color
    let count: Int

    init(_ title: LocalizedStringKey, symbol: String? = nil, color: Color = .secondary, count: Int) {
        (self.title, self.symbol, self.color, self.count) = (title, symbol, color, count)
    }

    var body: some View {
        HStack(spacing: 7) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(title)
        }
        .font(.headline)
        .foregroundStyle(color)
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(count)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// The ground of a card, with the accent's wash on the sidebar's open one.
private struct CardGround: ViewModifier {
    var radius: CGFloat = 24
    var isOpen = false
    var edge: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(isOpen ? Color(.cardRaised) : Color(.card), in: shape)
            .overlay { if let edge { shape.strokeBorder(edge, lineWidth: 1.5) } }
            .contentShape(.hoverEffect, shape)
    }
}

/// A session that waits for the user: the way into it, what it asks, and the
/// answers. The sidebar shows the question only; the terminal is beside it.
private struct NeedCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let item: Inbox.Item
    let isOpen: Bool
    let kind: String
    let inSidebar: Bool
    let hasSettled: Bool

    private var host: HostModel? { model.host(item.host) }

    var body: some View {
        let screen = host?.screens[item.pane.id]
        VStack(spacing: 10) {
            Button {
                model.open(item)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if let brand = item.pane.brand { AgentLogo(brand: brand) }
                        VStack(alignment: .leading, spacing: 2) {
                            TitleLine(title: item.pane.rowTitle, date: item.pane.activity, weight: .semibold)
                            Text(place).font(.footnote).foregroundStyle(.secondary)
                            if let step = item.pane.planStep { PlanBar(step: step) }
                        }
                    }
                    if let screen { excerpt(screen) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(kind)-\(item.pane.displayTitle)")
            .accessibilityValue(Text(PaneState.needsYou.word))
            .accessibilityHint("Opens the session")
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            if !isOpen, let host, let screen { answers(host, screen) }
        }
        .padding(14)
        .modifier(CardGround(isOpen: isOpen, edge: Color(.needsYou)))
    }

    private var place: String {
        [item.hostName, item.pane.command, isOpen ? "open now" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The terminal's own lines, on its own dark ground in either appearance.
    @ViewBuilder
    private func excerpt(_ screen: PaneScreen) -> some View {
        // The sidebar has room for the line that asks.
        let lines = isOpen ? Array(screen.lines.filter(\.isQuestion).suffix(1)) : screen.lines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                if !screen.isWhole, !isOpen { Text("Open to read all of it.").foregroundStyle(.secondary) }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line.text)
                        .foregroundStyle(line.isQuestion ? PaneState.needsYou.color : Color(.terminalText))
                        .lineLimit(isOpen ? 1 : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.footnote.monospaced())
            .multilineTextAlignment(.leading)
            // iOS keeps a picture of the app for its switcher, on disk.
            .privacySensitive()
            .redacted(reason: scenePhase == .active ? [] : .privacy)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(.terminalGround), in: .rect(cornerRadius: 14))
            .environment(\.colorScheme, .dark)
            .accessibilityIdentifier("question")
        }
    }

    @ViewBuilder
    private func answers(_ host: HostModel, _ screen: PaneScreen) -> some View {
        let pane = item.pane.id
        if let note = host.notes[pane] {
            Text(note).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        if screen.isWhole {
            AnswerButtons(title: item.pane.rowTitle, isOn: hasSettled && host.isOpenToAnswer(pane)) { reply in
                Task { await host.answer(reply, in: pane) }
            }
        }
    }
}

/// Six answers in a row, in two where large text needs them.
private struct AnswerButtons: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let isOn: Bool
    let send: (QuickReply) -> Void
    @State private var width = 320.0

    var body: some View {
        // Six of 44 points do not fit a narrow sidebar.
        let columns = typeSize.isAccessibilitySize || width < 294 ? 3 : QuickReply.allCases.count
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            ForEach(QuickReply.allCases, id: \.self) { reply in
                let word = reply == .escape ? "esc" : reply.rawValue
                Button {
                    send(reply)
                } label: {
                    Text(word)
                        .font(.body.weight(.semibold).monospaced())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color(.cardRaised), in: .capsule)
                        .contentShape(.capsule)
                        .hoverEffect(.highlight)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Answer \(word) to \(title)")
                .accessibilityIdentifier("answer-\(word)")
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .disabled(!isOn)
        .opacity(isOn ? 1 : 0.45)
    }
}

/// Title and age. The age goes under the title where large text leaves no room
/// beside it.
private struct TitleLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let date: Date?
    var weight: Font.Weight = .medium

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(title)
                .font(.body.weight(weight))
                .foregroundStyle(Color.primary)
                .lineLimit(large ? nil : 2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let date {
                LastOutput(date: date, width: .abbreviated)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlanBar: View {
    let step: PlanStep

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(step.done), total: Double(step.total))
                .tint(Color(.highlight))
                .frame(maxWidth: 150)
                .accessibilityHidden(true)
            Text("\(step.done) of \(step.total)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("Step \(step.done) of \(step.total)")
        }
        .padding(.top, 3)
    }
}

/// Rows of one card, with a line between them.
private struct RowGroup<Row: View>: View {
    @Environment(AppModel.self) private var model
    let items: [Inbox.Item]
    @ViewBuilder let row: (Inbox.Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id { Divider().padding(.leading, 14) }
                Button {
                    model.open(item)
                } label: {
                    row(item).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("pane-\(item.pane.displayTitle)")
            }
        }
        .clipShape(.rect(cornerRadius: 24))
        .modifier(CardGround())
    }
}

/// The agent's logo, or the state's shape for everything else. Large text leaves
/// the shape to the words; a logo says what no word in the row does.
private struct RowSymbol: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var width = 24
    let pane: RemotePane

    var body: some View {
        if let brand = pane.brand {
            AgentLogo(brand: brand)
        } else if !typeSize.isAccessibilitySize {
            StateSymbol(state: pane.state)
                .font(.body.weight(.medium))
                .foregroundStyle(pane.state.color)
                .frame(width: width)
        }
    }
}

/// The state's shape in a row whose first place the logo has. Nothing for a
/// state that is not known.
private struct SmallState: View {
    let pane: RemotePane

    var body: some View {
        if pane.brand != nil, pane.state != .unknown {
            StateSymbol(state: pane.state).font(.footnote.weight(.semibold)).foregroundStyle(pane.state.color)
        }
    }
}

private struct WorkingRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: Inbox.Item
    let isOpen: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            RowSymbol(pane: item.pane)
            VStack(alignment: .leading, spacing: 2) {
                TitleLine(title: item.pane.rowTitle, date: item.pane.activity)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    SmallState(pane: item.pane)
                    Text([item.hostName, item.pane.stepName ?? item.pane.command].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
                if let step = item.pane.planStep { PlanBar(step: step) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isOpen ? Color(.cardRaised) : .clear)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(item.pane.state.word))
    }
}

private struct QuietRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: Inbox.Item
    let isOpen: Bool

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            RowSymbol(pane: item.pane)
            let layout =
                large
                ? AnyLayout(VStackLayout(alignment: .leading))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text(item.pane.rowTitle)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .lineLimit(large ? nil : 1)
                Text(item.hostName)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(large ? nil : 1)
                if !large { Spacer(minLength: 0) }
                SmallState(pane: item.pane)
                if let date = item.pane.activity {
                    LastOutput(date: date, width: .abbreviated).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(isOpen ? Color(.cardRaised) : .clear)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(item.pane.state.word))
    }
}

/// Two beside each other, one under another for large text.
private struct MacPills: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let inSidebar: Bool

    var body: some View {
        let count = typeSize.isAccessibilitySize || model.hosts.count == 1 ? 1 : 2
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 8) {
            ForEach(model.hosts) { host in
                Button {
                    // The sidebar stays; the Mac's page comes over it.
                    if inSidebar { model.sheet = .mac(host.id) } else { model.openHost = host.id }
                } label: {
                    MacPill(host: host)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("host-\(host.host.name)")
                .removable(host)
            }
        }
    }
}

private struct MacPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let host: HostModel

    var body: some View {
        HStack(spacing: 7) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: host.problem == nil ? "desktopcomputer" : "exclamationmark.triangle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(host.host.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(state).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.approvals.isOffered(by: host.id) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Asks this \(Device.name) before sudo")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .modifier(CardGround(radius: 18))
    }

    /// The network's name where all is well.
    private var state: String {
        guard host.problem == nil, host.listing != nil else { return host.connection }
        return switch host.network {
        case .tailscale, .netbird: host.network?.label ?? "Connected"
        default: "Connected"
        }
    }
}

/// What is in the way of a Mac, in the sidebar.
private struct ProblemCard: View {
    let host: HostModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(host.host.name).font(.headline).accessibilityAddTraits(.isHeader)
            HostNotice(host: host, compact: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardGround())
    }
}
