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

    static func attachWithPhoneAccess(_ pane: String) -> String {
        shell("exec phone-access attach \(quote(pane))")
    }

    static func attachWithTmux(_ pane: String, socket: String?) -> String {
        // Given a pane id, attach-session opens its session with that pane's
        // window in front (measured on tmux 3.8).
        shell("exec \(tmux(socket)) attach-session -t \(quote(pane))")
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
