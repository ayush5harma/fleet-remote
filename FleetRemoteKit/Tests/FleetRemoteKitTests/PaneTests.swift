import Foundation
import Testing

@testable import FleetRemoteKit

struct PaneControlTests {
    /// The part of the command after the fixed PATH.
    private func sent(_ control: PaneControl, socket: String? = nil) -> String {
        script(HostContract.control(control, pane: "%7", socket: socket))
    }
    private func script(_ command: String) -> String {
        let command = command.replacingOccurrences(of: "'\\''", with: "'")
        return String(command.split(separator: "export PATH; ", maxSplits: 1)[1].dropLast())
    }
    private let look =
        "'list-panes' '-s' '-t' '%7' '-F' '#{window_active} #{pane_id} #{pane_active} #{window_zoomed_flag}'"
    private let leaveScrollback = "'if-shell' '-F' '-t' '%7' '#{pane_in_mode}' 'send-keys -X -t %7 cancel'"

    @Test func eachControlSendsItsCommand() {
        #expect(
            sent(.look)
                == "exec tmux -u 'if-shell' '-F' '-t' '%7' '#{==:#{window_zoomed_flag},0}' 'set-option -wu -t %7 @fleet_remote_zoomed' ';' \(look)")
        #expect(
            sent(.showOnly)
                == "exec tmux -u 'select-pane' '-Z' '-t' '%7' ';' 'if-shell' '-F' '-t' '%7' '#{&&:#{!=:#{window_panes},1},#{==:#{window_zoomed_flag},0}}' 'resize-pane -Z -t %7 ; set-option -w -t %7 @fleet_remote_zoomed 1' ';' \(look)")
        #expect(
            sent(.showAll)
                == "exec tmux -u 'if-shell' '-F' '-t' '%7' '#{window_zoomed_flag}' 'resize-pane -Z -t %7' ';' 'set-option' '-wu' '-t' '%7' '@fleet_remote_zoomed' ';' \(look)")
        #expect(sent(.select) == "exec tmux -u 'select-pane' '-Z' '-t' '%7' ';' \(look)")
    }

    @Test(arguments: QuickReply.allCases) func anAnswerIsOneKeyWithoutReturn(reply: QuickReply) {
        #expect(
            script(HostContract.press(reply, pane: "%7", socket: nil))
                == "exec tmux -u \(leaveScrollback) ';' 'send-keys' '-t' '%7' '\(reply.rawValue)'")
    }

    @Test(arguments: [false, true]) func aMessageIsReadAndNeverPartOfTheCommand(paste: Bool) async throws {
        let connection = FakeConnection { _ in CommandResult(status: 0, output: Data("1 %7 1 0\n".utf8)) }
        let client = HostClient(host: .example, connector: FakeConnector(connection))
        _ = try await client.control(.look, pane: "%7")
        let text = paste ? "$(id)\n'; id" : "'; id #"
        try await client.type(#require(ComposedMessage(text)), into: "%7")
        let command = try #require(connection.commands.last)
        #expect(!command.contains("id #") && !command.contains("$(id)"))
        #expect(connection.inputs.last == Array(text.utf8))
        #expect(
            script(command)
                == """
                tmux -u \(leaveScrollback) ';' 'load-buffer' '-b' 'fleet-remote-'"$$"'' '-' ';' 'paste-buffer' '-d' \(paste ? "'-p' " : "")'-b' 'fleet-remote-'"$$"'' '-t' '%7' || { tmux -u 'delete-buffer' '-b' 'fleet-remote-'"$$"'' 2>/dev/null; exit 1; }
                sleep 0.15 || sleep 1
                exec tmux -u 'send-keys' '-t' '%7' 'Enter'
                """)
    }

    /// The host may have acted on it, and an agent must not be told twice.
    @Test func aMessageIsNeverSentTwice() async throws {
        let connection = FakeConnection { _ in CommandResult(status: 0, output: Data()) }
        let client = HostClient(host: .example, connector: FakeConnector(connection, connection))
        let message = try #require(ComposedMessage("yes"))
        await #expect(throws: SSHFailure.closed, "nothing is open yet") { try await client.type(message, into: "%7") }
        _ = await #expect(throws: (any Error).self) { try await client.control(.look, pane: "%7") }

        let before = connection.commands.count
        connection.replace(with: FakeConnection { _ in throw SSHFailure.closed })
        await #expect(throws: HostClient.Failure.mayHaveArrived) { try await client.type(message, into: "%7") }
        await #expect(throws: HostClient.Failure.mayHaveArrived) { try await client.press(.yes, in: "%7") }
        #expect(connection.commands.count == before + 2)

        connection.replace(with: FakeConnection { _ in CommandResult(status: 1, output: Data()) })
        await #expect(throws: HostClient.Failure.paneNotFound) { try await client.type(message, into: "%7") }
    }

    @Test(arguments: PaneControl.allCases) func namesTheSocketOfAHostThatHasOne(control: PaneControl) {
        #expect(sent(control, socket: "work").hasPrefix("exec tmux -u -L 'work' "))
    }

    @Test(arguments: [false, true]) func attachingZoomsOnlyWhenAsked(fullScreen: Bool) {
        for command in [
            HostContract.attachWithPhoneAccess("%7", fullScreen: fullScreen),
            HostContract.attachWithTmux("%7", fullScreen: fullScreen, socket: nil),
        ] {
            let parts = command.components(separatedBy: "trap : HUP TERM")
            // Set before anything is changed: a hang-up right after opening
            // must still put the window back.
            #expect(parts.count == 2 && !parts[0].contains("tmux"))
            #expect(parts[1].contains("resize-pane -Z -t %7") == fullScreen)
            // The words the shell fills in. Without the double quotes, sh on
            // macOS makes nothing of $$ inside $(...), and the mark stays empty.
            #expect(!command.contains("<pid>") && !command.contains("<window>"))
            #expect(command.components(separatedBy: "$$").count == command.components(separatedBy: "\"$$\"").count)
        }
    }

    @Test(arguments: ["%1'; id; '", "$0", "main", "%", "%1 ; kill-server", "%1\n", "", "%٣", "%1234567890123"])
    func refusesAnythingThatIsNotAPaneID(id: String) async throws {
        let connection = FakeConnection { _ in CommandResult(status: 0, output: Data("1 %1 1 0\n".utf8)) }
        let client = HostClient(host: .example, connector: FakeConnector(connection))
        for control in PaneControl.allCases {
            await #expect(throws: SSHFailure.requestRefused) { try await client.control(control, pane: id) }
        }
        let message = try #require(ComposedMessage("yes"))
        await #expect(throws: SSHFailure.requestRefused) { try await client.type(message, into: id) }
        await #expect(throws: SSHFailure.requestRefused) { try await client.press(.yes, in: id) }
        #expect(connection.commands.isEmpty)
    }

    @Test func readsTheWindowBack() async throws {
        let connection = FakeConnection { _ in CommandResult(status: 0, output: Data("0 %7 1 0\n1 %0 0 1\n1 %4 1 1\n1 %2 0 1\n".utf8)) }
        let client = HostClient(host: .example, connector: FakeConnector(connection))
        let window = try await client.control(.look, pane: "%4")
        #expect(window == WindowPanes(panes: ["%0", "%4", "%2"], active: "%4", isZoomed: true))
        #expect(window.position == 2)
    }

    @Test(arguments: ["", "1 %1 1", "1 %1 0 0\n", "0 %1 1 0\n", "1 x 1 0", "1 %1 1 0\n1 id 0 0"]) func doesNotGuessAtAnUnreadableAnswer(text: String) async {
        let connection = FakeConnection { _ in CommandResult(status: 0, output: Data(text.utf8)) }
        let client = HostClient(host: .example, connector: FakeConnector(connection))
        await #expect(throws: HostClient.Failure.paneNotFound) { try await client.control(.look, pane: "%1") }
    }

    @Test func goesRoundTheWindow() {
        let window = WindowPanes(panes: ["%0", "%4", "%2"], active: "%2", isZoomed: true)
        #expect(window.neighbour(1) == "%0")
        #expect(window.neighbour(-1) == "%4")
        #expect(WindowPanes(panes: ["%0", "%4"], active: "%0", isZoomed: false).neighbour(-1) == "%4")
        #expect(WindowPanes(panes: ["%0"], active: "%0", isZoomed: false).neighbour(1) == nil)
    }

    @Test func guessesTheWindowFromTheListBeforeAskingTheHost() {
        func pane(_ id: String, _ session: String, _ window: Int) -> RemotePane {
            RemotePane(id: id, sessionName: session, windowIndex: window)
        }
        let listing = SessionListing(
            source: .tmux, panes: [pane("%10", "a", 1), pane("%9", "a", 1), pane("%2", "a", 0), pane("%3", "b", 1)])
        #expect(
            listing.window(around: "%10", zoomed: true)
                == WindowPanes(panes: ["%9", "%10"], active: "%10", isZoomed: true))
        #expect(listing.window(around: "%2", zoomed: true) == WindowPanes(panes: ["%2"], active: "%2", isZoomed: false))
        #expect(listing.window(around: "%77", zoomed: true) == nil)
    }

    @Test func listsThePanesOfTheWindowWaitingOnesFirst() {
        let listing = SessionListing(
            source: .phoneAccess,
            panes: [
                RemotePane(id: "%0", sessionName: "a", title: "Docs", state: .done),
                RemotePane(id: "%1", sessionName: "a", title: "Build", state: .working),
                RemotePane(id: "%2", sessionName: "a", title: "Release", state: .needsYou),
                RemotePane(id: "%9", sessionName: "b", title: "Elsewhere", state: .needsYou),
            ])
        let window = WindowPanes(panes: ["%0", "%1", "%2", "%3"], active: "%0", isZoomed: true)
        #expect(listing.panes(of: window).map(\.id) == ["%2", "%1", "%0", "%3"])
    }
}

