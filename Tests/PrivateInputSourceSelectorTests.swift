import Combine
import CoreFoundation
import XCTest
@testable import Input_Source_Pro

final class PrivateInputSourceSelectorTests: XCTestCase {
    private typealias Selector = PrivateInputSourceSelector

    func testCancelledRequestNeverSends() {
        let request = makeRequest()
        request.cancel()
        assertFailure(request.perform(focusPID: { 100 }, now: { 0 }, connect: { .success($0) }) { _, _, _ in
            XCTFail("Cancelled request sent an activation")
            return .success(())
        }, .cancelled)
    }

    func testFocusChangeBeforeSendDoesNotRetargetAnotherApp() {
        assertFailure(makeRequest().perform(focusPID: { 200 }, now: { 0 }, connect: { .success($0) }) { _, _, _ in
            XCTFail("Request followed focus into another app")
            return .success(())
        }, .focusChanged)
    }

    func testFocusChangeDuringSendDoesNotRetryOrReportSuccess() {
        var pid: pid_t = 100
        var sends = 0
        let result = makeRequest().perform(focusPID: { pid }, now: { 0 }, connect: { .success($0) }) { targetPID, _, _ in
            XCTAssertEqual(targetPID, 100)
            sends += 1
            pid = 200
            return .success(())
        }
        assertFailure(result, .focusChanged)
        XCTAssertEqual(sends, 1)
    }

    func testCancellationDuringSendDiscardsSuccessfulReply() {
        let request = makeRequest()
        assertFailure(request.perform(focusPID: { 100 }, now: { 0 }, connect: { .success($0) }) { _, _, _ in
            request.cancel()
            return .success(())
        }, .cancelled)
    }

    func testQueueDelayCountsAgainstDeadline() {
        assertFailure(makeRequest().perform(focusPID: { 100 }, now: { 1 }, connect: { .success($0) }) { _, _, _ in
            XCTFail("Expired request sent an activation")
            return .success(())
        }, .timedOut)
    }

    func testSendReceivesOnlyRemainingBudget() throws {
        let result = makeRequest().perform(focusPID: { 100 }, now: { 0.2 }, connect: { .success($0) }) { pid, data, timeout in
            XCTAssertEqual(data, Data([1, 2, 3]))
            XCTAssertEqual(pid, 100)
            XCTAssertEqual(timeout, 0.1, accuracy: 0.0001)
            return .success(())
        }
        try result.get()
    }

    func testLateReplyIsNotReportedAsSuccess() {
        var now = 0.0
        assertFailure(makeRequest().perform(focusPID: { 100 }, now: { now }, connect: { .success($0) }) { _, _, _ in
            now = 0.4
            return .success(())
        }, .timedOut)
    }

    func testReplyIsRevalidatedAfterMainQueueDelay() throws {
        let request = makeRequest()
        try request.perform(focusPID: { 100 }, now: { 0.1 }, connect: { .success($0) }) { _, _, _ in
            .success(())
        }.get()

        XCTAssertEqual(request.validationFailure(focusPID: { 100 }, now: { 0.4 }), .timedOut)
        XCTAssertEqual(request.validationFailure(focusPID: { 200 }, now: { 0.2 }), .focusChanged)
        request.cancel()
        XCTAssertEqual(request.validationFailure(focusPID: { 100 }, now: { 0.2 }), .cancelled)
    }

    func testReceiveTimeoutBeforeDeadlineDoesNotAllowASecondSelection() {
        var now = 0.0
        let result = makeRequest().perform(focusPID: { 100 }, now: { now }, connect: { .success($0) }) { _, _, _ in
            now = 0.25
            return .failure(.transport(kCFMessagePortReceiveTimeout))
        }
        guard case let .failure(error) = result else { return XCTFail("Expected a receive timeout") }
        XCTAssertEqual(error, .transport(kCFMessagePortReceiveTimeout))
        XCTAssertFalse(error.allowsTISFallback)
    }

    func testUndeliveredRequestStillAllowsFallback() {
        XCTAssertTrue(Selector.Failure.transport(kCFMessagePortSendTimeout).allowsTISFallback)
        XCTAssertTrue(Selector.Failure.noPort.allowsTISFallback)
    }

