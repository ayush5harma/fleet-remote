import FleetRemoteKit
import SwiftUI

/// Moves between the panes of the window, and between one of them and all.
struct PaneBar: View {
    let controller: TerminalController
    let window: WindowPanes

    var body: some View {
        HStack(spacing: 0) {
            step("chevron.left", "Previous Pane", window.neighbour(-1))
            switcher
            step("chevron.right", "Next Pane", window.neighbour(1))
            zoom
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        // Four controls share the width of a phone.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .disabled(controller.phase != .live)
    }

    private func step(_ symbol: String, _ name: LocalizedStringKey, _ pane: RemotePane.ID?) -> some View {
        Button {
            controller.control(.select, pane: pane)
        } label: {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 48, height: 48).contentShape(.rect)
                .hoverEffect(.highlight)
        }
        .largeContent(name, symbol)
        .accessibilityLabel(name)
    }

    private var zoom: some View {
        Button {
            controller.control(window.isZoomed ? .showAll : .showOnly)
        } label: {
            Image(systemName: window.isZoomed ? "rectangle.split.2x2" : "arrow.up.left.and.arrow.down.right")
                .font(.body.weight(.medium))
                .frame(width: 56, height: 48)
                .contentShape(.rect)
                .hoverEffect(.highlight)
        }
        .largeContent(
            window.isZoomed ? "Zoom Out to All Panes" : "Zoom In to This Pane",
            window.isZoomed ? "rectangle.split.2x2" : "arrow.up.left.and.arrow.down.right"
        )
        .accessibilityLabel(window.isZoomed ? "Zoom Out to All Panes" : "Zoom In to This Pane")
        .accessibilityIdentifier("pane-zoom")
    }

    private var switcher: some View {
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
                    if pane.id == window.active {
                        Image(systemName: "checkmark")
                    } else if pane.state == .needsYou {
                        Image(systemName: pane.state.symbol)
                    }
                }
            }
        } label: {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    Text("Pane \(window.position) of \(window.panes.count)").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                if waiting > 0 {
                    state(.needsYou, Text("^[\(waiting) other](inflect: true) waiting"))
                } else if let shown = controller.shownPane?.state, shown != .unknown {
                    state(shown, Text(shown.word))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
            .hoverEffect(.highlight)
        }
        // The waiting ones stay on top, also in a menu that opens upwards.
        .menuOrder(.fixed)
        .largeContent("Switch Pane", "chevron.up.chevron.down")
        .accessibilityLabel("Switch Pane")
        .accessibilityValue(spoken(waiting: waiting))
        .accessibilityIdentifier("pane-switcher")
    }

    /// Everything the switcher shows, in words.
    private func spoken(waiting: Int) -> Text {
        var value = Text("\(controller.title), pane \(window.position) of \(window.panes.count)")
        if let shown = controller.shownPane?.state, shown != .unknown { value = Text("\(value), \(Text(shown.word))") }
        if waiting > 0 { value = Text("\(value), \(Text("^[\(waiting) other](inflect: true) waiting"))") }
        return value
    }

    private func state(_ state: PaneState, _ words: Text) -> some View {
        HStack(spacing: 4) {
            StateSymbol(state: state)
            words
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(state.color)
    }
}