struct TerminalInputTests {
    @Test func keysSendWhatATerminalSends() {
        #expect(TerminalKey.escape.bytes == [0x1B])
        #expect(TerminalKey.tab.bytes == [0x09])
        #expect(TerminalKey.shiftTab.bytes == Array("\u{1B}[Z".utf8))
        #expect(TerminalKey.return.bytes == [0x0D])
        #expect(TerminalKey.interrupt.bytes == [0x03])
    }

    @Test(arguments: [("c", [0x03]), ("C", [0x03]), ("[", [0x1B]), (" ", [0x00]), ("?", [0x7F]), ("1", nil), ("é", nil)] as [(Character, [UInt8]?)])
    func controlMakesAControlCharacter(character: Character, bytes: [UInt8]?) {
        #expect(TerminalKey.control(character) == bytes)
    }

    @Test(arguments: [
        ("ls -la", "ls -la"), ("  hello \n", "hello"), ("naïve 🚀", "naïve 🚀"),
        ("one\ntwo", "one\ntwo"), ("one\r\ntwo\rthree", "one\ntwo\nthree"), ("a\tb", "a\tb"),
        // Nothing in the text may end the paste or press a key.
        ("a\u{1B}[201~\nrm", "a[201~\nrm"), ("x\u{03}\u{9B}y\u{7F}", "xy"),
        ("", nil), (" \n\t ", nil), ("\u{1B}", nil),
    ])
    func aMessageBecomesTextAndNothingElse(message: String, text: String?) {
        #expect(ComposedMessage(message)?.text == text)
    }

