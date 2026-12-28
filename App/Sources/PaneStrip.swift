import FleetRemoteKit
import SwiftUI

/// Every pane of the window with its state, one tap away, and the button from
/// one of them to all and back.
struct PaneStrip: View {
    let controller: TerminalController
    let window: WindowPanes

    var body: some View {
        HStack(spacing: 2) {
            ViewThatFits(in: .horizontal) {
                segments
                ScrollView(.horizontal) { segments }
                    .scrollIndicators(.hidden)
                    .clipShape(.capsule)
            }
            Divider().frame(height: 26).padding(.horizontal, 3)
            zoom
        }
        .padding(4)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        // The controls under a terminal stop growing; a long press shows one big.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .disabled(controller.phase != .live)
    }

    /// In tmux's order, so that a pane keeps its place.
    private var segments: some View {
        let known = controller.host.listing?.panes ?? []
        return HStack(spacing: 2) {
            ForEach(Array(window.panes.enumerated()), id: \.element) { index, id in
                segment(index + 1, id, known.first { $0.id == id })
            }
        }
    }

    private func segment(_ position: Int, _ id: RemotePane.ID, _ pane: RemotePane?) -> some View {
        let shown = id == window.active
        let state = pane?.state ?? .unknown
        let tint: Color = state == .unknown || state == .done ? .primary : state.color
        return Button {
            if !shown { controller.control(.select, pane: id) }
        } label: {
            HStack(spacing: 5) {
                StateSymbol(state: state)
                if shown, state != .unknown {
                    Text("\(position) · \(Text(state.word))")
                } else {
                    Text("\(position)")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(shown ? tint : state.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(minWidth: 46, maxWidth: shown ? .infinity : nil, minHeight: 44)
            .background(shown ? tint.opacity(0.16) : .clear, in: .capsule)
            .contentShape(.rect)
            .hoverEffect(.highlight)
        }
        .accessibilityShowsLargeContentViewer {
            Label(pane?.displayTitle ?? "Pane \(position)", systemImage: state.symbol)
        }
        .accessibilityLabel(spoken(position, pane))
        .accessibilityAddTraits(shown ? .isSelected : [])
        .accessibilityIdentifier("pane-segment-\(position)")
    }

    private func spoken(_ position: Int, _ pane: RemotePane?) -> Text {
        var value = Text("Pane \(position) of \(window.panes.count)")
        if let pane { value = Text("\(value), \(pane.displayTitle)") }
        if let state = pane?.state, state != .unknown { value = Text("\(value), \(Text(state.word))") }
        return value
    }

    private var zoom: some View {
        let symbol = window.isZoomed ? "square.grid.2x2" : "arrow.up.left.and.arrow.down.right"
        let name: LocalizedStringKey = window.isZoomed ? "Zoom Out to All Panes" : "Zoom In to This Pane"
        return Button {
            controller.control(window.isZoomed ? .showAll : .showOnly)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 48, height: 44)
                .contentShape(.rect)
                .hoverEffect(.highlight)
        }
        .largeContent(name, symbol)
        .accessibilityLabel(name)
        .accessibilityIdentifier("pane-zoom")
    }
}

/// The next session that waits, on any Mac, one tap from this one.
struct NextPill: View {
    let item: Inbox.Item
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: PaneState.needsYou.symbol)
                    .foregroundStyle(PaneState.needsYou.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Next: \(item.pane.rowTitle)").font(.subheadline.weight(.semibold)).lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text("\(item.hostName) · \(since(context.date))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            // In the label: drawn over the glass it did not show.
            .overlay { Capsule().strokeBorder(Color(.needsYou), lineWidth: 1.5) }
            .contentShape(.capsule)
            .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("next-waiting")
    }

    private func since(_ now: Date) -> String {
        guard let activity = item.pane.activity else { return "waiting" }
        let seconds = max(now.timeIntervalSince(activity), 0)
        return seconds < 60 ? "started waiting just now" : "waiting \(LastOutput.ago(seconds, width: .abbreviated))"
    }
}
