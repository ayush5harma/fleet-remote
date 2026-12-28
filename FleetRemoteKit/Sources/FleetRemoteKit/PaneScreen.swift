import Foundation

/// The screen of a pane that waits, as the app last read it: the question to
/// show, and the whole of it to compare with before a key is sent. Any program
/// can print here, so nothing of it is kept beyond memory or written to a log.
public struct PaneScreen: Hashable, Sendable {
    public struct Line: Hashable, Sendable {
        /// Safe to draw: what would hide or reorder other characters is named.
        public let text: String
        public let isQuestion: Bool
    }

    /// Exactly as the host printed it, to be compared there byte for byte.
    public let raw: [UInt8]
    public let lines: [Line]
    /// Whether the question is all there. Without that no answer is offered: a
    /// yes to the end of something is not a yes to it.
    public let isWhole: Bool

    static let mostLines = 14
    static let longestLine = 240

    public init(raw: [UInt8]) {
        self.raw = raw
        var rows = String(decoding: raw, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            .map { Self.plain($0) }
        Self.dropFooter(&rows)

        // A dialog begins under a rule across the screen. Without one, the
        // question is the paragraphs from the bottom up to the one that asks.
        var start: Int
        var hasTop = true
        if let rule = rows.lastIndex(where: Self.isRule) {
            start = rule + 1
        } else {
            start = rows.count
            var asks = false
            while !asks, start > 0 {
                var top = start
                while top > 0, rows[top - 1].isEmpty { top -= 1 }
                while top > 0, !rows[top - 1].isEmpty { top -= 1 }
                asks = rows[top..<start].contains(where: Self.asks)
                start = top
                if rows.count - start > Self.mostLines * 2 { break }
            }
            // One that begins on the screen's first line may have begun above
            // it, and so may a menu with a cursor, which comes under a rule.
            hasTop = asks && start > 0 && !rows[start...].contains { Self.hasCursor($0) }
        }
        let block = rows[start...].filter { !$0.isEmpty }
        let shown = block.suffix(Self.mostLines)
        isWhole = hasTop && !shown.isEmpty && shown.count == block.count && shown.allSatisfy { $0.count <= Self.longestLine }
        lines = shown.map { row in
            let cut = row.count > Self.longestLine ? String(row.prefix(Self.longestLine)) + "…" : row
            return Line(text: VisibleText(cut, marking: .never).flat, isQuestion: Self.asks(row))
        }
    }

    /// Without a box's sides and the blanks at the end. A tab and a space that
    /// does not break are spaces to the eye.
    private static func plain(_ row: Substring) -> String {
        var text = String(row).replacingOccurrences(of: "\t", with: "    ").replacingOccurrences(of: "\u{A0}", with: " ")
        let sides: Set<Character> = ["│", "┃", "║"]
        while let last = text.last, last == " " || last == "\r" || sides.contains(last) { text.removeLast() }
        if let first = text.firstIndex(where: { $0 != " " }), sides.contains(text[first]) {
            text.removeSubrange(...first)
        }
        return text
    }

    private static func isRule(_ row: String) -> Bool {
        let drawn = row.filter { $0 != " " }
        return drawn.count >= 8 && drawn.allSatisfy { "─━╭╮╰╯┌┐└┘".contains($0) }
    }

    /// What stands under a question and is no part of it: blanks, an empty
    /// prompt, a box's bottom, and an agent's input box with what it says below.
    private static func dropFooter(_ rows: inout [String]) {
        func isPrompt(_ row: String) -> Bool { ["$", "%", "#", ">", "❯", "›"].contains(row.trimmingCharacters(in: .whitespaces)) }
        func trim() { while let last = rows.last, last.isEmpty || isPrompt(last) || isRule(last) { rows.removeLast() } }
        trim()
        // The input box: a rule, the line being written, a rule, and hints.
        guard let bottom = rows.lastIndex(where: isRule), rows.count - bottom <= 4,
            let top = rows[..<bottom].lastIndex(where: isRule), bottom - top <= 4,
            rows[(top + 1)..<bottom].first.map({ ["❯", ">"].contains($0.trimmingCharacters(in: .whitespaces).prefix(1)) }) == true
        else { return }
        rows.removeSubrange(top...)
        trim()
    }

    private static func asks(_ row: String) -> Bool {
        row.contains("?") || row.lowercased().contains("(y/n)") || row.lowercased().contains("[y/n]")
    }

    private static func hasCursor(_ row: String) -> Bool {
        row.trimmingCharacters(in: .whitespaces).hasPrefix("❯")
    }
}
