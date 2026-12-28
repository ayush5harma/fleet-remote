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
        case .unknown: "apple.terminal"
        }
    }

    var color: Color {
        switch self {
        case .needsYou: Color(.needsYou)
        case .working: Color(.highlight)
        case .done, .unknown: .secondary
        }
    }
}

extension View {
    /// The bottom controls stop growing at large text, so a long press shows
    /// each one big instead.
    func largeContent(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    /// Whether the software keyboard is up, not the small bar iPadOS shows with
    /// a hardware one.
    func tracksKeyboard(_ isUp: Binding<Bool>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            isUp.wrappedValue =
                (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect).map { $0.height > 120 } ?? false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isUp.wrappedValue = false
        }
    }
}

/// What to call the thing in the user's hand.
@MainActor enum Device {
    static var name: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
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

/// Put in a list row's background, takes the focus ring off the row's cell.
/// Around a background of one's own the ring is square, a second outline around
/// the rounded one, and the selection follows the keyboard, so the fill already
/// says where it is. focusEffectDisabled() left the ring on a freshly erased
/// iPad simulator (iPadOS 27), so the cell is asked itself.
struct NoCellFocusRing: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            var view = superview
            while let current = view, !(current is UICollectionViewCell) { view = current.superview }
            view?.focusEffect = nil
        }
    }

    func makeUIView(context: Context) -> Probe { Probe() }

    // A cell is configured anew when its row changes.
    func updateUIView(_ view: Probe, context: Context) { view.setNeedsLayout() }
}
