import Foundation

/// Whose agent runs in a pane, as far as the program's name says it for sure. A
/// logo on the wrong session would be worse than none.
public enum AgentBrand: String, Hashable, Sendable, CaseIterable {
    case claude
    /// Codex and ChatGPT, which share OpenAI's symbol.
    case openAI

    public init?(command: String) {
        let name = command.lowercased()
        switch name {
        case "claude": self = .claude
        case "codex", "chatgpt": self = .openAI
        default:
            // Claude Code can name its process after its version, "2.1.14", and
            // the npm Codex runs a file named after the machine.
            if name.hasPrefix("codex-") {
                self = .openAI
            } else if Self.isVersion(name) {
                self = .claude
            } else {
                return nil
            }
        }
    }

    /// The title without the star or the turning dots an agent begins it with.
    /// Only with a space after them, so that no word loses its first character.
    static func withoutMark(_ title: String) -> String {
        let scalars = title.unicodeScalars
        guard let first = scalars.first,
            "\u{2722}\u{2733}\u{2736}\u{273B}\u{273D}".unicodeScalars.contains(first) || ("\u{2800}"..."\u{28FF}").contains(first)
        else { return title }
        // A star can be followed by the sign that asks for an emoji, or for none.
        let rest = scalars.dropFirst().drop { $0 == "\u{FE0E}" || $0 == "\u{FE0F}" }
        guard rest.isEmpty || rest.first == " " else { return title }
        return String(String.UnicodeScalarView(rest)).trimmingCharacters(in: .whitespaces)
    }

    private static func isVersion(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }
    }
}

extension RemotePane {
    public var brand: AgentBrand? { AgentBrand(command: command) }
}
