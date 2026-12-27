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
                to: pane.id, source: listing.source, size: TerminalSize(columns: 90, rows: 30))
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

        @Test func aDetachEndsQuietlyAndADropThrows() async throws {
            guard let scratch = try ScratchHost(phoneAccess: false) else { return }
            let client = scratch.client()
            let pane = try #require(try await client.sessions().panes.first)
            let size = TerminalSize(columns: 80, rows: 24)

            let detached = try await client.attach(to: pane.id, source: .tmux, size: size)
            try await detached.send([0x02, UInt8(ascii: "d")])
            try await withTimeout(.seconds(10)) { for try await _ in detached.output {} }
            #expect(detached.exitStatus == 0)

            let dropped = try await client.attach(to: pane.id, source: .tmux, size: size)
            await client.disconnect()
            await #expect(throws: SSHFailure.closed) {
                try await withTimeout(.seconds(10)) { for try await _ in dropped.output {} }
            }
            #expect(dropped.exitStatus == nil)
            #expect(try await client.sessions().panes.count == 1, "the next use connects again")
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
