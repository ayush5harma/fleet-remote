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
                    Section {
                        ForEach(rows) { item in
                            Button { center.open(item) } label: {
                                Row(item: item, asker: center.queue.asker(of: item.id), isWaiting: waiting.contains(item))
                            }
                            .buttonStyle(.plain)
                            .disabled(!waiting.contains(item))
                            .accessibilityIdentifier("waiting-\(item.id.request)")
                        }
                    } footer: {
                        Text("Each needs its own \(Biometry.name).")
                    }
                }
                .navigationTitle(waiting.isEmpty ? "None is waiting" : "\(waiting.count) waiting")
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
        .onChange(of: center.queue.items, initial: true) { _, items in
            let new = items.filter { new in !rows.contains { $0.id == new.id } }
            // Kept for the finger's sake, but not without end.
            if rows.count + new.count > 40 { rows.removeAll { row in !items.contains { $0.id == row.id } } }
            rows += new
        }
    }
}

private struct Row: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: ApprovalQueue.Item
    let asker: Asker?
    let isWaiting: Bool

    private var request: ApprovalRequest? { try? item.content.get() }
    private var folder: [Asker.Part] { request.map { [.app(" in "), .its($0.folder)] } ?? [] }
    private var pane: String? { [asker?.pane, request?.pane].compactMap(\.self).first { !$0.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if asker != nil { Text("By its own account").font(.caption).foregroundStyle(.secondary) }
            let top = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            top {
                RequestText(Asker.name(asker, request), style: .subheadline, lines: 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isWaiting {
                    TimeLeft(seconds: item.secondsLeft(), hasExpired: false)
                } else {
                    Text(item.hasExpired() ? "Expired" : "No longer waiting").font(.subheadline)
                }
            }
            if let request {
                RequestText(words: request.arguments, emptyIs: "⟨empty⟩", style: .body, lines: 3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.terminalGround), in: .rect(cornerRadius: 12))
                    .environment(\.colorScheme, .dark)
            } else {
                Text("A request that cannot be approved here").font(.body)
            }
            Group {
                // What the request says itself, and then what its session does.
                RequestText([.app("On \(item.hostName)")] + folder, style: .footnote, lines: 2)
                if let pane { RequestText([.app("Pane "), .its(pane)], style: .footnote, lines: 1) }
                if let asker, !asker.why.isEmpty { RequestText(asker.says, style: .footnote, lines: 2) }
            }
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .opacity(isWaiting ? 1 : 0.45)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