    func testTransportFailureIsPreservedWithoutRetry() {
        var sends = 0
        assertFailure(makeRequest().perform(focusPID: { 100 }, now: { 0 }, connect: { .success($0) }) { _, _, _ in
            sends += 1
            return .failure(.transport(-2))
        }, .transport(-2))
        XCTAssertEqual(sends, 1)
    }

    func testCancellationDuringPortLookupPreventsSending() {
        let request = makeRequest()
        let result = request.perform(focusPID: { 100 }, now: { 0 }, connect: { pid in
            request.cancel()
            return .success(pid)
        }) { _, _, _ in
            XCTFail("Sent an activation after cancellation during port lookup")
            return .success(())
        }
        assertFailure(result, .cancelled)
    }

    func testFocusChangeDuringPortLookupPreventsSending() {
        var focus: pid_t = 100
        let result = makeRequest().perform(focusPID: { focus }, now: { 0 }, connect: { pid in
            focus = 200
            return .success(pid)
        }) { _, _, _ in
            XCTFail("Sent an activation after focus moved during port lookup")
            return .success(())
        }
        assertFailure(result, .focusChanged)
    }

    func testDeadlineExpiryDuringPortLookupPreventsSending() {
        var now = 0.0
        let result = makeRequest().perform(focusPID: { 100 }, now: { now }, connect: { pid in
            now = 0.4
            return .success(pid)
        }) { _, _, _ in
            XCTFail("Sent an activation after the deadline expired during port lookup")
            return .success(())
        }
        assertFailure(result, .timedOut)
    }

    func testPortLookupTimeIsDeductedFromSendBudget() throws {
        var now = 0.0
        let result = makeRequest().perform(focusPID: { 100 }, now: { now }, connect: { pid in
            XCTAssertEqual(pid, 100)
            now = 0.2
            return .success("connected port")
        }) { port, _, timeout in
            XCTAssertEqual(port, "connected port")
            XCTAssertEqual(timeout, 0.1, accuracy: 0.0001)
            return .success(())
        }
        try result.get()
    }

    func testMissingPortDoesNotSend() {
        let result = makeRequest().perform(
            focusPID: { 100 }, now: { 0 }, connect: { _ -> Result<Int, Selector.Failure> in .failure(.noPort) }
        ) { _, _, _ in
            XCTFail("Sent an activation without a port")
            return .success(())
        }
        assertFailure(result, .noPort)
    }

    func testReplyRequiresAnExplicitZeroTSMStatus() throws {
        try Selector.parseReply(reply(status: 0)).get()
        assertFailure(Selector.parseReply(try reply(status: -50)), .rejected(-50))
        assertFailure(Selector.parseReply(nil), .invalidReply)
        assertFailure(Selector.parseReply(Data("invalid".utf8)), .invalidReply)
        for invalid: Any in [false, "0", 0.5, Int64(Int32.max) + 1] {
            assertFailure(Selector.parseReply(try reply(status: invalid)), .invalidReply)
        }
        let missingStatus = try PropertyListSerialization.data(fromPropertyList: [:], format: .xml, options: 0)
        assertFailure(Selector.parseReply(missingStatus), .invalidReply)
    }

    @MainActor
    func testBackupRoundTripsAllThreeStrategiesWithoutChangingTheDefault() throws {
        XCTAssertEqual(CJKVFixStrategy.defaultStrategy, .previousInputSourceShortcut)
        for value in ["previousInputSourceShortcut", "temporaryInputWindow", "directActivation"] {
            let data = try JSONSerialization.data(withJSONObject: ["cJKVFixStrategy": value])
            let backup = try JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
            XCTAssertEqual(backup.cJKVFixStrategy?.rawValue, value)
            let encoded = try JSONEncoder().encode(backup)
            let restored = try JSONDecoder().decode(SettingsBackupPreferences.self, from: encoded)
            XCTAssertEqual(restored.cJKVFixStrategy?.rawValue, value)
        }
        let olderBackup = try JSONDecoder().decode(SettingsBackupPreferences.self, from: Data("{}".utf8))
        XCTAssertNil(olderBackup.cJKVFixStrategy)
    }

