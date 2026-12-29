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
}
