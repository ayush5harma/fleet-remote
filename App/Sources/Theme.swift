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

/// The logo of the agent in a pane, as its company publishes it: the file is not
/// recoloured, cropped or animated, which their rules ask for.
struct AgentLogo: View {
    @ScaledMetric(relativeTo: .body) private var scaled = 24
    @ScaledMetric(relativeTo: .body) private var capMiddle = 6
    let brand: AgentBrand

    /// The widest a logo gets, so that large text keeps the row.
    static let widest: CGFloat = 36

    var body: some View {
        let size = min(scaled, Self.widest)
        Group {
            if let letters = brand.letters {
                // Clearly not a logo: the app's own type on the app's own tile.
                Text(letters)
                    .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .frame(width: size, height: size)
                    .background(.quaternary, in: .rect(cornerRadius: size * 0.24, style: .continuous))
            } else if let image {
                // OpenAI's file has its clear space around the symbol, 0.56 of
                // the width: drawn larger, the logos look the same size, and
                // the space lies in the row's own margins.
                let side = brand == .openAI ? size / 0.56 : size
                Image(image).resizable().scaledToFit().frame(width: side, height: side)
            }
        }
        .frame(width: size, height: size)
        // Beside a line of text, on the middle of its capitals.
        .alignmentGuide(.firstTextBaseline) { [middle = min(capMiddle, 14)] in $0[VerticalAlignment.center] + middle }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(brand.name)
        .accessibilityIdentifier("logo-\(brand.rawValue)")
    }

    private var image: ImageResource? {
        switch brand {
        case .claude: .claudeSpark
        case .openAI: .openAIBlossom
        case .antigravity: .agentAntigravity
        case .gemini: .agentGemini
        case .copilot: .agentCopilot
        case .cursor: .agentCursor
        case .openCode: .agentOpenCode
        case .amp: .agentAmp
        case .droid: .agentDroid
        case .goose: .agentGoose
        case .kiro: .agentKiro
        case .mistral: .agentMistral
        case .qwen: .agentQwen
        case .cline: .agentCline
        case .crush: .agentCrush
        case .aider: .agentAider
        case .grok, .kimi, .auggie, .junie, .openHands: nil
        }
    }
}

/// How long ago a pane's window last printed something, which is the only time
/// the host reports. For a pane that waits, that is about how long it has.
struct LastOutput: View {
    let date: Date
    var width: Duration.UnitsFormatStyle.UnitWidth = .narrow

    var body: some View {
        TimelineView(.periodic(from: date, by: 60)) { context in
            let seconds = max(context.date.timeIntervalSince(date), 0)
            Text(seconds < 60 ? "now" : Self.ago(seconds, width: width))
                .monospacedDigit()
                .accessibilityLabel(seconds < 60 ? "active just now" : "last output \(Self.ago(seconds, width: .wide)) ago")
        }
    }

    static func ago(_ seconds: TimeInterval, width: Duration.UnitsFormatStyle.UnitWidth) -> String {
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