    @MainActor
    func testNewSelectionWaitsForPrivateReplyAndOnlyLatestRequestRuns() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let first = makeRequest()
        queue.begin(first, target: "CH", current: "EN", origin: .automatic)
        var selected: [String] = []
        queue.enqueue(target: "JP", current: "EN") { selected.append("JP") }
        queue.enqueue(target: "EN", current: "EN") { selected.append("EN") }
        XCTAssertTrue(selected.isEmpty)
        let next = queue.release(first, current: "CH")
        XCTAssertFalse(queue.isBusy)
        next?()
        XCTAssertEqual(selected, ["EN"])
        XCTAssertNil(queue.release(first, current: "EN"))
    }

    @MainActor
    func testCancelledWaitingSelectionDoesNotRunAfterReply() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let first = makeRequest()
        queue.begin(first, target: "CH", current: "EN", origin: .automatic)
        queue.enqueue(target: "JP", current: "EN") { XCTFail("Cancelled waiting selection ran") }
        XCTAssertFalse(queue.hasSupersededSelection)
        queue.discardPending()
        XCTAssertTrue(queue.isBusy)
        XCTAssertTrue(queue.hasSupersededSelection)
        XCTAssertNil(queue.release(first, current: "EN", fallback: { XCTFail("Cancelled fallback ran") }))
        XCTAssertFalse(queue.isBusy)
        XCTAssertFalse(queue.hasSupersededSelection)
    }

    @MainActor
    func testOldReplyCannotReleaseAnotherInFlightSelection() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let first = makeRequest()
        queue.begin(first, target: "CH", current: "EN", origin: .automatic)
        XCTAssertNil(queue.release(first, current: "CH"))
        let second = makeRequest()
        queue.begin(second, target: "JP", current: "CH", origin: .automatic)
        var selected = false
        queue.enqueue(target: "EN", current: "CH") { selected = true }
        XCTAssertNil(queue.release(first, current: "CH"))
        XCTAssertTrue(queue.isBusy)
        queue.release(second, current: "JP")?()
        XCTAssertTrue(selected)
    }

    @MainActor
    func testInvalidatedReplyDoesNotFallBackOnSourceMismatch() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = makeRequest()
        queue.begin(request, target: "CH", current: "EN", origin: .automatic)
        XCTAssertNil(queue.finish(
            request, current: "EN", result: nil, waitForDelivery: { XCTFail("Unexpected wait") }, fallback: unexpectedFallback
        ))
        XCTAssertFalse(queue.isBusy)
    }

    private func unexpectedFallback(_: String) {
        XCTFail("Unexpected fallback")
    }

    private func makeRequest() -> Selector.Request {
        Selector.Request(pid: 100, data: Data([1, 2, 3]), deadline: 0.3)
    }

    private func reply(status: Any) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["tsmInputModeReplyToServerErrorKey": status], format: .xml, options: 0
        )
    }

    private func assertFailure(
        _ result: Result<Void, Selector.Failure>,
        _ expected: Selector.Failure,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .failure(error) = result else {
            return XCTFail("Expected \(expected), got success", file: file, line: line)
        }
        XCTAssertEqual(error, expected, file: file, line: line)
    }
}

@MainActor
final class PrivateSelectionReconciliationTests: XCTestCase {
    func testAlreadyMatchingTabReplacesOlderQueuedSelectionInSameProcess() {
        let harness = Harness(cache: ["B": "JP", "C": "EN"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actions.send(.appChanged("B"))
        harness.actions.send(.appChanged("C"))

        harness.receivePrivateActivation()
        XCTAssertEqual(harness.state.inputSource, "EN")
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "EN")
        XCTAssertEqual(harness.activated, ["CH", "EN"])
        XCTAssertEqual(harness.cache["C"], "EN")
    }

    func testSupersededActivationDoesNotOverwriteQueuedTabsRememberedSource() {
        let harness = Harness(cache: ["B": "JP", "C": "FR"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actions.send(.appChanged("B"))
        harness.observe()
        XCTAssertEqual(harness.cache["B"], "JP")

        harness.receivePrivateActivation()
        XCTAssertEqual(harness.cache["B"], "JP")
        XCTAssertEqual(harness.state.inputSource, "JP")
        harness.actions.send(.appChanged("C"))
        harness.finishPrivateActivation(result: nil)
        harness.observe()
        harness.actions.send(.appChanged("B"))

        XCTAssertEqual(harness.actual, "JP")
        XCTAssertEqual(harness.cache["B"], "JP")
        XCTAssertEqual(harness.activated, ["CH", "FR", "JP"])
    }

    func testTabWithoutRuleAlsoInvalidatesQueuedSelection() {
        let harness = Harness(cache: ["B": "JP"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actions.send(.appChanged("B"))
        harness.actions.send(.appChanged("C"))
        harness.receivePrivateActivation()
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "EN")
        XCTAssertEqual(harness.cache["C"], "EN")
        XCTAssertEqual(harness.activated, ["CH", "EN"])
    }

    func testExternalSourceReplacesQueuedSelectionAndSurvivesOldActivation() {
        let harness = Harness(cache: ["B": "JP"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actions.send(.appChanged("B"))
        harness.actual = "FR"
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.cache["B"], "FR")

        harness.receivePrivateActivation()
        XCTAssertEqual(harness.state.inputSource, "FR")
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "FR")
        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.cache["B"], "FR")
        XCTAssertEqual(harness.activated, ["CH", "FR"])
    }

    func testExternalSourceSupersedesActiveSelectionWithoutQueuedRequest() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actual = "FR"
        harness.observe()
        harness.receivePrivateActivation()
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "FR")
        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.cache["A"], "FR")
    }

