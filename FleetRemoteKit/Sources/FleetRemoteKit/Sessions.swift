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

    /// The step, and what the title says besides it.
    static func split(_ title: String) -> (step: PlanStep, rest: String)? {
        let pattern = /^(?:(.*?)[▓▒░█■□|·:•\-–—]+)?\s*(\d{1,3})\/(\d{1,3})(?:\s+(.*))?$/
        guard let match = try? pattern.firstMatch(in: title), let done = Int(match.2), let total = Int(match.3),
            total > 0, done <= total
        else { return nil }
        let decoration = CharacterSet(charactersIn: "▓▒░█■□|·:•-–—").union(.whitespaces)
        return (
            PlanStep(done: done, total: total, name: match.4.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""),
            match.1.map { $0.trimmingCharacters(in: decoration) } ?? ""
        )
    }
}

/// One tmux pane, flattened with the session and window it is in: a pane is
/// what the user looks for and what the app attaches to.
public struct RemotePane: Identifiable, Hashable, Sendable {
    /// tmux's pane id, such as `%1`. It stays the same while the pane lives,
    /// wherever it moves, which is why it is the attach target.
    public var id: String
    public var sessionName: String
    public var sessionAttached: Bool
    public var windowIndex: Int
    public var windowName: String
    public var title: String
    public var command: String
    public var state: PaneState
    public var activity: Date?
    public var width: Int?
    public var height: Int?

    public init(
        id: String, sessionName: String, sessionAttached: Bool = false, windowIndex: Int = 0, windowName: String = "",
        title: String = "", command: String = "", state: PaneState = .unknown, activity: Date? = nil,
        width: Int? = nil, height: Int? = nil
    ) {
        self.id = id
        self.sessionName = sessionName
        self.sessionAttached = sessionAttached
        self.windowIndex = windowIndex
        self.windowName = windowName
        self.title = title
        self.command = command
        self.state = state
        self.activity = activity
        self.width = width
        self.height = height
    }

    /// The title without the plan's numbers and bar, which a row draws itself.
    public var displayTitle: String {
        let parts = PlanStep.split(title).map { [$0.rest, $0.step.name].filter { !$0.isEmpty }.joined(separator: ": ") }
        for candidate in [parts ?? title, windowName, sessionName] {
            let text = candidate.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { return text }
        }
        return id
    }

    public var planStep: PlanStep? { PlanStep.parse(title) }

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
