import Foundation

/// Everything the app assumes about the other machine: the commands it runs
/// there and the text they print. If `phone-access` changes, this is the only
/// file that has to follow.
public enum HostContract {
    /// The shell's word for "no such command".
    static let notFound = 127

    // MARK: Commands

    static func listWithPhoneAccess() -> String {
        shell("command -v phone-access >/dev/null 2>&1 || exit \(notFound); exec phone-access sessions --json")
    }

    static func listWithTmux(socket: String?) -> String {
        shell(
            "command -v tmux >/dev/null 2>&1 || exit \(notFound); exec \(tmux(socket)) list-panes -a -F \(quote(TmuxFormat.format))"
        )
    }

    /// Which agent runs in each pane whose program is Node or Python.
    static func findAgents(socket: String?) -> String {
        shell(
            "{ \(tmux(socket)) list-panes -a -F \(quote("P #{pane_tty} #{pane_id}")); "
                + "ps -ax -o tty= -o stat= -o args=; } 2>/dev/null | awk \(quote(AgentBrand.finder))")
    }

    static func parseAgents(_ text: String) -> [RemotePane.ID: String] {
        var agents = [RemotePane.ID: String]()
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ").map(String.init)
            guard words.count == 2, RemotePane.isValidID(words[0]), AgentBrand(command: words[1]) != nil else { continue }
            agents[words[0]] = words[1]
        }
        return agents
    }

    static func attachWithPhoneAccess(_ pane: String, fullScreen: Bool) -> String {
        attach(pane, running: "phone-access attach \(quote(pane))", fullScreen: fullScreen, socket: nil)
    }

    static func attachWithTmux(_ pane: String, fullScreen: Bool, socket: String?) -> String {
        // Given a pane id, attach-session opens its session with that pane's
        // window in front (measured on tmux 3.8).
        attach(
            pane, running: "\(tmux(socket)) attach-session -t \(quote(pane))", fullScreen: fullScreen, socket: socket)
    }

    /// Window options that say which attachment is the app's latest and that the
    /// app, not someone at the host, zoomed the window.
    private static let attachedBy = "@fleet_remote_attached", zoomedHere = "@fleet_remote_zoomed"

    /// The zoom is made before attaching, so that the other panes never flash
    /// by, and undone here on the host, so that the layout comes back however
    /// the attachment ends: the app may be killed or the network gone, and then
    /// nothing could be sent. The shell's process number marks the attachment:
    /// one that ends late must not undo the zoom of the one that replaced it.
    ///
    /// The windows to put back are found by their marks at the end. The pane may
    /// be gone by then, and another window zoomed: one that came to the front
    /// meanwhile, or one whose mark a second device removed when it left. Neither
    /// names an attachment.
    private static func attach(_ pane: String, running command: String, fullScreen: Bool, socket: String?) -> String {
        let begin = tmuxCommands(
            [["set-option", "-w", "-t", pane, attachedBy, "<pid>"]] + (fullScreen ? showOnly(pane) : []), socket: socket)
        let marked = tmuxCommands(
            [["list-windows", "-a", "-F", "#{?#{||:#{\(attachedBy)},#{\(zoomedHere)}},#{window_id},}"]], socket: socket)
        let mine = "#{||:#{==:#{\(attachedBy)},<pid>},#{==:#{\(attachedBy)},}}"
        let end = tmuxCommands(
            [
                [
                    "if-shell", "-F", "-t", "<window>",
                    "#{&&:\(mine),#{&&:#{window_zoomed_flag},#{==:#{\(zoomedHere)},1}}}",
                    "resize-pane -Z -t <window>",
                ],
                [
                    "if-shell", "-F", "-t", "<window>", mine,
                    "set-option -wu -t <window> \(zoomedHere) ; set-option -wu -t <window> \(attachedBy)",
                ],
            ], socket: socket)
        // Both words are filled in by the shell on the host, from its own number
        // and from tmux's answer.
        func filled(_ text: String) -> String {
            text.replacingOccurrences(of: "<pid>", with: "'\"$$\"'").replacingOccurrences(of: "<window>", with: "'\"$window\"'")
        }
        return shell(
            """
            trap : HUP TERM
            \(filled(begin)) >/dev/null 2>&1 </dev/null
            \(command)
            status=$?
            for window in $(\(marked) 2>/dev/null </dev/null); do
            \(filled(end)) >/dev/null 2>&1 </dev/null
            done
            exit $status
            """)
    }

    // MARK: Panes

    /// - Parameter pane: a checked id. It is the only part that is not fixed.
    static func control(_ control: PaneControl, pane: String, socket: String?) -> String {
        let act: [[String]] =
            switch control {
            // Someone at the host zoomed out: the next zoom is not the app's.
            case .look:
                [["if-shell", "-F", "-t", pane, "#{==:#{window_zoomed_flag},0}", "set-option -wu -t \(pane) \(zoomedHere)"]]
            case .showOnly: showOnly(pane)
            case .showAll:
                [
                    ["if-shell", "-F", "-t", pane, "#{window_zoomed_flag}", "resize-pane -Z -t \(pane)"],
                    ["set-option", "-wu", "-t", pane, zoomedHere],
                ]
            // -Z keeps the zoom, which moving to another pane ends otherwise.
            case .select: [["select-pane", "-Z", "-t", pane]]
            }
        // The whole session, because another of its windows may be the one on
        // the screen by now.
        let look = [
            "list-panes", "-s", "-t", pane, "-F", "#{window_active} #{pane_id} #{pane_active} #{window_zoomed_flag}",
        ]
        return shell("exec " + tmuxCommands(act + [look], socket: socket))
    }

    /// `resize-pane -Z` toggles, and on a window zoomed on another pane it zooms
    /// out, so the pane is selected first and the window looked at.
    private static func showOnly(_ pane: String) -> [[String]] {
        [
            ["select-pane", "-Z", "-t", pane],
            [
                "if-shell", "-F", "-t", pane, "#{&&:#{!=:#{window_panes},1},#{==:#{window_zoomed_flag},0}}",
                "resize-pane -Z -t \(pane) ; set-option -w -t \(pane) \(zoomedHere) 1",
            ],
        ]
    }

    // MARK: Messages

    /// Puts what it reads into a pane and presses Return there. tmux does it, by
    /// the pane's id, because keys typed into the terminal go to whatever is in
    /// front when they arrive, and that can change between the text and Return.
    static func type(paste: Bool, pane: String, socket: String?) -> String {
        let buffer = "fleet-remote-"
        let put = tmuxCommands(
            [
                leaveScrollback(pane), ["load-buffer", "-b", buffer + "<pid>", "-"],
                ["paste-buffer", "-d"] + (paste ? ["-p"] : []) + ["-b", buffer + "<pid>", "-t", pane],
            ], socket: socket)
        // The text must not stay behind where the pane was gone.
        let forget = tmuxCommands([["delete-buffer", "-b", buffer + "<pid>"]], socket: socket)
        let submit = tmuxCommands([["send-keys", "-t", pane, "Enter"]], socket: socket)
        // Return goes on its own a moment later: a program that gets it in one
        // piece with the text takes it for part of a paste and waits for more.
        return shell(
            """
            \(put.replacingOccurrences(of: "<pid>", with: "'\"$$\"'")) || { \(forget.replacingOccurrences(of: "<pid>", with: "'\"$$\"'")) 2>/dev/null; exit 1; }
            sleep 0.15 || sleep 1
            exec \(submit)
            """)
    }

    static func press(_ reply: QuickReply, pane: String, socket: String?) -> String {
        shell("exec " + tmuxCommands([leaveScrollback(pane), ["send-keys", "-t", pane, reply.rawValue]], socket: socket))
    }

    /// What a pane shows now, as text alone, with the lines tmux wrapped joined.
    static func screen(pane: String, socket: String?) -> String {
        shell("exec " + tmuxCommands([["capture-pane", "-p", "-J", "-t", pane]], socket: socket))
    }

    /// The pane stopped waiting, or shows something else. Nothing was pressed.
    static let changed = 3

    /// One key for a pane that still waits and still shows what the user saw,
    /// which comes on standard input. Looked at and pressed in one go on the
    /// host, so that next to nothing can happen in between.
    static func answer(_ reply: QuickReply, pane: String, socket: String?) -> String {
        let state = tmuxCommands([["display-message", "-p", "-t", pane, "#{@fleet_state}"]], socket: socket)
        let screen = tmuxCommands([["capture-pane", "-p", "-J", "-t", pane]], socket: socket)
        let press = tmuxCommands([leaveScrollback(pane), ["send-keys", "-t", pane, reply.rawValue]], socket: socket)
        return shell(
            "shown=$(cat); [ \"$(\(state))\" = needs-you ] || exit \(changed); "
                + "[ \"$(\(screen))\" = \"$shown\" ] || exit \(changed); exec \(press)")
    }

    /// Ends tmux's copy mode, which scrolling with a finger starts, and in which
    /// keys are its commands and do not reach the program.
    private static func leaveScrollback(_ pane: String) -> [String] {
        ["if-shell", "-F", "-t", pane, "#{pane_in_mode}", "send-keys -X -t \(pane) cancel"]
    }

    /// Several commands in one call: tmux runs them without letting another
    /// client in between.
    private static func tmuxCommands(_ commands: [[String]], socket: String?) -> String {
        tmux(socket) + " " + commands.map { $0.map(quote).joined(separator: " ") }.joined(separator: " ';' ")
    }

    static func parseWindow(_ text: String) -> WindowPanes? {
        let rows = text.split(whereSeparator: \.isNewline).map { $0.split(separator: " ").map(String.init) }
        guard rows.allSatisfy({ $0.count == 4 && RemotePane.isValidID($0[1]) }) else { return nil }
        let shown = rows.filter { $0[0] == "1" }
        guard let active = shown.first(where: { $0[2] == "1" }) else { return nil }
        return WindowPanes(panes: shown.map { $0[1] }, active: active[1], isZoomed: active[3] == "1")
    }

    /// Asks nothing of the host except to answer.
    static let probe = "true"

    /// `-u`: an SSH command usually runs without a locale, and tmux then
    /// replaces every character outside ASCII with an underscore.
    private static func tmux(_ socket: String?) -> String {
        guard let socket, !socket.isEmpty else { return "tmux -u" }
        return "tmux -u -L \(quote(socket))"
    }

    /// Runs `script` in `sh` whatever the user's login shell is (fish does not
    /// read POSIX syntax), with the places tmux is usually installed on PATH:
    /// sshd starts commands with the system directories only.
    static func shell(_ script: String) -> String {
        let path = [
            "$HOME/.local/bin", "$HOME/.nix-profile/bin", "/etc/profiles/per-user/$(id -un)/bin",
            "/run/current-system/sw/bin", "/opt/homebrew/bin", "/usr/local/bin", "/home/linuxbrew/.linuxbrew/bin",
        ].joined(separator: ":")
        return "/bin/sh -c " + quote("PATH=\"$PATH:\(path)\"; export PATH; \(script)")
    }

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Approving sudo

    /// What fleet's docs/phone-approval.md gives an app. A `phone-access` from
    /// before it answers each with a usage error.
    ///
    /// A fingerprint is `SHA256:` and base64, which its type guarantees, so it
    /// holds nothing that a shell would read as anything else.
    static func watchApprovals(key: HostKeyFingerprint? = nil) -> String {
        let option = key.map { " --key=\($0.description)" } ?? ""
        return shell("command -v phone-access >/dev/null 2>&1 || exit \(notFound); exec phone-access approvals watch --json\(option)")
    }
    static let answerApproval = shell("exec phone-access approvals respond")

    /// What `respond` says of a request that ended before its answer came. There
    /// is no status for it, and a Mac that does not say `gone` says only this.
    static func meansNobodyWaits(_ errorText: String) -> Bool {
        ["no request with that id is waiting for you", "that request has expired"].contains { errorText.contains($0) }
    }
    static let listApprovers = shell("command -v phone-access >/dev/null 2>&1 || exit \(notFound); exec phone-access approver list --json")

    /// Why a watch ended by itself.
    /// What enrolls, removes and lists the keys that can approve. In full: it
    /// lives where only root can change it, and a bare name would leave it to
    /// the caller's PATH which file gets the password.
    public static let approverCommand = "/usr/bin/sudo /run/current-system/sw/bin/fleet-approver"
    /// Only root's own shell tells the truth about these files.
    public static let lookAtApprovers = "ls /var/db/fleet-approve/approvers"

    static func watchEnd(status: Int?, errorText: String) -> HostClient.WatchFailure {
        switch status {
        case notFound, 2: .notOffered
        case 3: .turnedOff
        case 4: .elsewhere
        case 5: .notEnrolled
        default: .ended(said(errorText))
        }
    }

    /// What the command said, fit for one line on a screen.
    static func said(_ errorText: String) -> String {
        var text = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("phone-access: ") { text.removeFirst("phone-access: ".count) }
        return String(VisibleText(text).flat.prefix(300))
    }

    // MARK: phone-access sessions --json

    public struct UnreadableListing: Error, Hashable, LocalizedError {
        public var errorDescription: String? { "The Mac's list of sessions could not be read." }
    }

    public static func decodeSessions(_ data: Data) throws -> SessionListing {
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw UnreadableListing()
        }
        let machine = document.host.map(shortName)
        let panes = document.sessions.flatMap { session in
            (session.windows ?? []).flatMap { window in
                (window.panes ?? []).compactMap { pane -> RemotePane? in
                    guard RemotePane.isValidID(pane.id) else { return nil }
                    // tmux's title for a pane nobody named; see parseTmuxPanes.
                    let isMachineName = pane.title.map(shortName) == machine
                    return RemotePane(
                        id: pane.id, sessionName: session.name ?? "", sessionAttached: session.attached ?? false,
                        windowIndex: window.index ?? 0, windowName: window.name ?? "",
                        title: isMachineName ? "" : pane.title ?? "",
                        command: pane.command ?? "", state: PaneState(contractValue: pane.state ?? ""),
                        activity: pane.activity.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
                        width: pane.width, height: pane.height)
                }
            }
        }
        return SessionListing(source: .phoneAccess, hostName: document.host, panes: panes)
    }

    private static func shortName(_ host: String) -> String {
        host.lowercased().hasSuffix(".local") ? String(host.lowercased().dropLast(6)) : host.lowercased()
    }

    // Nearly everything is optional: a field that is missing should cost one
    // detail on a row, not the whole list.
    private struct Document: Decodable {
        var host: String?
        var sessions: [Session]
    }
    private struct Session: Decodable {
        var name: String?
        var attached: Bool?
        var windows: [Window]?
    }
    private struct Window: Decodable {
        var index: Int?
        var name: String?
        var panes: [Pane]?
    }
    private struct Pane: Decodable {
        var id: String
        var title: String?
        var command: String?
        var state: String?
        var activity: Double?
        var width: Int?
        var height: Int?
    }

    // MARK: tmux list-panes

    enum TmuxFormat {
        /// Printable, because tmux rewrites control characters in its output.
        static let separator = "<|fr|>"
        /// Fields the user or a program can fill with any text go last, and the
        /// title last of all, so that text holding the separator can only spill
        /// into itself.
        static let fields = [
            "pane_id", "session_attached", "window_index", "window_activity", "pane_width", "pane_height",
            "host", "host_short", "pane_current_command", "session_name", "window_name", "pane_title",
        ]
        static let format = fields.map { "#{\($0)}" }.joined(separator: separator)
    }

    public static func parseTmuxPanes(_ text: String) -> SessionListing {
        let panes = text.split(whereSeparator: \.isNewline).compactMap { line -> RemotePane? in
            let fields = String(line).split(
                separator: TmuxFormat.separator, maxSplits: TmuxFormat.fields.count - 1, omittingEmptySubsequences: false
            ).map(String.init)
            guard fields.count == TmuxFormat.fields.count, RemotePane.isValidID(fields[0]) else { return nil }
            // tmux titles a pane nobody named after the machine, which says
            // nothing in a list of that machine's panes.
            let named = fields.map(unescape)
            let title = fields[11] == fields[6] || fields[11] == fields[7] ? "" : named[11]
            return RemotePane(
                id: fields[0], sessionName: named[9], sessionAttached: (Int(fields[1]) ?? 0) > 0,
                windowIndex: Int(fields[2]) ?? 0, windowName: named[10], title: title, command: fields[8],
                activity: Double(fields[3]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
                width: Int(fields[4]), height: Int(fields[5]))
        }
        return SessionListing(source: .tmux, panes: panes)
    }

    /// tmux keeps names and titles with every backslash doubled (seen in 3.8).
    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: #"\\"#, with: #"\"#)
    }

    /// tmux exits with 1 when nothing runs, which is an empty list, not a failure.
    static func meansNoServer(_ errorText: String) -> Bool {
        errorText.contains("no server running") || errorText.contains("No such file or directory")
            || errorText.contains("no sessions")
    }
}