    func testExternalSwitchBackToOriginalSourceSupersedesEarlierExternalChoice() {
        let harness = Harness(cache: ["B": "JP"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actions.send(.appChanged("B"))
        harness.actual = "FR"
        harness.observe()
        harness.actual = "EN"
        harness.observe()
        XCTAssertEqual(harness.state.inputSource, "EN")

        harness.receivePrivateActivation()
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "EN")
        XCTAssertEqual(harness.cache["B"], "EN")
        XCTAssertEqual(harness.activated, ["CH", "EN"])
    }

    func testSourcePresentBeforeNewRequestDoesNotSupersedeThatRequest() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actual = "FR"
        harness.actions.send(.switchInputSourceByShortcut("JP"))
        harness.observe()
        XCTAssertEqual(harness.state.inputSource, "JP")

        harness.receivePrivateActivation()
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "JP")
        XCTAssertEqual(harness.cache["A"], "JP")
        XCTAssertEqual(harness.activated, ["CH", "JP"])
    }

    func testTimedOutActivationReconcilesActualSourceAfterCompletion() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.observe()
        XCTAssertEqual(harness.state.inputSource, "CH")
        harness.finishPrivateActivation(result: nil)
        harness.observe()

        XCTAssertEqual(harness.actual, "EN")
        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["A"], "EN")
    }

    func testReceiveTimeoutPreservesSourceQueuedForAnAlreadyMatchingTabOrTabWithoutRule() {
        for cache in [["B": "JP"], [:]] {
            let harness = Harness(cache: cache, privateSources: ["CH", "JP"])
            harness.actual = "JP"
            harness.observe()
            harness.actions.send(.switchInputSourceByShortcut("CH"))
            harness.actions.send(.appChanged("B"))
            harness.receivePrivateActivation()
            harness.finishPrivateActivation(result: nil)

            XCTAssertEqual(harness.privateRequests, ["CH", "JP"])
            XCTAssertEqual(harness.actual, "CH")
            XCTAssertEqual(harness.cache["B"], "JP")
            harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
            harness.reachDeliveryDeadline()
            harness.observe()

            XCTAssertEqual(harness.state.inputSource, "CH")
            XCTAssertEqual(harness.cache["B"], "JP", "Initial cache \(cache)")
        }
    }

    func testReceiveTimeoutPreservesRememberedSourceWhenNotificationArrivesInAnotherTab() {
        let harness = Harness(cache: ["B": "CH", "C": "EN"])
        harness.actions.send(.appChanged("B"))
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["B"], "CH")
        XCTAssertTrue(harness.activated.isEmpty)

        harness.actual = "CH"
        harness.actions.send(.appChanged("C"))
        harness.reachDeliveryDeadline()
        harness.observe()
        XCTAssertEqual(harness.activated, ["EN"])

        harness.actions.send(.appChanged("B"))
        harness.observe()
        XCTAssertEqual(harness.state.inputSource, "CH")
    }

    func testReceiveTimeoutStillCachesANewManualSource() {
        let harness = Harness(cache: ["B": "CH"])
        harness.actions.send(.appChanged("B"))
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        harness.actual = "FR"
        harness.observe()
        harness.reachDeliveryDeadline()

        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.cache["B"], "FR")
        XCTAssertTrue(harness.activated.isEmpty)
    }

    func testReceiveTimeoutProtectsTheNextTabsSourceWhenActivationArrivesAfterTheTabSwitch() {
        for target in ["EN", "JP"] {
            let harness = afterCHReceiveTimeout(cache: ["B": target])
            harness.actions.send(.appChanged("B"))
            harness.receivePrivateActivation()
            XCTAssertEqual(harness.state.inputSource, target)
            XCTAssertEqual(harness.cache["B"], target)

            harness.reachDeliveryDeadline()
            if target == "JP" {
                harness.receivePrivateActivation()
                harness.finishPrivateActivation()
            }
            harness.observe()

            XCTAssertEqual(harness.actual, target)
            XCTAssertEqual(harness.cache["B"], target)
            XCTAssertEqual(harness.activated, ["CH", target])
        }
    }

    func testReceiveTimeoutKeepsOnlyTheLatestTerminalRequest() {
        let harness = afterCHReceiveTimeout()
        harness.actions.send(.terminalSelection("JP"))
        harness.actions.send(.terminalSelection("EN"))
        harness.actual = "CH"
        harness.reachDeliveryDeadline()
        harness.observe()

        XCTAssertEqual(harness.privateRequests, ["CH"])
        XCTAssertEqual(harness.cache["A"], "EN")
        XCTAssertEqual(harness.activated, ["EN"])
    }

    func testReceiveTimeoutHonorsManualChoiceAfterTheOriginalDeadline() {
        for pollFirst in [true, false] {
            let harness = afterCHReceiveTimeout()
            harness.actions.send(.switchInputSourceByShortcut("JP"))
            harness.reachDeliveryDeadline()
            XCTAssertEqual(harness.privateRequests, ["CH", "JP"])
            harness.now = 0.4
            harness.actual = "CH"
            if pollFirst { harness.observe() }
            harness.finishPrivateActivation(result: .failure(.rejected(-50)))
            harness.observe()

            XCTAssertEqual(harness.actual, "CH")
            XCTAssertEqual(harness.cache["A"], "CH")
            XCTAssertFalse(harness.activated.contains("JP"))
        }
    }

    func testReceiveTimeoutDoesNotReapplyAfterFocusOrSourceChanges() {
        for (pid, source) in [(pid_t(200), "EN"), (pid_t(100), "FR")] {
            let harness = afterCHReceiveTimeout()
            harness.actions.send(.switchInputSourceByShortcut("JP"))
            harness.focusPID = pid
            harness.actual = source
            harness.reachDeliveryDeadline()
            harness.observe()

            XCTAssertEqual(harness.privateRequests, ["CH"])
            XCTAssertEqual(harness.state.inputSource, source)
            XCTAssertTrue(harness.activated.isEmpty)
        }
    }

    private func afterCHReceiveTimeout(cache: [String: String] = [:]) -> Harness {
        let harness = Harness(cache: cache, privateSources: ["CH", "JP"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.now = 0.25
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        return harness
    }

    func testLateActivationBeforeFirstPollAllowsManualReturnToOriginalSource() {
        let harness = Harness(cache: ["B": "CH"])
        harness.actions.send(.appChanged("B"))
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        harness.receivePrivateActivation()
        XCTAssertEqual(harness.state.inputSource, "CH")

        harness.actual = "EN"
        harness.observe()
        harness.reachDeliveryDeadline()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["B"], "EN")
        XCTAssertEqual(harness.activated, ["CH"])
    }

    func testReceiveTimeoutPreservesTerminalRestoreButRollsBackQueuedShortcut() {
        let harness = Harness(privateSources: ["CH", "JP"])
        harness.actions.send(.terminalSelection("CH"))
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["A"], "CH")
        XCTAssertTrue(harness.activated.isEmpty)

        harness.reachDeliveryDeadline()
        harness.actions.send(.terminalSelection("CH"))
        harness.actions.send(.switchInputSourceByShortcut("JP"))
        harness.finishPrivateActivation(result: nil)
        XCTAssertEqual(harness.privateRequests, ["CH", "CH", "JP"])
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        harness.reachDeliveryDeadline()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["A"], "EN")
        XCTAssertTrue(harness.activated.isEmpty)
    }

    func testReceiveTimeoutRollsBackShortcutBeforeLeavingTheTabWithoutAPoll() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        XCTAssertEqual(harness.cache["A"], "CH")
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["A"], "EN")
        harness.actions.send(.appChanged("B"))
        harness.reachDeliveryDeadline()
        harness.actions.send(.appChanged("A"))
        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.privateRequests, ["CH"])
    }

    func testLateShortcutSuccessIsRememberedEvenWhenItsNotificationArrivesInAnotherTab() {
        enum Confirmation: CaseIterable { case tabChange, deadline, afterDeadline }
        for timing in Confirmation.allCases {
            let harness = afterCHReceiveTimeout(cache: ["B": "EN"])
            XCTAssertEqual(harness.cache["A"], "EN")
            if timing == .afterDeadline { harness.reachDeliveryDeadline() }
            harness.actual = "CH"
            if timing == .deadline { harness.reachDeliveryDeadline() }

            harness.actions.send(.appChanged("B"))
            if timing == .tabChange { harness.reachDeliveryDeadline() }
            harness.observe()
            XCTAssertEqual(harness.actual, "EN", "\(timing)")
            XCTAssertEqual(harness.cache["B"], "EN", "\(timing)")
            harness.actions.send(.appChanged("A"))
            XCTAssertEqual(harness.cache["A"], "CH", "\(timing)")
            XCTAssertEqual(harness.state.inputSource, "CH", "\(timing)")
        }
    }

    func testReceiveTimeoutDoesNotSuppressTheOriginalSourceInAnotherTab() {
        let harness = Harness(cache: ["B": "CH", "C": "FR"])
        harness.actions.send(.appChanged("B"))
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortReceiveTimeout)))
        harness.observe()
        harness.actions.send(.appChanged("C"))
        harness.reachDeliveryDeadline()
        XCTAssertEqual(harness.activated, ["FR"])

        harness.actual = "EN"
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["B"], "CH")
        XCTAssertEqual(harness.cache["C"], "EN")
    }

    func testSendTimeoutFallsBackOnce() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.finishPrivateActivation(result: .failure(.transport(kCFMessagePortSendTimeout)))
        harness.observe()

        XCTAssertEqual(harness.activated, ["CH"])
        XCTAssertEqual(harness.state.inputSource, "CH")
        XCTAssertEqual(harness.cache["A"], "CH")
    }

    func testCompletionBeforeNotificationPreservesNewerManualSource() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actual = "FR"
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "FR")
        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.cache["A"], "FR")
        XCTAssertTrue(harness.activated.isEmpty)
    }

    func testCompletionBeforeNotificationDiscardsQueuedSelectionForNewerManualSource() {
        let harness = Harness(cache: ["B": "JP"])
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actions.send(.appChanged("B"))
        harness.actual = "FR"
        harness.finishPrivateActivation(result: nil)
        harness.observe()

        XCTAssertEqual(harness.actual, "FR")
        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.cache["B"], "FR")
        XCTAssertTrue(harness.activated.isEmpty)
    }

    func testCompletionFallsBackWhenTheActualSourceHasNotChanged() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "CH")
        XCTAssertEqual(harness.state.inputSource, "CH")
        XCTAssertEqual(harness.cache["A"], "CH")
        XCTAssertEqual(harness.activated, ["CH"])
    }

    func testNoRuleContextKeepsAlreadyObservedActivation() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.receivePrivateActivation()
        harness.actions.send(.appChanged("B"))
        XCTAssertEqual(harness.state.inputSource, "CH")
        XCTAssertEqual(harness.cache["B"], "CH")
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "CH")
        XCTAssertEqual(harness.cache["B"], "CH")
    }

    func testNoRuleContextSamplesActivationBeforeItsNotification() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actual = "CH"
        harness.actions.send(.appChanged("B"))
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "CH")
        XCTAssertEqual(harness.cache["B"], "CH")
    }

    func testNoRuleContextKeepsExternalChoiceAfterSupersededActivation() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.actual = "FR"
        harness.observe()
        harness.receivePrivateActivation()
        harness.actions.send(.appChanged("B"))
        XCTAssertEqual(harness.state.inputSource, "FR")
        harness.finishPrivateActivation()
        harness.observe()

        XCTAssertEqual(harness.actual, "FR")
        XCTAssertEqual(harness.cache["B"], "FR")
    }

    @MainActor
    private final class Harness {
        typealias Action = SourceReconciliationCore.Action<String, String>
        typealias Snapshot = SourceReconciliationCore.Snapshot<String, String, String>

        let actions = SourceReconciliationCore.SerializedActionRelay<Action>(onFault: { XCTFail("Unexpected fault: \($0)") })
        var actual = "EN"
        var now = 0.0
        var focusPID: pid_t = 100
        var cache: [String: String]
        private(set) var privateRequests: [String] = []
        private(set) var activated: [String] = []
        @Published private(set) var state = Snapshot(appKind: "A", inputSource: "EN", inputSourceChangeReason: "noChanges")

        private let privateSources: Set<String>
        private var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        private var request: PrivateInputSourceSelector.Request?
        private var waiting: PrivateInputSourceSelector.Request?
        private let tokens = PassthroughSubject<Void, Never>()
        private var observations: AnyCancellable?

        init(cache: [String: String] = [:], privateSources: Set<String> = ["CH"]) {
            self.cache = cache
            self.privateSources = privateSources
            SourceReconciliationCore.states(
                actions: actions.publisher,
                initial: state,
                dependencies: { [weak self] in
                    guard let self else { return nil }
                    return SourceReconciliationCore.Dependencies(
                        readActual: { self.readActual() },
                        rule: { context in self.cache[context].map { ($0, "cached") } },
                        select: { source, _, origin in
                            self.select(source, origin: origin)
                            return true
                        },
                        cache: { context, source, _ in
                            guard source != self.queue.status.unconfirmedBaseline else { return }
                            self.cache[context] = source
                        },
                        noChanges: "noChanges", system: "system", shortcut: "shortcut",
                        prepareForContextChange: {
                            let change = self.queue.prepareForContextChange(current: self.actual)
                            self.request?.cancel()
                            return change
                        }
                    )
                },
                sameContext: ==
            )
            .assign(to: &$state)
            observations = SourceReconciliationCore.observations(
                tokens: tokens.merge(with: queue.reconciliationRequested).eraseToAnyPublisher(),
                readActual: { [unowned self] in readActual() },
                observed: { _ in }
            )
            .sink { [weak self] in self?.actions.send(.inputSourceChanged($0)) }
        }

        func observe() {
            tokens.send(())
        }

        func receivePrivateActivation() {
            guard let target = privateRequests.last else { return XCTFail("No private activation requested") }
            activate(target)
            observe()
        }

        func finishPrivateActivation(result: Result<Void, PrivateInputSourceSelector.Failure>? = .success(())) {
            guard let request, let target = privateRequests.last else {
                return XCTFail("No private activation in flight")
            }
            let isValid = request.validationFailure(focusPID: { focusPID }, now: { now }) == nil
            let next = queue.finish(
                request, current: actual, result: isValid ? result : nil, waitForDelivery: { self.waiting = request }
            ) { _ in self.activate(target) }
            self.request = nil
            next?()
        }

        func reachDeliveryDeadline() {
            guard let waiting else { return XCTFail("No delivery pending") }
            now = waiting.deadline
            self.waiting = nil
            let next = queue.release(waiting, current: actual)
            next?()
        }

        private func readActual() -> String {
            if let request, !request.isCancelled, request.deadline <= now || request.pid != focusPID {
                cancelPrivateSelection()
            }
            if queue.isUnexpectedSource(actual) {
                cancelPrivateSelection()
                let source = actual
                let pid = focusPID
                queue.enqueue(target: source, current: source) { [weak self] in
                    guard self?.focusPID == pid, self?.actual != source else { return }
                    self?.activate(source)
                }
            }
            return queue.sourceForReconciliation(actual)
        }

        private func cancelPrivateSelection() {
            queue.discardPending(current: queue.isBusy ? actual : nil)
            request?.cancel()
        }

        private func select(_ source: String, origin: InputSourceSelectionOrigin) {
            cancelPrivateSelection()
            if queue.isBusy {
                let pid = focusPID
                queue.enqueue(target: source, current: actual, origin: origin) { [weak self] in
                    guard self?.focusPID == pid else { return }
                    self?.apply(source, origin: origin)
                }
            } else {
                apply(source, origin: origin)
            }
        }

        private func apply(_ source: String, origin: InputSourceSelectionOrigin) {
            if privateSources.contains(source) {
                let request = PrivateInputSourceSelector.Request(pid: focusPID, data: Data(), deadline: now + 0.3)
                queue.begin(request, target: source, current: actual, origin: origin)
                self.request = request
                privateRequests.append(source)
            } else {
                activate(source)
            }
        }

        private func activate(_ source: String) {
            actual = source
            activated.append(source)
        }
    }
}
