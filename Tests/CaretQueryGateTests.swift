import Combine
import XCTest
@testable import Input_Source_Pro

final class CaretQueryGateTests: XCTestCase {
    private final class Harness {
        var time: TimeInterval = 0
        var helper: Int?
        var positions: [Int?] = []
        var starts: [TimeInterval] = []
        var timers: [(deadline: TimeInterval, timer: PassthroughSubject<Date, Never>)] = []
        var reply: PassthroughSubject<Int, Never>?

        lazy var gate = CaretQueryGate<Int>(
            now: { [unowned self] in time },
            delay: { [unowned self] seconds in
                let timer = PassthroughSubject<Date, Never>()
                timers.append((time + seconds, timer))
                return timer.eraseToAnyPublisher()
            },
            helper: { [unowned self] in helper },
            query: { [unowned self] in
                XCTAssertNil(reply, "An AX lookup is already running")
                starts.append(time)
                let result = PassthroughSubject<Int, Never>()
                reply = result
                return result.eraseToAnyPublisher()
            },
            send: { [unowned self] in positions.append($0) }
        )

        func advance(to end: TimeInterval) {
            while let next = timers.first, next.deadline <= end {
                timers.removeFirst()
                time = next.deadline
                next.timer.send(Date(timeIntervalSince1970: time))
            }
            time = end
        }

        func finish(after duration: TimeInterval) {
            advance(to: time + duration)
            let current = reply
            XCTAssertNotNil(current)
            reply = nil
            current?.send(starts.count)
        }

        func startSlow() {
            gate.receive(.resumed)
            finish(after: 0.125)
        }
    }

    func testAttachmentStartsOneImmediateLookupAndCancelsActivationTimeout() {
        let h = Harness()
        h.gate.receive(.activated)
        h.advance(to: 0.002)
        XCTAssertTrue(h.starts.isEmpty)
        XCTAssertEqual(h.positions, [nil])
        h.gate.receive(.refresh)
        XCTAssertEqual(h.starts, [0.002])
        h.finish(after: 0.002)
        h.advance(to: 1)
        XCTAssertEqual(h.positions, [nil, 1])
        XCTAssertEqual(h.starts, [0.002])
    }

    func testActivationWithHelperDoesNotWaitForOrQueryAccessibility() {
        let h = Harness()
        h.helper = 42
        h.gate.receive(.activated)
        XCTAssertEqual(h.positions, [42])
        h.gate.receive(.refresh)
        h.advance(to: 1)
        XCTAssertTrue(h.starts.isEmpty)
    }

    func testLateAttachmentCatchesUpWithoutOverridingTypingPause() {
        let h = Harness()
        h.gate.receive(.activated)
        h.advance(to: 0.35)
        XCTAssertEqual(h.starts, [TimeInterval(AXWatchRetry.messagingTimeout)])
        h.gate.receive(.refresh)
        h.advance(to: 0.4)
        h.gate.receive(.text)
        h.finish(after: 0.05)
        h.advance(to: 0.699)
        XCTAssertEqual(h.starts.count, 1)
        h.advance(to: 0.701)
        XCTAssertEqual(h.starts.count, 2)
        h.finish(after: 0.002)
        XCTAssertEqual(h.positions, [nil, nil, 2])
    }

