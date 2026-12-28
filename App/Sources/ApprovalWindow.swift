import FleetRemoteKit
import SwiftUI
import UIKit

/// A request can come while any other sheet or question is open, and has about
/// a minute. A sheet of its own window comes up over all of them, where one in
/// the app's window would wait for the open one to close.
@MainActor
final class ApprovalWindow {
    private unowned let center: ApprovalCenter
    private var window: UIWindow?
    /// What had the keyboard, usually the terminal.
    private weak var typing: UIResponder?
    private weak var appWindow: UIWindow?

    init(center: ApprovalCenter) {
        self.center = center
    }

    private var isShown = false

    func set(shown: Bool) {
        isShown = shown
        if shown { show() }
        // Otherwise the sheet goes down first, and says when it has.
    }

    func vanish() {
        isShown = false
        close()
    }

    private func show() {
        guard window == nil,
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        // Keys typed for the terminal must not land here, nor the other way
        // round, and the keyboard would cover the buttons.
        typing = UIResponder.current
        typing?.resignFirstResponder()
        appWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.rootViewController = UIHostingController(rootView: ApprovalStage { [weak self] in self?.close() }.environment(center))
        window.rootViewController?.view.backgroundColor = .clear
        window.makeKeyAndVisible()
        self.window = window
    }

    private func close() {
        guard !isShown, let window else { return }
        window.isHidden = true
        window.windowScene = nil
        self.window = nil
        center.hasClosed()
        // Hardware keys go to the key window.
        appWindow?.makeKey()
        typing?.becomeFirstResponder()
        typing = nil
    }
}

private struct ApprovalStage: View {
    @Environment(ApprovalCenter.self) private var center
    let gone: () -> Void
    @State private var isUp = false

    var body: some View {
        Color.clear
            .sheet(isPresented: $isUp, onDismiss: dismissed) { CurrentRequest().environment(center) }
            .onChange(of: center.queue.current == nil, initial: true) { _, isEmpty in isUp = !isEmpty }
    }

    private func dismissed() {
        guard center.queue.current != nil else { return gone() }
        // Another came while this one went down, which SwiftUI does not notice.
        isUp = false
        Task { isUp = true }
    }
}

/// Reads the queue itself: a sheet keeps what its content was given when it
/// opened, which can be nothing yet.
private struct CurrentRequest: View {
    @Environment(ApprovalCenter.self) private var center
    /// Stays on the sheet while it goes down.
    @State private var last: ApprovalQueue.Item?

    var body: some View {
        Group {
            // By all of it: the Mac chooses the ids, and what was read of one
            // request must not count for other bytes under the same one.
            if center.showsAll {
                ApprovalList()
            } else if let item = center.queue.current ?? last {
                ApprovalSheet(item: item).id(item)
            }
        }
        .onChange(of: center.queue.current, initial: true) { _, current in
            if let current { last = current }
        }
    }
}

extension UIResponder {
    private static weak var found: UIResponder?

    /// The one that has the keyboard: an action without a target goes to it.
    fileprivate static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(reportSelf), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func reportSelf() { UIResponder.found = self }
}
