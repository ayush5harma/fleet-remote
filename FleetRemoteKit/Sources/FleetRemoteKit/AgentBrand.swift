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

    private static func isVersion(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }
    }
}

extension RemotePane {
    public var brand: AgentBrand? { AgentBrand(command: command) }
}
