import FleetRemoteKit
import SwiftUI

/// How a state looks everywhere it is named. Each has a word and a shape of its
/// own, so that none depends on its colour.
extension PaneState {
    var word: LocalizedStringKey {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .unknown: "Open"
        }
    }

    var symbol: String {
        switch self {
        case .needsYou: "exclamationmark.bubble.fill"
        case .working: "progress.indicator"
        case .done: "checkmark"
        case .unknown: "terminal"
        }
    }

    var color: Color {
        switch self {
        case .needsYou: Color(.needsYou)
        case .working: .accentColor
        case .done, .unknown: .secondary
        }
    }
}

struct StateSymbol: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: PaneState

    var body: some View {
        Image(systemName: state.symbol)
            .symbolEffect(.variableColor.iterative, isActive: state == .working && !reduceMotion)
            .accessibilityHidden(true)
    }
}

/// How long ago a pane's window last printed something, which is the only time
/// the host reports. For a pane that waits, that is about how long it has.
struct LastOutput: View {
    let date: Date

    var body: some View {
        TimelineView(.periodic(from: date, by: 60)) { context in
            let seconds = max(context.date.timeIntervalSince(date), 0)
            Text(seconds < 60 ? "now" : Self.ago(seconds, width: .narrow))
                .monospacedDigit()
                .accessibilityLabel(seconds < 60 ? "active just now" : "last output \(Self.ago(seconds, width: .wide)) ago")
        }
    }

    private static func ago(_ seconds: TimeInterval, width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        Duration.seconds(Int(seconds)).formatted(
            .units(allowed: [.days, .hours, .minutes], width: width, maximumUnitCount: 1, fractionalPart: .hide(rounded: .down)))
    }
}

/// The colours of the terminal. Dark is the default, because a program chooses
/// its colours for the screen at the desk, which the host cannot tell it about.
enum TerminalAppearance: String, CaseIterable {
    case dark, system

    static let key = "terminalAppearance"

    var scheme: ColorScheme? { self == .dark ? .dark : nil }
}
