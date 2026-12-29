import Foundation
import Testing

@testable import FleetRemoteKit

struct AgentBrandTests {
    @Test(arguments: ["claude", "Claude", "2.1.14", "10.0.203"])
    func claude(_ command: String) { #expect(AgentBrand(command: command) == .claude) }

    @Test(arguments: ["codex", "Codex", "chatgpt", "ChatGPT", "codex-aarch64-apple-darwin"])
    func openAI(_ command: String) { #expect(AgentBrand(command: command) == .openAI) }

    @Test(arguments: [
        "", "zsh", "node", "python3.15", "agent", "gemini.js", "2.1", "2.1.", "1.2.3.4", "2.1.x", "v2.1.14", "٢.١.٤", "claude-launch", "mycodex",
    ])
    func neither(_ command: String) { #expect(AgentBrand(command: command) == nil) }

    @Test func aStateAloneNamesNobody() {
        #expect(RemotePane(id: "%1", sessionName: "s", command: "node", state: .working).brand == nil)
        #expect(RemotePane(id: "%1", sessionName: "s", command: "codex", state: .needsYou).brand == .openAI)
    }

    @Test func everyAgentHasANameAndOneOfTheTwoMarks() {
        #expect(AgentBrand(command: "agy") == .antigravity)
        #expect(AgentBrand(command: "opencode") == .openCode)
        #expect(Set(AgentBrand.allCases.map(\.name)).count == AgentBrand.allCases.count)
        #expect(AgentBrand.allCases.filter { $0.letters != nil } == [.grok, .kimi, .auggie, .junie, .openHands])
    }

    /// The real awk, with a list of processes as macOS and Linux print it.
    private func found(_ processes: String...) throws -> [String: String] {
        let awk = Process(), input = Pipe(), output = Pipe()
        awk.executableURL = URL(filePath: "/usr/bin/awk")
        awk.arguments = [AgentBrand.finder]
        (awk.standardInput, awk.standardOutput) = (input, output)
        try awk.run()
        let text = (["P /dev/ttys001 %1", "P /dev/pts/2 %2"] + processes).joined(separator: "\n") + "\n"
        try input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
        try input.fileHandleForWriting.close()
        let answer = try output.fileHandleForReading.readToEnd() ?? Data()
        awk.waitUntilExit()
        #expect(awk.terminationStatus == 0)
        return HostContract.parseAgents(String(decoding: answer, as: UTF8.self))
    }

    @Test func scriptsAreFoundBehindNodeAndPython() throws {
        #expect(try found("ttys001  S+   node /opt/homebrew/bin/gemini", "pts/2 Sl+ python3 /home/dev/.local/bin/aider --model x") == ["%1": "gemini", "%2": "aider"])
        #expect(try found("ttys001 S+ npm exec @google/gemini-cli", "ttys001 S+ node --no-warnings /x/node_modules/@google/gemini-cli/bundle/gemini.js") == ["%1": "gemini"])
        #expect(try found("ttys001 S+ /Users/dev/.local/bin/agent --use-system-ca /Users/dev/.local/share/cursor-agent/versions/1/index.js") == ["%1": "cursor-agent"])
        #expect(try found("pts/2 S+ python -m aider") == ["%2": "aider"])
    }

    @Test func onlyTheProgramAndItsScriptCount() throws {
        // Another terminal, the background, an argument, a script of that name.
        #expect(try found("ttys009 S+ node /opt/homebrew/bin/gemini", "ttys001 S node /opt/homebrew/bin/gemini").isEmpty)
        #expect(try found("ttys001 S+ node server.js gemini", "pts/2 S+ python3 gemini.py --key secret").isEmpty)
        #expect(try found("ttys001 S+ node", "pts/2 S+ python3 -").isEmpty)
    }

    @Test func aListIsAskedAboutOnlyWhenItHasSuchAPane() async throws {
        func client(_ command: String, agents: CommandResult) -> (HostClient, FakeConnection) {
            let connection = FakeConnection { asked in
                if asked.contains("ps -ax") { return agents }
                let pane = #"{"id":"%1","title":"t","command":"\#(command)"}"#
                return CommandResult(status: 0, output: Data(#"{"sessions":[{"name":"s","windows":[{"index":0,"panes":[\#(pane)]}]}]}"#.utf8))
            }
            return (HostClient(host: .example, connector: FakeConnector(connection)), connection)
        }
        let answer = CommandResult(status: 0, output: Data("%1 gemini\n%2 aider\n".utf8))
        let (plain, first) = client("zsh", agents: answer)
        #expect(try await plain.sessions().panes.map(\.command) == ["zsh"])
        #expect(first.commands.count == 1)
        #expect(try await client("node", agents: answer).0.sessions().panes.map(\.brand) == [.gemini])
        #expect(try await client("node", agents: CommandResult(status: 1, output: Data())).0.sessions().panes.map(\.command) == ["node"])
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
