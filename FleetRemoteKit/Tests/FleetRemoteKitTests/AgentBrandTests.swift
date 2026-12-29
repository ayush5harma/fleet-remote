import FleetRemoteKit
import Testing

struct AgentBrandTests {
    @Test(arguments: ["claude", "Claude", "2.1.14", "10.0.203"])
    func claude(_ command: String) { #expect(AgentBrand(command: command) == .claude) }

    @Test(arguments: ["codex", "Codex", "chatgpt", "ChatGPT", "codex-aarch64-apple-darwin"])
    func openAI(_ command: String) { #expect(AgentBrand(command: command) == .openAI) }

    @Test(arguments: [
        "", "zsh", "node", "agy", "gemini", "python3.15", "2.1", "2.1.", "1.2.3.4", "2.1.x", "v2.1.14", "٢.١.٤", "claude-launch", "mycodex",
    ])
    func neither(_ command: String) { #expect(AgentBrand(command: command) == nil) }

    @Test func aStateAloneNamesNobody() {
        #expect(RemotePane(id: "%1", sessionName: "s", command: "node", state: .working).brand == nil)
        #expect(RemotePane(id: "%1", sessionName: "s", command: "codex", state: .needsYou).brand == .openAI)
    }

    private func shown(_ title: String, _ command: String = "claude") -> String {
        RemotePane(id: "%1", sessionName: "s", windowName: "w", title: title, command: command).rowTitle
    }

    @Test(arguments: ["\u{2733} hub", "\u{2733}\u{FE0F} hub", "\u{2733}\u{FE0E} hub", "\u{2802} hub", "\u{2810} hub", "\u{273B}  hub"])
    func theTitlesOwnMarkIsGone(_ title: String) {
        #expect(shown(title) == "hub")
        #expect(shown(title, "codex") == "hub")
        #expect(shown(title, "zsh") == title)
    }

    @Test func nothingElseOfATitleIsLost() {
        #expect(shown("\u{2733}hub") == "\u{2733}hub")
        #expect(shown("hub \u{2733} two") == "hub \u{2733} two")
        #expect(shown("\u{2733}") == "w")
        #expect(shown("\u{2733} ") == "w")
        #expect(shown("\u{1F680} launch") == "\u{1F680} launch")
        #expect(shown("\u{2733} ▓▓▓▓░░ 4/6 Run the checks") == shown("▓▓▓▓░░ 4/6 Run the checks"))
    }
}
