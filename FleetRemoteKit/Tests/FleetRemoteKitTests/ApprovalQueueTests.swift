import Foundation
import Testing

@testable import FleetRemoteKit

@Suite struct ApprovalQueueTests {
    private let mac = UUID()
    private let other = UUID()
    private let start = ContinuousClock.now

    private func id(_ digit: Int) -> String { String(ApprovalVectors.id.dropLast()) + String(digit) }

    private func key(_ digit: Int, on host: UUID? = nil) -> ApprovalQueue.Item.ID { .init(host: host ?? mac, request: id(digit)) }

    /// One that ends `seconds` after the time the vectors begin at.
    @discardableResult
    private func add(
        _ digit: Int, to queue: inout ApprovalQueue, from host: UUID? = nil, for seconds: Int = 60, clock time: Int64 = 1000,
        expected: String? = "example-mac", at now: ContinuousClock.Instant? = nil
    ) -> Bool {
        var clock = MacClock()
        clock.heard(time, at: now ?? start)
        let text = ApprovalVectors.plain.request
            .replacingOccurrences(of: ApprovalVectors.id + "\",\"nonce", with: id(digit) + "\",\"nonce")
            .replacingOccurrences(of: #""expires":1060"#, with: #""expires":\#(1000 + seconds)"#)
        return queue.add(
            id: id(digit), bytes: Data((text + "\n").utf8), from: host ?? mac, name: "Mac", expected: expected, clock: clock,
            now: now ?? start)
    }

    private func queue(_ count: Int) -> ApprovalQueue {
        var queue = ApprovalQueue()
        for digit in 0..<count { add(digit, to: &queue) }
        #expect(queue.items.count == count)
        return queue
    }

    private func order(_ queue: ApprovalQueue) -> String { queue.items.map { String($0.id.request.last!) }.joined() }

    // MARK: Time

    @Test func goesByTheMacsClock() throws {
        let item = try #require(queue(1).current)
        #expect(item.secondsLeft(at: start) == 59)
        #expect(!item.hasExpired(at: start + .seconds(58)))
        #expect(item.hasExpired(at: start + .seconds(59)))
        #expect(item.secondsLeft(at: start + .seconds(500)) == 0)
        // Written before this Mac's clock reads now: over on arrival.
        var late = ApprovalQueue()
        add(0, to: &late, clock: 1060)
        #expect(try #require(late.current).hasExpired(at: start))
        #expect(MacClock().deadline(for: 1030, now: start, today: Date(timeIntervalSince1970: 1000)) == start + .seconds(29))
        #expect(MacClock().deadline(for: .max, now: start, today: .now) == start + .seconds(86_399))
    }

    /// Each says itself how long it waits.
    @Test func takesTheTimeFromTheRequest() throws {
        for seconds in [10, 60, 120, 300] {
            var queue = ApprovalQueue()
            add(0, to: &queue, for: seconds)
            #expect(queue.current?.secondsLeft(at: start) == seconds - 1)
        }
    }

    // MARK: Order

    @Test func listsTheSoonestToEndFirstAndKeepsTheOpenOne() throws {
        var queue = ApprovalQueue()
        add(1, to: &queue, for: 100)
        add(2, to: &queue, for: 120)
        add(3, to: &queue, from: other, for: 30)
        #expect(order(queue) == "312")
        #expect(queue.current?.id == key(1), "a new one never takes its place")
        #expect(queue.place(at: start)! == (2, 3))
        queue.open(key(2))
        #expect(queue.current?.id == key(2))
        #expect(queue.place(at: start)! == (3, 3))
        #expect(queue.place(at: start + .seconds(30))! == (2, 2), "one ended")
        queue.open(.init(host: UUID(), request: id(1)))
        #expect(queue.current?.id == key(2), "there is no such request")
    }

    @Test func goesOnToTheNextThatWaits() throws {
        var queue = ApprovalQueue()
        add(1, to: &queue, for: 120)
        add(2, to: &queue, for: 20)
        add(3, to: &queue, from: other, for: 90)
        queue.finish(key(1), now: start + .seconds(5))
        #expect(queue.current?.id == key(2))
        let isBack = add(1, to: &queue, for: 120, at: start + .seconds(5))
        #expect(!isBack, "it was answered, and a new watch brings it again")
        queue.finish(key(2), now: start + .seconds(5))
        #expect(queue.current?.id == key(3, on: other))
        queue.finish(key(3, on: other), now: start + .seconds(5))
        #expect(queue.current == nil && queue.items.isEmpty)

        // Those that ended while another was read never come up.
        add(4, to: &queue, for: 120)
        add(5, to: &queue, for: 20)
        add(6, to: &queue, for: 110)
        queue.finish(key(4), now: start + .seconds(50))
        #expect(queue.current?.id == key(6) && order(queue) == "6")
    }

    @Test func holdsWhatCannotBeApproved() throws {
        var relayed = ApprovalQueue()
        add(0, to: &relayed, expected: "other")
        #expect(relayed.current?.content == .failure(.otherHost(named: "example-mac", expected: "other")))
        var broken = ApprovalQueue()
        broken.add(id: id(0), bytes: Data("{}\n".utf8), from: mac, name: "Mac", expected: nil, clock: MacClock(), now: start)
        #expect(broken.current?.content == .failure(.malformed("it has no version")))
        #expect(broken.current?.secondsLeft(at: start) == 120, "it does not say when it ends")
    }

    @Test func holdsEightOfEachMac() {
        var full = queue(8)
        add(8, to: &full)
        #expect(full.items.count == 8, "no flood")
        add(8, to: &full, from: other)
        #expect(full.items.count == 9, "another Mac has its own places")
        // The open one stays until it is closed; the others make room.
        let isNew = add(9, to: &full, for: 200, at: start + .seconds(60))
        #expect(isNew && full.items.count == 2 && full.current?.id == key(0))
    }

    /// Each frees its place as it goes, and would come up without end.
    @Test func takesNoFloodOfOnesThatComeAndGo() {
        var queue = queue(1)
        var taken = 0
        func id(_ number: Int) -> String { String(format: "%032x", number + 1) }
        for number in 0..<100 {
            let isNew = queue.add(id: id(number), bytes: Data(), from: mac, name: "Mac", expected: nil, clock: MacClock(), now: start)
            if isNew { taken += 1 }
            _ = queue.withdraw(.init(host: mac, request: id(number)), now: start)
        }
        #expect(taken == 19 && queue.items.count == 1)
        let again = queue.add(id: id(0), bytes: Data(), from: mac, name: "Mac", expected: nil, clock: MacClock(), now: start)
        #expect(again, "a new watch brings it once more")
        let elsewhere = add(1, to: &queue, from: other)
        #expect(elsewhere, "another Mac has its own")
        let later = queue.add(id: id(50), bytes: Data(), from: mac, name: "Mac", expected: nil, clock: MacClock(), now: start + .seconds(60))
        #expect(later)
    }

    @Test func forgetsOneMacAlone() {
        var queue = queue(2)
        add(3, to: &queue, from: other, for: 86_000)
        queue.add(Asker(tool: "x"), about: key(1))
        queue.forget(mac)
        #expect(queue.items.count == 1 && queue.current?.id == key(3, on: other))
        #expect(queue.asker(of: key(1)) == nil)
    }

    // MARK: Gone

    @Test func theOpenOneStaysUntilItIsClosed() {
        var queue = queue(3)
        let asked = queue.withdraw(key(0))
        #expect(!asked && queue.step(of: key(0)) == .withdrawn && queue.current?.id == key(0))
        #expect(queue.place(at: start) == nil && queue.waiting(at: start).count == 2)
        queue.finish(key(0), now: start)
        #expect(queue.current?.id == key(1) && queue.step(of: key(1)) == .deciding)
    }

    @Test func oneThatExpiredStaysExpired() {
        var queue = queue(1)
        _ = queue.withdraw(key(0), now: start + .seconds(60))
        #expect(queue.step(of: key(0)) == .deciding && queue.current?.id == key(0))
    }

    @Test func anotherOneGoesUnseen() {
        var queue = queue(3)
        let asked = queue.withdraw(key(1))
        #expect(!asked)
        #expect(order(queue) == "02" && queue.current?.id == key(0) && queue.step(of: key(0)) == .deciding)
        _ = queue.withdraw(key(9))
        _ = queue.withdraw(key(0, on: other))
        #expect(order(queue) == "02" && queue.step(of: key(0)) == .deciding, "nobody knows these")
    }

    @Test func takesTheQuestionForAFaceBack() {
        var queue = queue(1)
        queue.set(.asking, for: key(0))
        let asked = queue.withdraw(key(0))
        #expect(asked)
        #expect(queue.step(of: key(0)) == .withdrawn && queue.outcome(of: key(0)) == .noneSent)
    }

    /// The Mac also says it of a request that this very answer ended.
    @Test(arguments: [true, false])
    func anAnswerOnItsWayKeepsItsOwnResult(approves: Bool) {
        var queue = queue(1)
        queue.set(.sending, for: key(0))
        if approves { queue.approvalLeft(key(0)) }
        var asked = queue.withdraw(key(0))
        #expect(!asked && queue.step(of: key(0)) == .sending)
        #expect(queue.outcome(of: key(0)) == (approves ? .unconfirmed : .noneSent))

        var sent = queue
        sent.set(.sent(approved: approves), for: key(0))
        asked = sent.withdraw(key(0))
        #expect(!asked && sent.step(of: key(0)) == .sent(approved: approves))

        var unsure = queue
        unsure.set(.failed("not confirmed", final: true), for: key(0))
        #expect(unsure.step(of: key(0)) == .failed("not confirmed", final: true))
        asked = unsure.withdraw(key(0))
        #expect(!asked && unsure.step(of: key(0)) == .failed("not confirmed", final: true))

        // It never left, and nobody is there to send it to again.
        if approves { queue.approvalFailed(key(0), refusedByMac: false) }
        queue.set(.failed("no connection", final: false), for: key(0))
        #expect(queue.step(of: key(0)) == .withdrawn && queue.outcome(of: key(0)) == .noneSent)
    }

    /// The connection broke while an approval was on its way, and the next watch
    /// brings the request again.
    @Test func remembersAnApprovalThatWasNotConfirmed() {
        var queue = queue(1)
        queue.approvalLeft(key(0))
        queue.forget(mac)
        let isBack = add(0, to: &queue)
        #expect(isBack && queue.step(of: key(0)) == .deciding)
        queue.approvalLeft(key(0))
        queue.approvalFailed(key(0), refusedByMac: true)
        _ = queue.withdraw(key(0))
        #expect(queue.step(of: key(0)) == .withdrawn && queue.outcome(of: key(0)) == .unconfirmed, "the first one may have counted")
    }

    /// It left this device, so "nothing was approved" is not this app's to say.
    @Test func tellsARefusalFromNothingSent() {
        var queue = queue(1)
        queue.approvalLeft(key(0))
        queue.approvalFailed(key(0), refusedByMac: true)
        #expect(queue.outcome(of: key(0)) == .refused)
    }

    // MARK: Who asks

    @Test func knowsWhoAsksWhicheverComesFirst() {
        var queue = ApprovalQueue()
        let hub = Asker(tool: "Claude Code", session: "hub", pane: "1:0.0")
        queue.add(hub, about: key(0))
        add(0, to: &queue)
        #expect(queue.asker(of: key(0)) == hub)
        queue.add(Asker(tool: "Approved by Fleet"), about: key(0))
        #expect(queue.asker(of: key(0)) == hub, "it does not change under the eye")
        add(1, to: &queue)
        #expect(queue.asker(of: key(1)) == nil)
        queue.add(Asker(), about: key(1))
        #expect(queue.asker(of: key(1)) == nil)
        queue.add(hub, about: key(1))
        #expect(queue.asker(of: key(1)) == hub)
        queue.finish(key(0), now: start)
        #expect(queue.asker(of: key(0)) == nil)
    }

    @Test func keepsNoEndlessListOfStrangers() {
        var queue = queue(1)
        queue.add(Asker(tool: "mine"), about: key(0))
        for number in 0..<500 { queue.add(Asker(tool: "\(number)"), about: .init(host: mac, request: "\(number)")) }
        #expect(queue.asker(of: key(0))?.tool == "mine")
        queue.add(Asker(tool: "theirs"), about: key(0, on: other))
        for number in 0..<500 { queue.add(Asker(tool: "\(number)"), about: .init(host: mac, request: "\(number)")) }
        #expect(queue.asker(of: key(0, on: other))?.tool == "theirs", "one Mac says nothing about another's")
        #expect((0..<500).count { queue.asker(of: .init(host: mac, request: "\($0)")) != nil } < 32)
    }
}

@Suite struct ListeningPaceTests {
    /// sshd takes up to a minute to see that the last watch has nobody behind it.
    @Test func asksOftenForItsOwnOldPlace() {
        var pace = ListeningPace()
        var pauses = [pace.next(after: HostClient.WatchFailure.elsewhere, hasKey: true)]
        #expect(!pace.isTaken, "nothing to tell the user yet")
        for _ in 2...13 { pauses.append(pace.next(after: HostClient.WatchFailure.elsewhere, hasKey: true)) }
        #expect(pace.isTaken)
        #expect(pauses == ([3] + Array(repeating: 5, count: 11) + [20]).map { .seconds($0) })
    }

    @Test func isBackSoonAfterTheNetwork() {
        var pace = ListeningPace()
        let withKey = (0..<6).map { _ in pace.next(after: SSHFailure.closed, hasKey: true) }
        #expect(withKey == [5, 10, 10, 10, 10, 10].map { .seconds($0) })
        pace = ListeningPace()
        let without = (0..<6).map { _ in pace.next(after: SSHFailure.closed, hasKey: false) }
        #expect(without == [5, 10, 20, 40, 60, 60].map { .seconds($0) })
    }

    @Test func leavesAMacAloneThatDoesNotOfferIt() {
        for failure in [HostClient.WatchFailure.turnedOff, .notOffered] {
            var pace = ListeningPace()
            let pause = pace.next(after: failure, hasKey: true)
            #expect(pause == .seconds(60))
        }
    }
}