    /// Or the first line break would submit the message.
    @Test func severalLinesAreOnePaste() {
        #expect(ComposedMessage("one\ntwo")?.isPaste == true)
        #expect(ComposedMessage("a\tb")?.isPaste == true)
        #expect(ComposedMessage("one line\n")?.isPaste == false)
    }

    @Test func agentsGetMessagesUnlessTheUserChose() {
        func pane(_ state: PaneState, _ command: String) -> RemotePane {
            RemotePane(id: "%1", sessionName: "a", command: command, state: state)
        }
        #expect(InputMode.initial(for: pane(.working, "node")) { _ in nil } == .composer)
        #expect(InputMode.initial(for: pane(.unknown, "claude")) { _ in nil } == .composer)
        #expect(InputMode.initial(for: pane(.unknown, "zsh")) { _ in nil } == .keys)
        #expect(InputMode.initial(for: nil) { _ in nil } == .keys)
        // Keys chosen for an agent, and nothing chosen for the rest.
        let chosen: (Bool) -> InputMode? = { agent in agent ? .keys : nil }
        #expect(InputMode.initial(for: pane(.needsYou, "claude"), remembered: chosen) == .keys)
        #expect(InputMode.initial(for: pane(.unknown, "zsh"), remembered: chosen) == .keys)
        // Messages chosen for a shell do not change what agents get.
        #expect(InputMode.initial(for: pane(.unknown, "zsh")) { $0 ? nil : .composer } == .composer)
        #expect(InputMode.initial(for: pane(.done, "claude")) { $0 ? nil : .keys } == .composer)
    }
}
