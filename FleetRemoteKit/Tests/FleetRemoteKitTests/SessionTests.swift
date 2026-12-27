import Foundation
import Testing

@testable import FleetRemoteKit

struct SessionTests {
    static let contract = #"""
        {"version":1,"host":"example-mac","future":[1,2],
         "networks":[{"name":"tailscale","state":"up","address":"192.0.2.10","dnsName":"example-mac.example"}],
         "sessions":[
          {"id":"$0","name":"main","attached":true,"windows":[
            {"index":1,"name":"claude","panes":[
              {"id":"%1","title":"say \"hi\" C:\\temp","command":"claude","state":"done","activity":1766860000,"width":156,"height":36},
              {"id":"%2","title":"▓▓▓░░░ 4/6 Tests ausführen 🚀","command":"claude","state":"working","activity":1766860001},
              {"id":"%3","title":"日本語","command":"codex","state":"needs-you","activity":1766850000}]},
            {"index":2,"name":"shell","panes":[
              {"id":"%4","title":"Example-Mac.local","command":"zsh","state":null,"activity":1766860009},
              {"id":"%5; rm -rf ~","title":"hostile id"},
              {"id":"%6","state":"a-word-from-the-future"}]}]},
          {"id":"$1","name":"empty"}]}
        """#

    @Test func decodesTheContract() throws {
        let listing = try HostContract.decodeSessions(Data(Self.contract.utf8))
        #expect(listing.source == .phoneAccess)
        #expect(listing.hostName == "example-mac")
        #expect(listing.panes.map(\.id) == ["%3", "%2", "%1", "%4", "%6"])
        #expect(listing.panes.map(\.state) == [.needsYou, .working, .done, .unknown, .unknown])
        #expect(listing.panes[0].title == "日本語")
        #expect(listing.panes[1].planStep == PlanStep(done: 4, total: 6, name: "Tests ausführen 🚀"))
        #expect(listing.panes[2].title == #"say "hi" C:\temp"#)
        #expect(listing.panes[2].width == 156)
        #expect(listing.panes[2].sessionAttached)
        #expect(listing.panes[3].displayTitle == "shell", "a pane titled after the machine has no title of its own")
    }

    @Test(arguments: ["", "[]", "{}", "phone-access: not running", #"{"version":1,"sessions":"#])
    func refusesWhatIsNotTheContract(text: String) {
        #expect(throws: HostContract.UnreadableListing()) { try HostContract.decodeSessions(Data(text.utf8)) }
    }

    @Test func parsesTmux() {
        func line(_ fields: String...) -> String { fields.joined(separator: HostContract.TmuxFormat.separator) }
        let text = [
            line("%0", "1", "0", "1766860000", "80", "24", "example-mac.local", "example-mac", "zsh", "main", "win", "example-mac"),
            line("%12", "0", "3", "1766860500", "156", "36", "h", "h", "claude", "it's", "w", #"é "q" \\ 🚀 <|fr|> tail"#),
            line("%13", "0"), "tmux: a warning", "",
        ].joined(separator: "\n")
        let listing = HostContract.parseTmuxPanes(text)
        #expect(listing.source == .tmux)
        #expect(listing.panes.map(\.id) == ["%12", "%0"])
        #expect(listing.panes[0].title == #"é "q" \ 🚀 <|fr|> tail"#)
        #expect(listing.panes[0].sessionName == "it's")
        #expect(listing.panes[0].windowIndex == 3)
        #expect(listing.panes[0].state == .unknown)
        #expect(listing.panes[1].displayTitle == "win", "a pane titled after the machine has no title of its own")
        #expect(listing.panes[1].sessionAttached)
    }

    @Test func sortsByStateThenActivity() {
        func pane(_ id: String, _ state: PaneState, _ seconds: Double?) -> RemotePane {
            RemotePane(id: id, sessionName: "s", state: state, activity: seconds.map(Date.init(timeIntervalSince1970:)))
        }
        let sorted = SessionListing(
            source: .phoneAccess,
            panes: [
                pane("%10", .unknown, nil), pane("%9", .unknown, nil), pane("%1", .unknown, 9), pane("%2", .done, 8),
                pane("%3", .working, 1), pane("%4", .working, 7), pane("%5", .needsYou, 0),
            ])
        #expect(sorted.panes.map(\.id) == ["%5", "%4", "%3", "%2", "%1", "%9", "%10"])
    }

    @Test(arguments: [
        ("4/6 Run the checks", PlanStep(done: 4, total: 6, name: "Run the checks")),
        ("device-fleet · 1/3", PlanStep(done: 1, total: 3, name: "")),
        ("▓▓▓▓░░ 4/6 Build", PlanStep(done: 4, total: 6, name: "Build")),
        ("a - b · 2/3 Test it - now", PlanStep(done: 2, total: 3, name: "Test it - now")), ("x -- 1/2", PlanStep(done: 1, total: 2, name: "")),
        ("1/2x - 2/3 Go", PlanStep(done: 2, total: 3, name: "Go")), ("1000/2000", nil), ("1/ 2", nil), ("-1/2", PlanStep(done: 1, total: 2, name: "")),
        ("fix the 3/4 inch bug", nil), ("7/6 odd", nil), ("0/0", nil), ("src/app/2/3x", nil), ("", nil),
    ])
    func findsPlanSteps(title: String, step: PlanStep?) {
        #expect(PlanStep.parse(title) == step)
    }

    @Test(arguments: [
        ("▓▓▓▓░░ 4/6 Build", "Build"), ("device-fleet · 1/3", "device-fleet"), ("release: 2/5 Tag it", "release: Tag it"),
        ("4/6", "window"), ("fix the 3/4 inch bug", "fix the 3/4 inch bug"), ("  ", "window"),
    ])
    func showsTitlesWithoutTheBar(title: String, shown: String) {
        #expect(RemotePane(id: "%1", sessionName: "s", windowName: "window", title: title).displayTitle == shown)
    }

    /// Any program can set its pane's title, so a title is hostile input.
    @Test(arguments: ["-", "- ", "1/", "▓", " ", "a-1/2x", "12/34 -"])
    func longTitlesAreReadInNoTime(piece: String) throws {
        let title = String(repeating: piece, count: 100_000 / piece.count)
        let start = ContinuousClock.now
        _ = PlanStep.parse(title)
        let panes = (0..<20).map { ["id": "%\($0)", "title": title, "command": title] }
        let document: [String: Any] = ["sessions": [["name": title, "windows": [["name": title, "panes": panes]]]]]
        let listing = try HostContract.decodeSessions(JSONSerialization.data(withJSONObject: document))
        for pane in listing.panes { _ = (pane.displayTitle, pane.planStep) }
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(listing.panes.count == 20)
        #expect(listing.panes.allSatisfy { $0.title.unicodeScalars.count <= 256 && $0.command.unicodeScalars.count <= 256 })
        #expect(listing.panes.allSatisfy { $0.sessionName.unicodeScalars.count <= 256 && $0.windowName.unicodeScalars.count <= 256 })

        let row = ["%1", "0", "0", "0", "80", "24", "h", "h", "sh", "s", "w", title].joined(separator: HostContract.TmuxFormat.separator)
        #expect(HostContract.parseTmuxPanes(row).panes.first.map { $0.title.unicodeScalars.count <= 256 } == true)
    }

    /// One visible character can carry any number of marks.
    @Test func aTitleIsCutByScalarsNotByCharacters() {
        let title = "a" + String(repeating: "\u{301}", count: 100_000)
        #expect(RemotePane(id: "%1", sessionName: "s", title: title).title.unicodeScalars.count == 256)
    }

    @Test func quotesForTheShell() {
        #expect(HostContract.quote("it's") == #"'it'\''s'"#)
        #expect(HostContract.listWithTmux(socket: "a b").contains("-L"))
    }

    @Test func fallsBackToTmuxAndRemembersIt() async throws {
        let connection = FakeConnection { command in
            command.contains("phone-access")
                ? CommandResult(status: 127, output: Data())
                : CommandResult(status: 1, output: Data(), errorText: "no server running on /tmp/x")
        }
        let client = HostClient(host: .example, connector: FakeConnector(connection))
        for _ in 0..<2 { #expect(try await client.sessions() == SessionListing(source: .tmux, panes: [])) }
        #expect(connection.commands.filter { $0.contains("phone-access") }.count == 1)
        #expect(connection.commands.count == 3)
    }

    @Test func reconnectsOnceWhenAKeptConnectionDied() async throws {
        let dead = FakeConnection { _ in throw SSHFailure.closed }
        let live = FakeConnection { _ in CommandResult(status: 0, output: Data(#"{"sessions":[]}"#.utf8)) }
        let first = FakeConnection { _ in CommandResult(status: 0, output: Data(#"{"sessions":[]}"#.utf8)) }
        let connector = FakeConnector(first, live)
        let client = HostClient(host: .example, connector: connector)
        _ = try await client.sessions()
        first.replace(with: dead)
        _ = try await client.sessions()
        #expect(live.commands.count == 1)
        #expect(first.isClosed)
    }

    @Test func neverRunsAHostileTarget() async throws {
        let connection = FakeConnection { _ in CommandResult(status: 0, output: Data()) }
        let client = HostClient(host: .example, connector: FakeConnector(connection))
        await #expect(throws: SSHFailure.requestRefused) {
            _ = try await client.attach(to: "%1'; id; '", source: .tmux, fullScreen: true, size: TerminalSize(columns: 80, rows: 24))
        }
        #expect(connection.commands.isEmpty)
    }
}
