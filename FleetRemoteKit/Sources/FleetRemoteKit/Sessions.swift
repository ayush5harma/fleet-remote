import Foundation

/// What an agent in a pane is doing, as the host reports it.
public enum PaneState: Hashable, Sendable {
    case needsYou
    case working
    case done
    /// The host said nothing, or a word this version does not know.
    case unknown

    public init(contractValue: String) {
        switch contractValue {
        case "needs-you": self = .needsYou
        case "working": self = .working
        case "done": self = .done
        default: self = .unknown
        }
    }

    var rank: Int {
        switch self {
        case .needsYou: 0
        case .working: 1
        case .done: 2
        case .unknown: 3
        }
    }
}

/// A step of an agent's plan, when the pane title carries one ("4/6 Run tests").
public struct PlanStep: Hashable, Sendable {
    public var done: Int
    public var total: Int
    public var name: String

    /// Only at the start of the title or right after a progress bar or a
    /// separator: "fix the 3/4 inch bug" is a title, not a plan.
    public static func parse(_ title: String) -> PlanStep? {
        split(title)?.step
    }

    /// Bars and separators that agents draw before the numbers.
    private static let decoration = Set("▓▒░█■□|·:•-–—".unicodeScalars)
    private static let decorationSet = CharacterSet(charactersIn: "▓▒░█■□|·:•-–—").union(.whitespaces)

    /// The step, and what the title says besides it. One pass and no regular
    /// expression: any program can set a title, and a pattern that backtracks
    /// can be made to run for seconds.
    static func split(_ title: String) -> (step: PlanStep, rest: String)? {
        let text = Array(title.unicodeScalars)
        func string(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(text[range])) }
        func isSpace(_ index: Int) -> Bool { text[index].properties.isWhitespace }

        /// Up to three digits at `index`, which moves past them.
        func number(_ index: inout Int) -> Int? {
            var value: Int?
            let end = min(index + 3, text.count)
            while index < end, let digit = text[index].value.checkedDigit {
                value = (value ?? 0) * 10 + digit
                index += 1
            }
            return value
        }

        var start = 0
        while start < text.count {
            // The numbers count at the start, or after a run of decoration.
            guard start == 0 || decoration.contains(text[start - 1]) && !decoration.contains(text[start]) else {
                start += 1
                continue
            }
            var index = start
            while index < text.count, isSpace(index) { index += 1 }
            let afterSpaces = index
            if let done = number(&index), index < text.count, text[index] == "/" {
                index += 1
                if let total = number(&index), total > 0, done <= total, index == text.count || isSpace(index) {
                    let kept = string(0..<start).trimmingCharacters(in: decorationSet)
                    let name = string(index..<text.count).trimmingCharacters(in: .whitespaces)
                    return (PlanStep(done: done, total: total, name: name), kept)
                }
            }
            start = max(afterSpaces, start + 1)
        }
        return nil
    }
}

extension UInt32 {
    fileprivate var checkedDigit: Int? { (48...57).contains(self) ? Int(self) - 48 : nil }
}

/// One tmux pane, flattened with the session and window it is in: a pane is
/// what the user looks for and what the app attaches to.
public struct RemotePane: Identifiable, Hashable, Sendable {
    /// tmux's pane id, such as `%1`. It stays the same while the pane lives,
    /// wherever it moves, which is why it is the attach target.
    public let id: String
    public let sessionName: String
    public let sessionAttached: Bool
    public let windowIndex: Int
    public let windowName: String
    public let title: String
    public let command: String
    public let state: PaneState
    public let activity: Date?
    public let width: Int?
    public let height: Int?

    /// Worked out here, once and off the main thread, and not for every row
    /// that is drawn.
    public let planStep: PlanStep?
    /// The title without the plan's numbers and bar, which a row draws itself.
    public let displayTitle: String
    /// What a row of the inbox is called, with the plan's step apart from it
    /// where the title has both.
    public let rowTitle: String
    public let stepName: String?

    /// More than a row shows. Names and titles can be set to anything.
    static let longestText = 256

    public init(
        id: String, sessionName: String, sessionAttached: Bool = false, windowIndex: Int = 0, windowName: String = "",
        title: String = "", command: String = "", state: PaneState = .unknown, activity: Date? = nil,
        width: Int? = nil, height: Int? = nil
    ) {
        // By scalars: one visible character can carry any number of marks.
        func short(_ text: String) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.prefix(Self.longestText)))
        }
        self.id = id
        self.sessionName = short(sessionName)
        self.sessionAttached = sessionAttached
        self.windowIndex = windowIndex
        self.windowName = short(windowName)
        self.title = short(title)
        self.command = short(command)
        self.state = state
        self.activity = activity
        self.width = width
        self.height = height

        // The logo says whose session it is. The star an agent starts its title
        // with is also an emoji, which iOS draws as a green square.
        let told = AgentBrand(command: self.command) == nil ? self.title : AgentBrand.withoutMark(self.title)
        let parts = PlanStep.split(told)
        planStep = parts?.step
        let shown = parts.map { [$0.rest, $0.step.name].filter { !$0.isEmpty }.joined(separator: ": ") }
        displayTitle =
            [shown ?? told, self.windowName, self.sessionName]
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? id
        if let parts, !parts.rest.isEmpty, !parts.step.name.isEmpty {
            (rowTitle, stepName) = (parts.rest, parts.step.name)
        } else {
            (rowTitle, stepName) = (displayTitle, nil)
        }
    }

    func running(_ command: String) -> RemotePane {
        RemotePane(
            id: id, sessionName: sessionName, sessionAttached: sessionAttached, windowIndex: windowIndex,
            windowName: windowName, title: title, command: command, state: state, activity: activity, width: width,
            height: height)
    }

    /// tmux ids are `%` and digits. Anything else is never put in a command.
    public static func isValidID(_ id: String) -> Bool {
        id.hasPrefix("%") && (2...12).contains(id.utf8.count)
            && id.utf8.dropFirst().allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }
}

public struct SessionListing: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case phoneAccess
        /// A host without `phone-access`: states are not known.
        case tmux
    }

    public var source: Source
    public var hostName: String?
    public var panes: [RemotePane]

    public init(source: Source, hostName: String? = nil, panes: [RemotePane]) {
        self.source = source
        self.hostName = hostName
        self.panes = panes.sorted(by: Self.comesBefore)
    }

    /// The ones that wait for the user first, then the most recently active.
    static func comesBefore(_ a: RemotePane, _ b: RemotePane) -> Bool {
        if a.state.rank != b.state.rank { return a.state.rank < b.state.rank }
        let (left, right) = (a.activity ?? .distantPast, b.activity ?? .distantPast)
        if left != right { return left > right }
        // A stable last word, so rows do not swap places on every refresh.
        if a.sessionName != b.sessionName { return a.sessionName < b.sessionName }
        if a.windowIndex != b.windowIndex { return a.windowIndex < b.windowIndex }
        return a.id.count == b.id.count ? a.id < b.id : a.id.count < b.id.count
    }
}
