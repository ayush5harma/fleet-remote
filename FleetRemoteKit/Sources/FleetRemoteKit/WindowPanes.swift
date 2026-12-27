import Foundation

/// What the app asks tmux to do about panes while a terminal is open. Each one
/// says what should be true afterwards instead of "toggle", because the window
/// is shared: someone at the host may have changed it a moment ago.
public enum PaneControl: Hashable, Sendable, CaseIterable {
    /// Only asks how the window looks.
    case look
    /// Zoom in: this pane fills the window.
    case showOnly
    /// Zoom out: every pane of the window.
    case showAll
    /// Another pane of the window, zoomed if the last one was.
    case select
    /// Ends tmux's copy mode, which scrolling with a finger starts. Text sent
    /// while it lasts would be read as its commands and not reach the program.
    case leaveScrollback
}

/// The panes of the window a terminal shows, in tmux's order.
public struct WindowPanes: Hashable, Sendable {
    public let panes: [RemotePane.ID]
    public let active: RemotePane.ID
    public let isZoomed: Bool

    public init(panes: [RemotePane.ID], active: RemotePane.ID, isZoomed: Bool) {
        self.panes = panes
        self.active = active
        self.isZoomed = isZoomed
    }

    /// Counted from 1.
    public var position: Int { (panes.firstIndex(of: active) ?? 0) + 1 }

    /// The pane `step` places on, going round at the ends. `nil` when there is
    /// no other pane.
    public func neighbour(_ step: Int) -> RemotePane.ID? {
        guard panes.count > 1, let index = panes.firstIndex(of: active) else { return nil }
        let count = panes.count
        return panes[((index + step) % count + count) % count]
    }
}

extension SessionListing {
    /// The panes of one window with what the list knows about them, the ones
    /// that wait for the user first. A pane too new for the list is still there.
    public func panes(of window: WindowPanes) -> [RemotePane] {
        let known = panes.filter { window.panes.contains($0.id) }
        let missing = window.panes.filter { id in !known.contains { $0.id == id } }
        return known + missing.map { RemotePane(id: $0, sessionName: "") }
    }

    /// The window a pane is in, as far as the list can tell. Good enough to lay
    /// out the screen before the host has answered.
    public func window(around id: RemotePane.ID, zoomed: Bool) -> WindowPanes? {
        guard let pane = panes.first(where: { $0.id == id }) else { return nil }
        let together = panes.filter { $0.sessionName == pane.sessionName && $0.windowIndex == pane.windowIndex }
        // By number: %9 comes before %10.
        let ids = together.map(\.id).sorted { a, b in a.count == b.count ? a < b : a.count < b.count }
        return WindowPanes(panes: ids, active: id, isZoomed: zoomed && ids.count > 1)
    }
}
