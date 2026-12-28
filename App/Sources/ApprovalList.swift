import FleetRemoteKit
import SwiftUI

/// All that wait, on every Mac. Each is opened, read and answered by itself.
struct ApprovalList: View {
    @Environment(ApprovalCenter.self) private var center
    /// In the order they had when this came up. Those that come later go to the
    /// end and those that ended stay, so that no row moves under a finger.
    @State private var rows: [ApprovalQueue.Item] = []

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let waiting = center.queue.waiting()
                List {
                    ForEach(rows) { item in
                        Button { center.open(item) } label: {
                            Row(item: item, asker: center.queue.asker(of: item.id), isWaiting: waiting.contains(item))
                        }
                        .buttonStyle(.plain)
                        .disabled(!waiting.contains(item))
                        .accessibilityIdentifier("waiting-\(item.id.request)")
                        .card()
                    }
                    Text("Each needs its own \(Biometry.name). Open one to approve or deny it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .card()
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color(.card))
                .navigationTitle(waiting.isEmpty ? "None is waiting" : "\(waiting.count) waiting")
                .navigationSubtitle(waiting.isEmpty ? "" : "soonest to expire first")
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back", systemImage: "chevron.backward") { center.closeAll() }
                        .accessibilityIdentifier("approval-back")
                }
            }
        }
        .interactiveDismissDisabled()
        .presentationDetents([.large])
        .presentationBackground(Color(.card))
        .onChange(of: center.queue.items, initial: true) { _, items in
            let new = items.filter { new in !rows.contains { $0.id == new.id } }
            // Kept for the finger's sake, but not without end.
            if rows.count + new.count > 40 { rows.removeAll { row in !items.contains { $0.id == row.id } } }
            rows += new
        }
    }
}

extension View {
    /// A row of its own on the list's ground, without the list's lines.
    fileprivate func card() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }
}

private struct Row: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: ApprovalQueue.Item
    let asker: Asker?
    let isWaiting: Bool

    private var request: ApprovalRequest? { try? item.content.get() }
    private var folder: [Asker.Part] { request.map { [.app(" in "), .its($0.folder)] } ?? [] }
    private var pane: [Asker.Part] {
        guard let pane = [asker?.pane, request?.pane].compactMap(\.self).first(where: { !$0.isEmpty }) else { return [] }
        return [.app(" \u{00B7} Pane "), .its(pane)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let top = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            top {
                Text(asker == nil ? "No names from the Mac" : "By its own account")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isWaiting {
                    HStack(spacing: 4) {
                        TimeLeft(seconds: item.secondsLeft(), hasExpired: false)
                        Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                } else {
                    Text(item.hasExpired() ? "Expired" : "No longer waiting").font(.subheadline)
                }
            }
            RequestText(Asker.name(asker, request), style: .headline, lines: 2)
            if let request {
                RequestText(words: request.arguments, emptyIs: "\u{27E8}empty\u{27E9}", style: .subheadline, lines: 3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.terminalGround), in: .rect(cornerRadius: 14))
                    .environment(\.colorScheme, .dark)
                if let first = request.warnings.first {
                    // The sheet has all of them. Here, that there is one.
                    let more = request.warnings.count - 1
                    Label {
                        Text(verbatim: more > 0 ? "\(first.title), and \(more) more" : first.title)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.needsYou))
                }
            } else {
                Text("A request that cannot be approved here").font(.body)
            }
            Group {
                // What the request says itself, and then what its session does.
                RequestText([.app("On \(item.hostName)")] + folder + pane, style: .footnote, lines: 3)
                if let asker, !asker.why.isEmpty { RequestText(asker.says, style: .footnote, lines: 2) }
            }
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.cardRaised), in: .rect(cornerRadius: 22))
        .opacity(isWaiting ? 1 : 0.45)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
