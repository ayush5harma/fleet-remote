#if os(macOS)
    import CryptoKit
    import Foundation
    import Testing

    @testable import FleetRemoteKit

    /// The real thing: an sshd started by scripts/scratch-host.sh as the current
    /// user, with keys and a tmux server that exist only for this test.
    final class ScratchHost {
        let directory: URL
        let key: DeviceKey
        let host: RemoteHost
        private let socket: String

        static let script = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../scripts/scratch-host.sh").standardizedFileURL.path

        /// `nil` when sshd or tmux cannot run here, with the reason printed.
        init?(phoneAccess: Bool, enclaveKey: Bool = false, authorize: Bool = true) throws {
            directory = FileManager.default.temporaryDirectory.appending(path: "fleetremote-\(UUID().uuidString.prefix(8))")
            socket = "fleetremote-test-\(UUID().uuidString.prefix(8))"
            key = try DeviceKey.generate(preferSecureEnclave: enclaveKey)
            let accepted = authorize ? key : try DeviceKey.generate(preferSecureEnclave: false)
            let (status, text) = try Self.run(
                ["start", directory.path, accepted.authorizedKeysLine] + (phoneAccess ? ["--phone-access"] : []), socket)
            guard status == 0 else {
                print("SKIPPED: no scratch host on this machine: \(text)")
                return nil
            }
            var values: [String: String] = [:]
            for line in text.split(separator: "\n") {
                let pair = line.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { values[pair[0]] = pair[1] }
            }
            host = RemoteHost(
                name: "scratch", user: values["user"]!, port: Int(values["port"]!)!,
                // The second address leads nowhere, so every test races.
                addresses: [
                    HostAddress(host: "127.0.0.1", network: .other("loopback")),
                    HostAddress(host: "192.0.2.1", network: .tailscale),
                ],
                pinnedKeys: [HostKeyFingerprint(values["fingerprint"]!)!], tmuxSocket: phoneAccess ? nil : socket)
        }

        deinit {
            _ = try? Self.run(["stop", directory.path], socket)
            try? FileManager.default.removeItem(at: directory)
        }

        func client(pinned: [HostKeyFingerprint]? = nil) -> HostClient {
            var host = host
            if let pinned { host.pinnedKeys = pinned }
            return HostClient(host: host, connector: NIOSSHConnector(key: key))
        }

        @discardableResult
        func tmux(_ arguments: String...) throws -> String {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = ["-u", "TMUX", "tmux", "-u", "-L", socket] + arguments
            return try Self.finish(process).1
        }

        /// Stops or continues every sshd process that serves a connection, which
        /// is what a host looks like when the network to it is gone.
        func signalConnections(_ signal: Int32) throws {
            let server = try String(contentsOf: directory.appending(path: "sshd.pid"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Two levels: a privileged half and the session under it.
            for child in try Self.children(of: server) {
                for session in try Self.children(of: child) { kill(pid_t(session)!, signal) }
                kill(pid_t(child)!, signal)
            }
        }

        private static func children(of process: String) throws -> [String] {
            let pgrep = Process()
            pgrep.executableURL = URL(filePath: "/usr/bin/pgrep")
            pgrep.arguments = ["-P", process]
            return try finish(pgrep).1.split(separator: "\n").map(String.init)
        }

        private static func run(_ arguments: [String], _ socket: String) throws -> (Int32, String) {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/bash")
            process.arguments = [script] + arguments
            process.environment = ProcessInfo.processInfo.environment.merging(["FLEET_REMOTE_TEST_SOCKET": socket]) { $1 }
            return try finish(process)
        }

        private static func finish(_ process: Process) throws -> (Int32, String) {
            // A file, not a pipe: sshd and tmux stay behind holding the other end.
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            defer { try? FileManager.default.removeItem(at: file) }
            process.standardOutput = try FileHandle(forWritingTo: file)
            process.standardError = process.standardOutput
            try process.run()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: try Data(contentsOf: file), as: UTF8.self))
        }
    }

    /// Reads terminal output until `text` shows up.
    func read(_ terminal: any SSHTerminal, until text: String) async throws -> String {
        try await withTimeout(.seconds(10)) {
            var seen = [UInt8]()
            for try await bytes in terminal.output {
                seen += bytes
                if String(decoding: seen, as: UTF8.self).contains(text) { break }
            }
            return String(decoding: seen, as: UTF8.self)
        }
    }

    @Suite(.serialized) struct RealHostTests {
        @Test(arguments: [false, true]) func listsAttachesTypesAndResizes(phoneAccess: Bool) async throws {
            guard let scratch = try ScratchHost(phoneAccess: phoneAccess) else { return }
            let title = #"café "q" \ 🚀 4/6"#
            try scratch.tmux("select-pane", "-t", "scratch", "-T", title)
            try scratch.tmux("set-option", "-p", "-t", "scratch", "@fleet_state", "needs-you")
            try scratch.tmux("new-window", "-t", "scratch", "/bin/sh")

            let client = scratch.client()
            let listing = try await client.sessions()
            #expect(await client.network == .other("loopback"))
            #expect(listing.source == (phoneAccess ? .phoneAccess : .tmux))
            #expect(listing.panes.count == 2)
            let pane = try #require(listing.panes.first { $0.title == title })
            #expect(pane.state == (phoneAccess ? .needsYou : .unknown))
            #expect(pane.sessionName == "scratch")

            let terminal = try await client.attach(
                to: pane.id, source: listing.source, fullScreen: true, size: TerminalSize(columns: 90, rows: 30))
            // The arithmetic is done by the remote shell, so the answer cannot be
            // the echo of what was typed.
            try await terminal.send(Array("echo answer-$((6*7)) é\r".utf8))
            let seen = try await read(terminal, until: "answer-42")
            #expect(seen.contains("é"))
            #expect(try scratch.tmux("display-message", "-p", "-t", pane.id, "#{window_active}") == "1\n")

            #expect(try scratch.tmux("list-clients", "-F", "#{client_width}x#{client_height}") == "90x30\n")
            try await terminal.resize(to: TerminalSize(columns: 61, rows: 17))
            var size = ""
            for _ in 0..<50 where size != "61x17\n" {
                try await Task.sleep(for: .milliseconds(100))
                size = try scratch.tmux("list-clients", "-F", "#{client_width}x#{client_height}")
            }
            #expect(size == "61x17\n")

            #expect(await client.checkAlive())
            await terminal.close()
            #expect(try scratch.tmux("has-session", "-t", "scratch") == "", "closing the terminal leaves tmux running")
            await client.disconnect()
        }

        /// An answer from the list reaches the pane only while it still waits
        /// and still shows what was read, and only once.
        @Test func anAnswerGoesOnlyToTheScreenThatWasRead() async throws {
            guard let scratch = try ScratchHost(phoneAccess: true) else { return }
            try scratch.tmux("send-keys", "-t", "scratch", "clear; printf '\\nRetry it?\\n'; cat", "Enter")
            try scratch.tmux("set-option", "-p", "-t", "scratch", "@fleet_state", "needs-you")
            let client = scratch.client()
            let pane = try #require(try await client.sessions().panes.first).id
            var screen = try await client.screen(of: pane)
            for _ in 0..<50 where !screen.lines.contains(where: { $0.text == "Retry it?" }) {
                try await Task.sleep(for: .milliseconds(100))
                screen = try await client.screen(of: pane)
            }
            func pressed() throws -> Int {
                try scratch.tmux("capture-pane", "-p", "-t", pane).split(separator: "\n").filter { $0.hasPrefix("1") }.count
            }

            // Something else is on the screen by now.
            try scratch.tmux("send-keys", "-t", pane, "no", "Enter")
            try await Task.sleep(for: .milliseconds(300))
            await #expect(throws: HostClient.Failure.paneChanged) {
                try await client.answer(.one, in: pane, showing: screen)
            }
            #expect(try pressed() == 0)

            // The same screen, and it waits no more.
            screen = try await client.screen(of: pane)
            try scratch.tmux("set-option", "-p", "-t", pane, "@fleet_state", "working")
            await #expect(throws: HostClient.Failure.paneChanged) {
                try await client.answer(.one, in: pane, showing: screen)
            }
            #expect(try pressed() == 0)

            try scratch.tmux("set-option", "-p", "-t", pane, "@fleet_state", "needs-you")
            try await client.answer(.one, in: pane, showing: screen)
            for _ in 0..<50 where try pressed() == 0 { try await Task.sleep(for: .milliseconds(100)) }
            #expect(try pressed() == 1)
            await client.disconnect()
        }

        @Test func aDetachEndsQuietlyAndADropThrows() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let client = scratch.client()
            let pane = try #require(try await client.sessions().panes.first)
            let size = TerminalSize(columns: 80, rows: 24)

            let detached = try await client.attach(to: pane.id, source: .tmux, fullScreen: true, size: size)
            try await detached.send([0x02, UInt8(ascii: "d")])
            try await withTimeout(.seconds(10)) { for try await _ in detached.output {} }
            #expect(detached.exitStatus == 0)

            let dropped = try await client.attach(to: pane.id, source: .tmux, fullScreen: true, size: size)
            await client.disconnect()
            await #expect(throws: SSHFailure.closed) {
                try await withTimeout(.seconds(10)) { for try await _ in dropped.output {} }
            }
            #expect(dropped.exitStatus == nil)
            #expect(try await client.sessions().panes.count == 1, "the next use connects again")
        }

        // MARK: Panes

        /// Four panes side by side, as someone at the host arranged them.
        private func fourPanes(_ scratch: ScratchHost) throws -> [String] {
            for _ in 0..<3 {
                try scratch.tmux("split-window", "-t", "scratch", "/bin/sh")
                try scratch.tmux("select-layout", "-t", "scratch", "tiled")
            }
            return try scratch.tmux("list-panes", "-t", "scratch", "-F", "#{pane_id}").split(separator: "\n").map(String.init)
        }

        private func layout(_ scratch: ScratchHost) throws -> String {
            try scratch.tmux("display-message", "-p", "-t", "scratch", "#{window_zoomed_flag} #{pane_id}")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// What the host does by itself takes a moment.
        private func expectLayout(_ expected: String, _ scratch: ScratchHost, _ comment: Comment) async throws {
            for _ in 0..<50 where try layout(scratch) != expected { try await Task.sleep(for: .milliseconds(100)) }
            #expect(try layout(scratch) == expected, comment)
        }

        private let size = TerminalSize(columns: 53, rows: 40)

        @Test(arguments: [false, true]) func aPaneOpensFullScreenAndTheLayoutComesBack(phoneAccess: Bool) async throws {
            guard let scratch = try ScratchHost(phoneAccess: phoneAccess) else { return }
            let panes = try fourPanes(scratch)
            let client = scratch.client()
            let source = try await client.sessions().source
            #expect(source == (phoneAccess ? .phoneAccess : .tmux))

            let terminal = try await client.attach(to: panes[1], source: source, fullScreen: true, size: size)
            try await terminal.send(Array("echo answer-$((6*7))\r".utf8))
            _ = try await read(terminal, until: "answer-42")
            #expect(try layout(scratch) == "1 \(panes[1])")

            // The bar's controls, while attached.
            var window = try await client.control(.select, pane: panes[2])
            #expect(window == WindowPanes(panes: panes, active: panes[2], isZoomed: true))
            window = try await client.control(.showAll, pane: panes[2])
            #expect(window == WindowPanes(panes: panes, active: panes[2], isZoomed: false))
            #expect(try await client.control(.showAll, pane: panes[2]) == window, "asking twice does not zoom in")
            window = try await client.control(.showOnly, pane: panes[3])
            #expect(window == WindowPanes(panes: panes, active: panes[3], isZoomed: true))
            #expect(try await client.control(.showOnly, pane: panes[3]) == window, "asking twice does not zoom out")
            #expect(try layout(scratch) == "1 \(panes[3])")

            await terminal.close()
            try await expectLayout("0 \(panes[3])", scratch, "leaving the terminal")
            #expect(try scratch.tmux("show-options", "-w", "-t", "scratch") == "", "no mark is left on the window")
            await client.disconnect()
        }

        @Test func theLayoutComesBackWhenTheConnectionDies() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let client = scratch.client()
            let terminal = try await client.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(terminal, until: "$")
            #expect(try layout(scratch) == "1 \(panes[0])")
            // What an app that iOS killed looks like: nothing is said, the
            // connection just ends.
            await client.disconnect()
            try await expectLayout("0 \(panes[0])", scratch, "after the connection ended")
        }

        @Test func aZoomMadeAtTheHostIsLeftAlone() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            try scratch.tmux("resize-pane", "-Z", "-t", panes[1])
            let client = scratch.client()
            let terminal = try await client.attach(to: panes[2], source: .tmux, fullScreen: true, size: size)
            _ = try await read(terminal, until: "$")
            #expect(try layout(scratch) == "1 \(panes[2])", "still zoomed, on the pane that was opened")
            await terminal.close()
            for _ in 0..<50 where try scratch.tmux("list-clients") != "" { try await Task.sleep(for: .milliseconds(100)) }
            try await Task.sleep(for: .milliseconds(500))
            #expect(try layout(scratch) == "1 \(panes[2])")
            await client.disconnect()
        }

        @Test func aLateGoodbyeDoesNotUndoTheNextZoom() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let (old, new) = (scratch.client(), scratch.client())
            let first = try await old.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(first, until: "$")
            let second = try await new.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(second, until: "$")
            await old.disconnect()
            for _ in 0..<50 where try scratch.tmux("list-clients").split(separator: "\n").count != 1 {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await Task.sleep(for: .milliseconds(500))
            #expect(try layout(scratch) == "1 \(panes[0])", "the second one is still attached")
            await second.close()
            try await expectLayout("0 \(panes[0])", scratch, "after the last one left")
            await new.disconnect()
        }

        @Test func aLonePaneOrASettingThatIsOffChangesNothing() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let client = scratch.client()
            let lone = try #require(try await client.sessions().panes.first?.id)
            let alone = try await client.attach(to: lone, source: .tmux, fullScreen: true, size: size)
            _ = try await read(alone, until: "$")
            #expect(try layout(scratch) == "0 \(lone)")
            await alone.close()

            let panes = try fourPanes(scratch)
            let terminal = try await client.attach(to: panes[1], source: .tmux, fullScreen: false, size: size)
            _ = try await read(terminal, until: "$")
            #expect(try layout(scratch) == "0 \(panes[1])")
            // Zoomed later with the button, it is still the app's to undo.
            _ = try await client.control(.showOnly, pane: panes[1])
            #expect(try layout(scratch) == "1 \(panes[1])")
            await terminal.close()
            try await expectLayout("0 \(panes[1])", scratch, "after leaving")
            await client.disconnect()
        }

        @Test func thePaneMayCloseWhileItIsShown() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let client = scratch.client()
            let terminal = try await client.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(terminal, until: "$")
            try scratch.tmux("kill-pane", "-t", panes[0])
            await #expect(throws: HostClient.Failure.paneNotFound) { try await client.control(.look, pane: panes[0]) }
            #expect(try await client.control(.showOnly, pane: panes[1]).isZoomed)
            await terminal.close()
            try await expectLayout("0 \(panes[1])", scratch, "the window is found without the pane")
            await client.disconnect()
        }

        /// Scrolling with a finger starts copy mode, where the letters of a
        /// message are commands.
        @Test func aMessageReachesTheProgramAfterScrolling() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let client = scratch.client()
            let pane = try #require(try await client.sessions().panes.first?.id)
            let terminal = try await client.attach(to: pane, source: .tmux, fullScreen: true, size: size)
            _ = try await read(terminal, until: "$")
            // Prints the bytes it gets, and asks for pastes to be marked.
            let program = scratch.directory.appending(path: "program")
            let bytes = scratch.directory.appending(path: "bytes")
            try "printf '\\033[?2004h'; stty raw -echo; echo ready; head -c 21 >'\(bytes.path)'; stty sane; echo finished\n"
                .write(to: program, atomically: true, encoding: .utf8)
            try await terminal.send(Array(". '\(program.path)'\r".utf8))
            _ = try await read(terminal, until: "ready")

            try scratch.tmux("copy-mode", "-t", pane)
            try await client.type(ComposedMessage("one\nqtwo")!, into: pane)
            _ = try await read(terminal, until: "finished")
            #expect(try scratch.tmux("list-buffers") == "", "the text does not stay on the host")
            #expect(try String(contentsOf: bytes, encoding: .utf8) == "\u{1B}[200~one\rqtwo\u{1B}[201~\r")
            await terminal.close()
            await client.disconnect()
        }

        /// The user may move on, or someone at the host may, while a message is
        /// on its way.
        @Test func aMessageReachesItsPaneWhateverIsInFront() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let client = scratch.client()
            let terminal = try await client.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(terminal, until: "$")

            async let sending: Void = client.type(ComposedMessage("echo \"it's\" sent-$((6*7)) é")!, into: panes[0])
            _ = try await client.control(.select, pane: panes[1])
            try await sending
            try scratch.tmux("new-window", "-t", "scratch", "/bin/sh")
            let window = try await client.control(.look, pane: panes[0])
            #expect(window.panes.count == 1 && !panes.contains(window.active), "the new window is on the screen")
            try await client.type(ComposedMessage("echo\techo again-$((7*7))")!, into: panes[0])
            // The terminal goes away as the user leaves it.
            await terminal.close()

            func text(_ pane: String) throws -> String { try scratch.tmux("capture-pane", "-p", "-t", pane) }
            for _ in 0..<50 where try !text(panes[0]).contains("again-49") { try await Task.sleep(for: .milliseconds(100)) }
            #expect(try text(panes[0]).contains("it's sent-42 é"))
            #expect(try text(panes[0]).contains("again-49"))
            for other in [panes[1], window.active] { #expect(try !text(other).contains("echo")) }

            try await client.press(.two, in: panes[2])
            for _ in 0..<50 where try !text(panes[2]).contains("2") { try await Task.sleep(for: .milliseconds(100)) }
            #expect(try text(panes[2]).contains("2"))

            try scratch.tmux("kill-pane", "-t", panes[3])
            await #expect(throws: HostClient.Failure.paneNotFound) {
                try await client.type(ComposedMessage("lost")!, into: panes[3])
            }
            await #expect(throws: HostClient.Failure.paneNotFound) { try await client.press(.yes, in: panes[3]) }
            #expect(try scratch.tmux("list-buffers") == "", "nor the text of a message that had no pane")
            await client.disconnect()
        }

        /// The second device's goodbye takes the first one's mark with it.
        @Test func twoDevicesLeaveNothingZoomed() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let (phone, tablet) = (scratch.client(), scratch.client())
            let first = try await phone.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(first, until: "$")
            let second = try await tablet.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(second, until: "$")
            await second.close()
            try await expectLayout("0 \(panes[0])", scratch, "after the tablet left")
            _ = try await phone.control(.showOnly, pane: panes[0])
            #expect(try layout(scratch) == "1 \(panes[0])")
            await first.close()
            try await expectLayout("0 \(panes[0])", scratch, "after the phone left as well")
            #expect(try scratch.tmux("show-options", "-w", "-t", "scratch") == "")
            await phone.disconnect()
            await tablet.disconnect()
        }

        /// Zoomed with the button after the host changed the window.
        @Test func anotherWindowIsPutBackToo() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let client = scratch.client()
            let terminal = try await client.attach(to: panes[0], source: .tmux, fullScreen: true, size: size)
            _ = try await read(terminal, until: "$")
            try scratch.tmux("new-window", "-t", "scratch", "/bin/sh")
            try scratch.tmux("split-window", "-t", "scratch", "/bin/sh")
            let there = try await client.control(.look, pane: panes[0])
            #expect(there.panes.count == 2)
            #expect(try await client.control(.showOnly, pane: there.active).isZoomed)
            await terminal.close()
            func zoomed() throws -> [String] {
                try scratch.tmux("list-windows", "-a", "-F", "#{window_zoomed_flag}").split(separator: "\n").map(String.init)
            }
            for _ in 0..<50 where try zoomed().contains("1") { try await Task.sleep(for: .milliseconds(100)) }
            #expect(try zoomed() == ["0", "0"])
            await client.disconnect()
        }

        /// What a view goes through while it is laid out and turned. The server
        /// that is asked afterwards has to be the one from before.
        @Test func noWindowSizeEndsTheServer() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            try scratch.tmux("set-option", "-g", "pane-border-status", "top")
            let server = try scratch.tmux("display-message", "-p", "#{pid}")
            let client = scratch.client()
            let terminal = try await client.attach(
                to: panes[0], source: .tmux, fullScreen: true, size: TerminalSize(columns: 0, rows: 0))
            func drawnFor(_ size: String) async throws -> Bool {
                for _ in 0..<50 {
                    if try scratch.tmux("list-clients", "-F", "#{client_width}x#{client_height}") == size + "\n" { return true }
                    try await Task.sleep(for: .milliseconds(100))
                }
                return false
            }
            #expect(try await drawnFor("2x3"))
            for (columns, rows, told) in [(53, 0, "53x3"), (0, 40, "2x40"), (1, 1, "2x3"), (53, 1, "53x3"), (110, 4, "110x4"), (53, 40, "53x40")] {
                try await terminal.resize(to: TerminalSize(columns: columns, rows: rows))
                #expect(try await drawnFor(told))
                try await terminal.send(Array("seq 1 60\r".utf8))
                // Drawn anew at that size, with the panes zoomed and not.
                _ = try await client.control(.showAll, pane: panes[0])
                _ = try await client.control(.showOnly, pane: panes[0])
                #expect(try scratch.tmux("display-message", "-p", "#{pid}") == server, "at \(told)")
            }
            await terminal.close()
            await client.disconnect()
        }

        /// Back again before the terminal has drawn.
        @Test func leavingAtOnceLeavesNothingZoomed() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let panes = try fourPanes(scratch)
            let client = scratch.client()
            for delay in [0, 20, 40, 80, 160] {
                let terminal = try await client.attach(to: panes[1], source: .tmux, fullScreen: true, size: size)
                try await Task.sleep(for: .milliseconds(delay))
                await terminal.close()
                try await Task.sleep(for: .milliseconds(700))
                #expect(try layout(scratch).hasPrefix("0 "), "left after \(delay) ms")
            }
            #expect(try scratch.tmux("show-options", "-w", "-t", "scratch") == "")
            await client.disconnect()
        }

        @Test func aConnectionThatWentSilentIsNoticedInTime() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let client = HostClient(
                host: scratch.host, connector: NIOSSHConnector(key: scratch.key), probeTimeout: .seconds(1))
            _ = try await client.sessions()
            #expect(await client.checkAlive())
            try scratch.signalConnections(SIGSTOP)
            defer { try? scratch.signalConnections(SIGCONT) }
            let start = ContinuousClock.now
            #expect(await !client.checkAlive())
            #expect(ContinuousClock.now - start < .seconds(3))
        }

        /// A program that prints faster than the phone draws must wait, not
        /// fill the phone's memory.
        @Test func outputNobodyReadsStopsTheProgram() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let connection = try await NIOSSHConnector(key: scratch.key).connect(
                host: "127.0.0.1", port: scratch.host.port, user: scratch.host.user, pinned: scratch.host.pinnedKeys)
            let counter = scratch.directory.appending(path: "counter")
            let block = 100_000
            let terminal = try await connection.openTerminal(
                running: "/bin/sh -c 'n=0; while head -c \(block) /dev/zero | tr \"\\0\" x; do n=$((n+1)); echo $n >\"\(counter.path)\"; done'",
                size: TerminalSize(columns: 80, rows: 24))
            func written() -> Int {
                Int((try? String(contentsOf: counter, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
            }
            // Until it stands still.
            var stalled = 0
            var last = -1
            for _ in 0..<60 where stalled < 5 {
                try await Task.sleep(for: .milliseconds(200))
                let now = written()
                stalled = now == last && now > 0 ? stalled + 1 : 0
                last = now
            }
            print("stood still after \(last * block) bytes")
            #expect(stalled == 5, "it never stopped, at \(last * block) bytes")
            #expect(last * block < 6_000_000)

            // Reading lets it go on.
            try await withTimeout(.seconds(20)) {
                var read = 0
                for try await bytes in terminal.output {
                    read += bytes.count
                    if read > 12_000_000 { break }
                }
            }
            #expect(written() > last)
            await connection.close()
        }

        @Test func listensForSudoAndAnswersBesideATerminal() async throws {
            guard let scratch = try ScratchHost(phoneAccess: true) else { return }
            let folder = scratch.directory.appending(path: "approve")
            let client = scratch.client()
            let listing = try await client.sessions()
            #expect(try await client.approvers() == nil, "a phone-access without the feature")
            let key = HostKeyFingerprint(keyA)!
            await #expect(throws: HostClient.WatchFailure.notOffered) { try await client.watchApprovals(key: key) { _ in } }

            for name in ["requests", "responses"] {
                try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
            }
            try Data().write(to: folder.appending(path: "off"))
            await #expect(throws: HostClient.WatchFailure.turnedOff) { try await client.offersApprovals() }
            await #expect(throws: HostClient.WatchFailure.turnedOff) { try await client.watchApprovals(key: key) { _ in } }
            try FileManager.default.removeItem(at: folder.appending(path: "off"))
            #expect(try await client.offersApprovals())
            #expect(try await client.approvers() == [])
            await #expect(throws: HostClient.WatchFailure.notEnrolled) { try await client.watchApprovals(key: key) { _ in } }
            try Data(#"[{"name":"my-phone","fingerprint":"\#(key)","added":1}]"#.utf8).write(to: folder.appending(path: "approvers.json"))

            let vector = ApprovalVectors.plain
            try vector.bytes.write(to: folder.appending(path: "requests/\(ApprovalVectors.id).req"))
            let terminal = try await client.attach(
                to: listing.panes[0].id, source: listing.source, fullScreen: false, size: TerminalSize(columns: 80, rows: 24))
            let (events, heard) = AsyncStream<ApprovalEvent>.makeStream()
            let watch = Task { try await client.watchApprovals(key: key) { heard.yield($0) } }
            var received: Data?
            for await event in events {
                if case .request(let id, let bytes) = event {
                    #expect(id == ApprovalVectors.id)
                    received = bytes
                    break
                }
            }
            #expect(received == vector.bytes, "byte for byte")

            // The one place is taken, also for another connection.
            let other = scratch.client()
            await #expect(throws: HostClient.WatchFailure.elsewhere) { try await other.watchApprovals(key: key) { _ in } }
            #expect(try await other.offersApprovals())
            await other.disconnect()

            try await client.answer(try #require(.deny(id: ApprovalVectors.id)))
            let answer = try String(contentsOf: folder.appending(path: "responses/\(ApprovalVectors.id).rsp"), encoding: .utf8)
            #expect(answer == #"{"v":1,"id":"\#(ApprovalVectors.id)","decision":"deny"}"# + "\n")
            await #expect(throws: HostClient.AnswerFailure.self) {
                try await client.answer(try #require(.deny(id: ApprovalVectors.id)))
            }

            // Stopping frees the Mac's place and leaves the terminal alone.
            watch.cancel()
            _ = await watch.result
            let marker = folder.appending(path: "listening").path
            for _ in 0..<50 where FileManager.default.fileExists(atPath: marker) { try await Task.sleep(for: .milliseconds(100)) }
            #expect(!FileManager.default.fileExists(atPath: marker))
            try await terminal.send(Array("echo still-$((6*7))\r".utf8))
            _ = try await read(terminal, until: "still-42")
            await client.disconnect()
        }

        @Test func refusesAChangedOrUnknownHostKey() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let real = scratch.host.pinnedKeys[0]
            let wrong = HostKeyFingerprint(keyA)!
            let presented = PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: real)
            await #expect(throws: SSHFailure.hostKeyChanged(presented: presented, pinned: [wrong])) {
                try await scratch.client(pinned: [wrong]).sessions()
            }
            await #expect(throws: SSHFailure.hostKeyUnknown(presented)) {
                try await scratch.client(pinned: []).sessions()
            }
        }

        @Test func saysWhenTheKeyIsNotAccepted() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false, authorize: false) else { return }
            await #expect(throws: SSHFailure.keyNotAccepted) { try await scratch.client().sessions() }
        }

        @Test func saysAtOnceWhenNothingListens() async throws {
            var host = RemoteHost.example
            // The discard port: nothing serves it on a Mac.
            host.port = 9
            host.addresses = [HostAddress(host: "127.0.0.1", network: .other("loopback"))]
            let client = HostClient(
                host: host, connector: NIOSSHConnector(key: try DeviceKey.generate(preferSecureEnclave: false)),
                connectTimeout: .seconds(30))
            let start = ContinuousClock.now
            await #expect(throws: SSHFailure.refused) { try await client.sessions() }
            #expect(ContinuousClock.now - start < .seconds(5))
        }

        @Test func aSecureEnclaveKeyLogsIn() async throws {
            guard SecureEnclave.isAvailable else { return print("SKIPPED: no Secure Enclave") }
            guard let scratch = try ScratchHost(phoneAccess: false, enclaveKey: true) else { return }
            #expect(scratch.key.kind == .secureEnclaveP256)
            #expect(scratch.key.authorizedKeysLine.hasPrefix("ecdsa-sha2-nistp256 "))
            #expect(try await scratch.client().sessions().panes.count == 1)
        }
    }
#endif
