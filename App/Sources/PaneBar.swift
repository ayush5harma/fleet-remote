import FleetRemoteKit
import SwiftUI

/// Moves between the panes of the window, and between one of them and all.
struct PaneBar: View {
    let controller: TerminalController

    var body: some View {
        if let window = controller.window, window.panes.count > 1 {
            HStack(spacing: 0) {
                step("chevron.left", "Previous Pane", window.neighbour(-1))
                switcher(window)
                step("chevron.right", "Next Pane", window.neighbour(1))
                zoom(window)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .glassEffect(.regular.interactive(), in: .capsule)
            .frame(maxWidth: 620)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .environment(\.colorScheme, .dark)
            // Four controls share the width of a phone.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .disabled(controller.phase != .live)
        }
    }

    private func step(_ symbol: String, _ name: LocalizedStringKey, _ pane: RemotePane.ID?) -> some View {
        Button {
            controller.control(.select, pane: pane)
        } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 48, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(name)
    }

    private func zoom(_ window: WindowPanes) -> some View {
        Button {
            controller.control(window.isZoomed ? .showAll : .showOnly)
        } label: {
            Label(
                window.isZoomed ? "All Panes" : "This Pane",
                systemImage: window.isZoomed ? "rectangle.split.2x2" : "arrow.up.left.and.arrow.down.right"
            )
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(.tint.opacity(0.35), in: .capsule)
            .padding(4)
            .contentShape(.rect)
        }
        .accessibilityLabel(window.isZoomed ? "Zoom Out to All Panes" : "Zoom In to This Pane")
        .accessibilityIdentifier("pane-zoom")
    }

    private func switcher(_ window: WindowPanes) -> some View {
        let panes = controller.host.listing?.panes(of: window) ?? []
        let waiting = panes.count { $0.state == .needsYou && $0.id != window.active }
        return Menu {
            ForEach(panes) { pane in
                Button {
                    controller.control(.select, pane: pane.id)
                } label: {
                    Text(pane.displayTitle)
                    // A menu shows no colours, so the word says it all.
                    Text(pane.state.word)
                    if pane.id == window.active { Image(systemName: "checkmark") }
                }
            }
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text("Pane \(window.position) of \(window.panes.count)").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                if waiting > 0 {
                    Text("^[\(waiting) other](inflect: true) waiting").foregroundStyle(PaneState.needsYou.color)
                } else if let state = controller.shownPane?.state, state != .unknown {
                    Text(state.word).foregroundStyle(state.color)
                }
            }
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("Switch Pane")
        .accessibilityValue("\(controller.title), pane \(window.position) of \(window.panes.count)")
        .accessibilityIdentifier("pane-switcher")
    }
}