    func testFastAppFollowsEveryChangeAndPoll() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.finish(after: 0.002)
        for _ in 0..<4 {
            h.gate.receive(.text)
            h.finish(after: 0.002)
        }
        h.advance(to: 1)
        h.gate.receive(.poll)
        XCTAssertEqual(h.positions, [1, 2, 3, 4, 5])
        XCTAssertEqual(h.starts.count, 6)
        XCTAssertTrue(h.timers.isEmpty)
    }

    func testSlowBurstHidesUntilOneTrailingResult() {
        let h = Harness()
        h.startSlow()
        for time in [0.2, 0.4, 0.6, 0.8, 1] {
            h.advance(to: time)
            h.gate.receive(.text)
        }
        h.advance(to: 1.299)
        XCTAssertEqual(h.starts, [0])
        XCTAssertEqual(h.positions.suffix(1), [nil])
        h.advance(to: 1.301)
        XCTAssertEqual(h.starts, [0, 1.3])
        h.finish(after: 0.1)
        XCTAssertEqual(h.positions.suffix(1), [2])
    }

    func testTriggersDuringLookupProduceOneTrailingLookupWithoutOverlap() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.gate.receive(.text)
        h.gate.receive(.poll)
        h.gate.receive(.text)
        XCTAssertEqual(h.starts, [0])
        h.finish(after: 0.002)
        XCTAssertEqual(h.starts, [0, 0.002])
        h.finish(after: 0.002)
        XCTAssertEqual(h.positions, [2])
    }

    func testFirstSlowReplyUsesQuietTimeSinceLastTrigger() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.advance(to: 0.1)
        h.gate.receive(.text)
        h.finish(after: 0.05)
        h.advance(to: 0.399)
        XCTAssertEqual(h.starts, [0])
        h.advance(to: 0.401)
        XCTAssertEqual(h.starts, [0, 0.4])
        h.finish(after: 0.002)
        h.gate.receive(.text)
        XCTAssertEqual(h.starts.count, 3, "A single outlier must not stick")
    }

    func testSlowThresholdStillAllowsOneSecondPoll() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.finish(after: 0.025)
        h.advance(to: 0.9)
        h.gate.receive(.poll)
        XCTAssertEqual(h.starts, [0])
        h.advance(to: 1)
        h.gate.receive(.poll)
        XCTAssertEqual(h.starts, [0, 1])
    }

    func testPollBacksOffAndCapsAtTenSeconds() {
        let h = Harness()
        h.startSlow()
        for time in [1.0, 2, 2.5] {
            h.advance(to: time)
            h.gate.receive(.poll)
        }
        XCTAssertEqual(h.starts, [0, 2.5])
        h.finish(after: 0.6)
        h.advance(to: 12.499)
        h.gate.receive(.poll)
        XCTAssertEqual(h.starts, [0, 2.5])
        h.advance(to: 12.5)
        h.gate.receive(.poll)
        XCTAssertEqual(h.starts, [0, 2.5, 12.5])
    }

    func testDuePollAndHelperHeartbeatCannotInterruptTyping() {
        let h = Harness()
        h.startSlow()
        h.advance(to: 2.9)
        h.gate.receive(.text)
        h.advance(to: 3)
        h.gate.receive(.poll)
        h.gate.receive(.helper)
        XCTAssertEqual(h.starts, [0])
        h.advance(to: 3.201)
        XCTAssertEqual(h.starts.count, 2)
        h.finish(after: 0.002)
        h.gate.receive(.helper)
        XCTAssertEqual(h.starts.count, 2)
    }

    func testShortcutBypassesTypingDelayOnceAndLeavesOrdinaryUpdatesThrottled() {
        let h = Harness()
        h.startSlow()
        h.advance(to: 0.2)
        h.gate.receive(.text)
        h.gate.receive(.layout)
        h.gate.receive(.helper)
        XCTAssertEqual(h.starts, [0])

        h.gate.receive(.shortcut)
        XCTAssertEqual(h.starts, [0, 0.2])
        h.gate.receive(.layout)
        h.gate.receive(.helper)
        h.gate.receive(.poll)
        h.finish(after: 0.125)
        h.advance(to: 0.6)
        XCTAssertEqual(h.positions, [1, nil, 2])
        XCTAssertEqual(h.starts, [0, 0.2], "The old typing timer must stay cancelled")

        h.gate.receive(.text)
        h.gate.receive(.layout)
        h.gate.receive(.helper)
        h.advance(to: 0.899)
        XCTAssertEqual(h.starts.count, 2)
        h.advance(to: 0.901)
        XCTAssertEqual(h.starts.count, 3)
    }

    func testShortcutSharesAnActiveReadAndUsesAnAvailableHelper() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.gate.receive(.shortcut)
        h.gate.receive(.shortcut)
        h.finish(after: 0.125)
        XCTAssertEqual(h.positions, [1])
        XCTAssertEqual(h.starts, [0], "A current reply can satisfy repeated requests")

        h.helper = 42
        h.gate.receive(.shortcut)
        XCTAssertEqual(h.positions, [1, 42])
        h.gate.receive(.scrolling)
        h.helper = nil
        h.gate.receive(.shortcut)
        XCTAssertEqual(h.positions, [1, 42, nil])
        XCTAssertEqual(h.starts, [0])
    }

    func testChangingFieldHidesTheOldCaretWhileThePreviousPollFinishes() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.finish(after: 0.002)
        h.gate.receive(.poll)
        h.gate.receive(.focus)
        XCTAssertEqual(h.positions, [1, nil])
        XCTAssertEqual(h.starts.count, 2)
        h.finish(after: 0.002)
        XCTAssertEqual(h.positions, [1, nil], "The previous field's reply must not restore its caret")
        XCTAssertEqual(h.starts.count, 3)
        h.finish(after: 0.002)
        XCTAssertEqual(h.positions, [1, nil, 3])
    }

    func testFocusOverridesWaitAndHasPriorityOverPendingText() {
        let h = Harness()
        h.startSlow()
        h.gate.receive(.text)
        h.gate.receive(.focus)
        XCTAssertEqual(h.starts, [0, 0.125])
        h.gate.receive(.text)
        h.gate.receive(.focus)
        h.gate.receive(.text)
        h.finish(after: 0.125)
        XCTAssertEqual(h.starts, [0, 0.125, 0.25])
        h.finish(after: 0.125)
        h.advance(to: 1)
        XCTAssertEqual(h.starts.count, 3)
    }

    func testScrollDiscardsRunningResultAndResumesImmediately() {
        let h = Harness()
        h.startSlow()
        h.gate.receive(.focus)
        h.gate.receive(.scrolling)
        h.gate.receive(.text)
        h.gate.receive(.focus)
        h.finish(after: 0.125)
        XCTAssertEqual(h.positions, [1, nil, nil], "Focus and scrolling both invalidate the old caret")
        h.gate.receive(.resumed)
        XCTAssertEqual(h.starts, [0, 0.125, 0.25])
    }

    func testHelperBypassesWaitAndSupersedesRunningResultWithoutChangingCost() {
        let h = Harness()
        h.startSlow()
        h.gate.receive(.text)
        h.helper = 42
        h.gate.receive(.helper)
        XCTAssertEqual(h.positions, [1, nil, 42])
        h.advance(to: 1)
        XCTAssertEqual(h.starts, [0])
        h.helper = nil
        h.gate.receive(.helper)
        h.helper = 43
        h.gate.receive(.helper)
        h.finish(after: 0.125)
        XCTAssertEqual(h.positions, [1, nil, 42, nil, 43])
        h.helper = nil
        h.gate.receive(.text)
        XCTAssertEqual(h.starts, [0, 1])
    }

    func testPollReplacesStaleHelperPositionInSlowAppWithoutSpacing() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.advance(to: 0.2)
        h.helper = 42
        h.gate.receive(.helper)
        h.finish(after: 0.31)
        h.helper = nil
        h.advance(to: 1)
        h.gate.receive(.poll)
        XCTAssertEqual(h.starts, [0, 1])
        h.finish(after: 0.002)
        XCTAssertEqual(h.positions, [42, nil, 2])
    }

    func testStoppedHelperIsReplacedAtOnceInSlowApp() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.finish(after: 0.35)
        h.helper = 42
        h.gate.receive(.helper)
        h.helper = nil
        h.advance(to: 0.5)
        h.gate.receive(.helper)
        XCTAssertEqual(h.starts, [0, 0.5])
        h.finish(after: 0.35)
        h.gate.receive(.helper)
        XCTAssertEqual(h.starts.count, 2, "Heartbeats without a sample must not look up the caret")
    }

    func testTypingWithoutPausesRecoversFromOneSlowReply() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.finish(after: 0.026)
        for tick in 1...100 {
            h.advance(to: Double(tick) / 10)
            h.gate.receive(.text)
            if tick % 10 == 0 { h.gate.receive(.poll) }
        }
        XCTAssertEqual(h.starts, [0, 10])
        h.finish(after: 0.002)
        XCTAssertEqual(h.positions.last, 2)
        h.advance(to: 10.1)
        h.gate.receive(.text)
        XCTAssertEqual(h.starts, [0, 10, 10.1])
    }

    func testTypingWithoutPausesIsRarelyInterruptedInVerySlowApp() {
        let h = Harness()
        h.gate.receive(.resumed)
        h.finish(after: 0.5)
        for tick in 6...500 {
            h.advance(to: Double(tick) / 10)
            h.gate.receive(.text)
            if tick % 10 == 0 { h.gate.receive(.poll) }
        }
        XCTAssertEqual(h.starts, [0, 50])
    }

    func testCancellationClearsWaitAndIgnoresLateResultWithoutBlockingNextApp() {
        let h = Harness()
        h.startSlow()
        h.gate.receive(.text)
        h.gate.cancel()
        h.advance(to: 1)
        XCTAssertEqual(h.starts, [0])

        let old = Harness()
        old.gate.receive(.resumed)
        old.gate.receive(.text)
        old.gate.cancel()
        let next = Harness()
        next.gate.receive(.resumed)
        XCTAssertEqual(next.starts, [0])
        old.finish(after: 0.5)
        XCTAssertTrue(old.positions.isEmpty)
        XCTAssertEqual(old.starts, [0])
    }
}
