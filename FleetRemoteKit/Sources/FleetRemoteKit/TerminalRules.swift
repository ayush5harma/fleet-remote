import Foundation

/// Text that would run by itself when pasted: it has a line break. Terminals
/// usually ask only while the program has bracketed paste off, but tmux turns
/// it on towards the terminal whatever the program in the pane does, and hands
/// the lines over one by one (measured on tmux 3.8). So every break counts.
public struct LinesToPaste: Hashable, Sendable {
    public let count: Int
    /// The first line that is not empty, for the question to the user.
    public let first: String

    init(count: Int, first: String) {
        self.count = count
        self.first = first
    }

    /// `nil` for text without a line break.
    public init?(_ text: String) {
        guard text.utf8.contains(where: { $0 == 0x0A || $0 == 0x0D }) else { return nil }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
            omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" })
        if lines.last?.isEmpty == true { lines.removeLast() }
        let shown = lines.lazy.map(Self.visible).first { !$0.isEmpty } ?? ""
        self.init(count: lines.count, first: shown)
    }

    private static func visible(_ line: Substring) -> String {
        let kept = line.unicodeScalars.lazy.filter {
            $0.properties.generalCategory != .control && $0.properties.generalCategory != .format
        }.prefix(121)
        let text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return text.unicodeScalars.count > 120 ? String(text.unicodeScalars.prefix(120)) + "…" : text
    }
}

/// A link in the terminal that may be opened, and the place it really leads to:
/// a program can show one address and link to another.
public struct OutsideLink: Hashable, Sendable {
    public let url: URL
    public let host: String

    public init?(_ text: String) {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()),
            // The form that is dialled, so that a letter from another alphabet
            // cannot pass for a Latin one.
            let host = URLComponents(string: url.absoluteString)?.encodedHost, !host.isEmpty
        else { return nil }
        self.url = url
        self.host = host
    }
}

/// What to do when a program on the host puts text on this device's clipboard
/// (OSC 52). What is there gets pasted elsewhere without another look.
public enum HostCopy: Hashable, Sendable {
    case copy(String)
    case notAllowed
    case tooLarge
    case notText

    static let mostBytes = 100_000

    public static func decide(_ content: Data, allowed: Bool) -> HostCopy {
        guard allowed else { return .notAllowed }
        guard content.count <= mostBytes else { return .tooLarge }
        guard !content.isEmpty, let text = String(data: content, encoding: .utf8) else { return .notText }
        return .copy(text)
    }
}
