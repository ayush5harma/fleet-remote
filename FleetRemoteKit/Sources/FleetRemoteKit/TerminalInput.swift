import Foundation

/// The keys a phone keyboard lacks, as a terminal sends them. The arrows are not
/// here: what they send depends on a mode the terminal view keeps track of.
public enum TerminalKey: Hashable, Sendable {
    case escape, tab, shiftTab, `return`, interrupt

    public var bytes: [UInt8] {
        switch self {
        case .escape: [0x1B]
        case .tab: [0x09]
        case .shiftTab: [0x1B, 0x5B, 0x5A]
        case .return: [0x0D]
        case .interrupt: [0x03]
        }
    }

    /// What Control and `character` send together, for the characters it is
    /// defined for.
    public static func control(_ character: Character) -> [UInt8]? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "@")...UInt8(ascii: "_"): return [ascii & 0x1F]
        case UInt8(ascii: " "): return [0]
        case UInt8(ascii: "?"): return [0x7F]
        default: return nil
        }
    }
}

/// A message written in the text field, on its way into a pane.
public struct ComposedMessage: Hashable, Sendable {
    public let text: String
    /// Marked as one paste if the program asked for that, or the first line
    /// break would submit the message and a tab would complete a word. One plain
    /// line is typed, so that programs see what they see from a keyboard.
    public var isPaste: Bool { text.contains { $0 == "\n" || $0 == "\t" } }

    /// `nil` when there is nothing to send.
    public init?(_ message: String) {
        let lines = message.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Control characters could end the paste early or press keys that
        // nobody saw. Text pasted into the field can hold them.
        let kept = String(
            String.UnicodeScalarView(
                lines.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control }))
        // Return follows anyway, and dictation likes to end with a space.
        text = kept.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
    }
}

/// An answer to a program that waits for one. Return does not follow: a menu
/// acts on the key itself. The raw value is tmux's name for the key.
public enum QuickReply: String, Hashable, Sendable, CaseIterable {
    case one = "1", two = "2", three = "3", yes = "y", no = "n", escape = "Escape"
}

/// How the user writes into a pane.
public enum InputMode: String, Hashable, Sendable {
    /// A text field with autocorrection and dictation; sending adds Return.
    case composer
    /// Every key goes to the pane as it is pressed.
    case keys

    /// Agents get messages and everything else gets keys, until the user chose
    /// otherwise. The choice counts for its kind of pane only: keys in a shell
    /// say nothing about how to talk to an agent.
    /// - Parameter remembered: the last choice for agents, or for the others.
    public static func initial(for pane: RemotePane?, remembered: (_ agent: Bool) -> InputMode?) -> InputMode {
        let agent = pane?.runsAgent == true
        return remembered(agent) ?? (agent ? .composer : .keys)
    }
}

extension RemotePane {
    /// Only agents report a state. A host without `phone-access` reports none,
    /// but names the program.
    public var runsAgent: Bool { state != .unknown || command == "claude" }
}

/// What the terminal view answers by itself when the program asks.
public enum TerminalReport {
    /// The view's size in characters, which must not reach the Mac. tmux has
    /// the size from the SSH channel, and takes this answer over it. A phone
    /// with large text and the keyboard up answers one row, and tmux 3.8 then
    /// exits with "xcalloc: zero size", ending every session on the Mac.
    public static func isSize(_ bytes: ArraySlice<UInt8>) -> Bool {
        bytes.starts(with: Array("\u{1b}[8;".utf8)) && bytes.last == UInt8(ascii: "t")
    }
}
