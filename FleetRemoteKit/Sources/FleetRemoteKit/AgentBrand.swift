import Foundation

/// Whose agent runs in a pane, as far as the program's name says it for sure. A
/// logo on the wrong session would be worse than none.
public enum AgentBrand: String, Hashable, Sendable, CaseIterable {
    case claude
    /// Codex and ChatGPT, which share OpenAI's symbol.
    case openAI
    case antigravity, gemini, copilot, cursor, openCode, amp, droid, goose, kiro, mistral, qwen, cline, crush, aider
    // No logo of their own here: their makers offer no file that the app could
    // use as it is, so they get a badge with letters.
    case grok, kimi, auggie, junie, openHands

    private static let commands: [String: AgentBrand] = [
        "claude": .claude, "codex": .openAI, "chatgpt": .openAI, "agy": .antigravity, "antigravity": .antigravity,
        "gemini": .gemini, "copilot": .copilot, "cursor-agent": .cursor, "opencode": .openCode, "amp": .amp,
        "droid": .droid, "goose": .goose, "kiro-cli": .kiro, "kiro-cli-chat": .kiro, "vibe": .mistral, "qwen": .qwen,
        "cline": .cline, "crush": .crush, "aider": .aider, "grok": .grok, "kimi": .kimi, "auggie": .auggie,
        "junie": .junie, "openhands": .openHands,
    ]

    public init?(command: String) {
        let name = command.lowercased()
        if let brand = Self.commands[name] {
            self = brand
        } else if name.hasPrefix("codex-") {
            // The npm Codex runs a file named after the machine.
            self = .openAI
        } else if Self.isVersion(name) {
            // Claude Code can name its process after its version, "2.1.14".
            self = .claude
        } else {
            return nil
        }
    }

    public var name: String {
        switch self {
        case .claude: "Claude"
        case .openAI: "OpenAI"
        case .antigravity: "Antigravity"
        case .gemini: "Gemini"
        case .copilot: "GitHub Copilot"
        case .cursor: "Cursor"
        case .openCode: "OpenCode"
        case .amp: "Amp"
        case .droid: "Droid"
        case .goose: "Goose"
        case .kiro: "Kiro"
        case .mistral: "Mistral Vibe"
        case .qwen: "Qwen Code"
        case .cline: "Cline"
        case .crush: "Crush"
        case .aider: "Aider"
        case .grok: "Grok"
        case .kimi: "Kimi"
        case .auggie: "Auggie"
        case .junie: "Junie"
        case .openHands: "OpenHands"
        }
    }

    /// What stands on the badge of an agent without a logo here.
    public var letters: String? {
        switch self {
        case .grok: "Gr"
        case .kimi: "Ki"
        case .auggie: "Au"
        case .junie: "Ju"
        case .openHands: "OH"
        default: nil
        }
    }

    // MARK: Agents that run inside another program

    /// Some agents are scripts, and tmux then names the program that runs them.
    static func isInterpreter(_ command: String) -> Bool {
        let name = command.lowercased()
        return name == "node" || name == "bun" || name == "deno" || name.hasPrefix("python")
    }

    /// Reads tmux's panes, as "P tty id", and `ps`, and prints a pane's id and
    /// its agent. Only these leave the host: a command line can hold a password.
    /// It looks at the program and at the first word after its options, which is
    /// the script, and never at what the script was given.
    static let finder: String = {
        let names = commands.keys.sorted().joined(separator: "|")
        return #"""
            function agent(path, base) {
              if (path ~ /\/cursor-agent\/versions\//) return "cursor-agent"
              if (path ~ /\/@google\/gemini-cli\//) return "gemini"
              if (path ~ /\/@qwen-code\/qwen-code\//) return "qwen"
              base = path; sub(/.*\//, "", base)
              return base ~ /^(NAMES)$/ ? base : ""
            }
            $1 == "P" { pane[substr($2, 6)] = $3; next }
            !($1 in pane) || !index($2, "+") { next }
            {
              i = 4; while (i < NF && $i ~ /^-/) i++
              found = agent($3); if (found == "") found = agent($i)
              if (found != "") { print pane[$1], found; delete pane[$1] }
            }
            """#.replacingOccurrences(of: "NAMES", with: names)
    }()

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
