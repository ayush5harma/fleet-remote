import Foundation
import Testing

@testable import FleetRemoteKit

struct InboxTests {
    private let mini = UUID(), air = UUID()

    private func pane(_ id: String, _ state: PaneState, at seconds: TimeInterval = 0, title: String = "A task") -> RemotePane {
        RemotePane(id: id, sessionName: "demo", title: title, state: state, activity: Date(timeIntervalSince1970: seconds))
    }

    private func inbox(mini first: [RemotePane], air second: [RemotePane], airIsLive: Bool = true) -> Inbox {
        Inbox([
            .init(host: mini, name: "example-mini", panes: first),
            .init(host: air, name: "example-air", panes: second, isLive: airIsLive),
        ])
    }

    @Test func theSessionsOfEveryMacStandInOneList() {
        let inbox = inbox(
            mini: [pane("%1", .working, at: 10), pane("%2", .needsYou, at: 5), pane("%3", .done, at: 50)],
            air: [pane("%1", .needsYou, at: 30), pane("%2", .unknown, at: 90), pane("%3", .working, at: 20)])
        // Across Macs the most recently active comes first, and the same pane
        // id on two Macs is two sessions.
        #expect(inbox.needsYou.map(\.id) == [.init(host: air, pane: "%1"), .init(host: mini, pane: "%2")])
        #expect(inbox.working.map(\.id) == [.init(host: air, pane: "%3"), .init(host: mini, pane: "%1")])
        // Done before what says nothing, however recent.
        #expect(inbox.quiet.map(\.pane.state) == [.done, .unknown])
        #expect(inbox.needsYou.first?.hostName == "example-air")
    }

    @Test func aMacThatStoppedAnsweringSaysNothingAboutNow() {
        let inbox = inbox(mini: [pane("%1", .working)], air: [pane("%1", .needsYou)], airIsLive: false)
        #expect(inbox.needsYou.isEmpty)
        #expect(inbox.working.map(\.host) == [mini])
    }

    @Test func aCardStaysWhereItIsWhenAnotherSessionStartsToWait() {
        let before = inbox(mini: [pane("%1", .needsYou, at: 1)], air: [pane("%2", .needsYou, at: 2)])
        let order = before.needsYou.map(\.id)
        let after = inbox(
            mini: [pane("%1", .needsYou, at: 100), pane("%9", .needsYou, at: 200)], air: [pane("%2", .needsYou, at: 2)])
        #expect(after.needsYou(keeping: order).map(\.pane.id) == ["%2", "%1", "%9"])
        // One that stopped waiting leaves no gap behind.
        let answered = inbox(mini: [pane("%1", .needsYou, at: 100)], air: [pane("%2", .working)])
        #expect(answered.needsYou(keeping: order).map(\.pane.id) == ["%1"])
    }

    @Test func theNextOneIsTheOneThatHasWaitedLongest() {
        let inbox = inbox(
            mini: [pane("%1", .needsYou, at: 50), pane("%2", .needsYou, at: 10)], air: [pane("%3", .needsYou, at: 30)])
        #expect(inbox.waiting(besides: .init(host: mini, pane: "%1")).map(\.pane.id) == ["%2", "%3"])
        // The one shown is never its own successor, and one that does not wait
        // leaves all of them.
        #expect(inbox.waiting(besides: .init(host: mini, pane: "%2")).map(\.pane.id) == ["%3", "%1"])
        #expect(inbox.waiting(besides: .init(host: air, pane: "%9")).count == 3)
    }

    @Test func aRowNamesThePlanStepApartFromTheTitle() {
        let plan = pane("%1", .working, title: "Build the release ▓▓▓▓░░ 4/6 Run the checks")
        #expect(plan.rowTitle == "Build the release")
        #expect(plan.stepName == "Run the checks")
        #expect(plan.displayTitle == "Build the release: Run the checks")
        let onlySteps = pane("%2", .working, title: "4/6 Run the checks")
        #expect(onlySteps.rowTitle == "Run the checks")
        #expect(onlySteps.stepName == nil)
        #expect(pane("%3", .done, title: "Docs pass").rowTitle == "Docs pass")
    }
}
