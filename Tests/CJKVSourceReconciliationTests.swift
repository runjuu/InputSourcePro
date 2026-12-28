import Carbon
import Combine
import XCTest
@testable import Input_Source_Pro

@MainActor
final class CJKVSourceReconciliationTests: XCTestCase {
    func testTemporarySourceDoesNotReplaceAppCacheBeforeAnotherSwitchCancelsIt() {
        let harness = Harness(cache: ["A": "EN", "B": "FR"])
        harness.observe()
        harness.actions.send(.switchInputSourceByShortcut("CH"))

        harness.observe()
        XCTAssertEqual(harness.state.inputSource, "CH")
        XCTAssertEqual(harness.cache["A"], "CH")

        harness.actions.send(.appChanged("B"))
        harness.observe()
        harness.actions.send(.appChanged("A"))

        XCTAssertEqual(harness.selected, ["CH", "FR", "CH"])
        XCTAssertEqual(harness.cache["A"], "CH")
        XCTAssertEqual(harness.state.inputSource, "CH")
    }

    func testAppChangeReadsPendingTargetInsteadOfTemporarySource() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))

        harness.actions.send(.appChanged("B"))
        harness.observe()

        XCTAssertEqual(harness.actual, "EN")
        XCTAssertEqual(harness.state.inputSource, "CH")
        XCTAssertEqual(harness.cache["B"], "CH")
        XCTAssertEqual(harness.selected, ["CH"])
    }

    func testFailedReturnReconcilesAfterWorkaroundFinishes() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.observe()

        harness.finishPendingSelection(actual: "EN")
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.state.inputSourceChangeReason, "system")
        XCTAssertEqual(harness.cache["A"], "EN")
    }

    func testCancellationReconcilesActualSourceWithoutWaitingForCompletion() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))
        harness.observe()

        harness.cancelPendingSelection()
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.cache["A"], "EN")
    }

    func testDifferentExternalSourceIsObservedDuringWorkaround() {
        let harness = Harness()
        harness.actions.send(.switchInputSourceByShortcut("CH"))

        harness.actual = "FR"
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "FR")
        XCTAssertEqual(harness.state.inputSourceChangeReason, "system")
        XCTAssertEqual(harness.cache["A"], "FR")
    }

    func testFailedOrdinarySelectionStillReconcilesRepeatedActualSource() {
        let harness = Harness()
        harness.observe()
        harness.failedSource = "FR"

        harness.actions.send(.switchInputSourceByShortcut("FR"))
        harness.observe()

        XCTAssertEqual(harness.state.inputSource, "EN")
        XCTAssertEqual(harness.state.inputSourceChangeReason, "system")
        XCTAssertEqual(harness.cache["A"], "EN")
    }

    func testNextAppReappliesItsRuleWhilePreviousKeyboardIsTemporary() {
        typealias Core = SourceReconciliationCore
        var temporary = InputSourceSwitcher.TemporarySelection<String>()
        let id = temporary.begin(target: "CH", temporary: "EN", pid: 1)
        var actual = "EN"
        XCTAssertEqual(temporary.sourceForReconciliation(actual, focusedPID: 1), "CH")
        var cached: [String] = []
        var selected: [String] = []
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { temporary.sourceForReconciliation(actual, focusedPID: 2) },
            rule: { _ in ("CH", "rule") },
            select: { target, app, _ in
                XCTAssertEqual(app, 2)
                selected.append(target)
                actual = target
                return true
            },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { $0 == 2 ? .current : .otherApp(2) }
        )
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "CH", inputSourceChangeReason: "shortcut")
        // TIS can announce the temporary source before the app observer catches up.
        for _ in 0..<2 {
            let source = temporary.sourceForReconciliation(actual, focusedPID: 2)
            state = Core.reduce(state, .inputSourceChanged(source), deps: deps)
            XCTAssertEqual(state.inputSource, "CH")
            XCTAssertTrue(cached.isEmpty)
        }
        state = Core.reduce(state, .appChanged(2), deps: deps)
        temporary.finish(id)
        state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
        XCTAssertEqual(selected, ["CH"])
        XCTAssertEqual(state.inputSource, "CH")
        XCTAssertEqual(cached, ["CH"])
        state = Core.reduce(state, .inputSourceChanged("FR"), deps: deps)
        XCTAssertEqual(cached, ["CH", "FR"])
    }

    func testFocusDuringWindowHandbackStillBelongsToTheRequestingApp() {
        typealias Focus = InputSourceSwitcher.SwitchFocus
        let own = ProcessInfo.processInfo.processIdentifier
        for previous in [pid_t(1), nil] {
            let restoring = Focus(expectedPID: 1, keyFocus: own, frontmost: own, restoring: true, previousPID: previous)
            XCTAssertEqual(restoring.pid, 1)
            XCTAssertTrue(restoring.canUseFocusWorkarounds)
            let moved = Focus(expectedPID: 1, keyFocus: own, frontmost: 2, restoring: true, previousPID: previous)
            XCTAssertFalse(moved.matchesRequest)
            XCTAssertFalse(moved.canUseFocusWorkarounds)
        }
        let changed = Focus(expectedPID: 1, keyFocus: 2, frontmost: 2)
        XCTAssertFalse(changed.matchesRequest)
        XCTAssertFalse(changed.canUseFocusWorkarounds)
        XCTAssertFalse(Focus(expectedPID: 1, keyFocus: 2, frontmost: 1).canUseFocusWorkarounds)
        XCTAssertTrue(Focus(expectedPID: 1, keyFocus: nil, frontmost: 1).canUseFocusWorkarounds)
        XCTAssertFalse(Focus(expectedPID: 1, keyFocus: nil, frontmost: nil).canUseFocusWorkarounds)
    }

    func testTemporaryWindowRequiresTheOriginalAppToStillOwnKeyboardFocus() {
        func allowed(_ key: pid_t?, _ front: pid_t?) -> Bool {
            InputSourceSwitcher.SwitchFocus(expectedPID: 1, keyFocus: key, frontmost: front).canUseFocusWorkarounds
        }
        XCTAssertTrue(allowed(1, 1))
        XCTAssertTrue(allowed(nil, 1))
        XCTAssertFalse(allowed(2, 1), "A nonactivating panel took focus")
        XCTAssertFalse(allowed(1, 2), "The frontmost app changed")
        XCTAssertFalse(allowed(2, 2))
        XCTAssertFalse(allowed(nil, nil))
    }

    func testShortcutDuringAnAppChangeTargetsTheKeyboardOwner() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
        var actual = "EN"
        var cache: [Int: String] = [:]
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { actual }, rule: { _ in nil },
            select: { target, app, origin in
                XCTAssertEqual(app, 2)
                XCTAssertEqual(origin, .shortcut)
                actual = target
                return true
            },
            cache: { app, source, _ in cache[app] = source },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { $0 == 2 ? .current : .otherApp(2) }
        )
        // A terminal has focus before its first pane probe publishes the app.
        state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
        XCTAssertEqual(state.inputSource, "CH")
        XCTAssertTrue(cache.isEmpty)
        state = Core.reduce(state, .appChanged(2), deps: deps)
        XCTAssertEqual(cache, [2: "CH"])
    }

    func testPanelObservationsDoNotReplaceTheUnderlyingAppChoice() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
        var inPanel = true
        var cached: [String] = []
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { "CH" }, rule: { _ in nil },
            select: { _, _, _ in
                XCTFail()
                return false
            },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { _ in inPanel ? .panel(2) : .current }
        )
        // The macOS menu can change a panel's keyboard without a group press.
        state = Core.reduce(state, .inputSourceChanged("CH"), deps: deps)
        XCTAssertEqual(state.inputSource, "CH")
        inPanel = false
        state = Core.reduce(state, .inputSourceChanged("CH"), deps: deps)
        XCTAssertTrue(cached.isEmpty)
        state = Core.reduce(state, .inputSourceChanged("FR"), deps: deps)
        XCTAssertEqual(cached, ["FR"])
    }

    func testRuleWaitsForKeyboardFocusAndRetriesOnlyAfterHandback() {
        typealias Core = SourceReconciliationCore
        for losesFocusDuringSelection in [false, true] {
            var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
            var focused = losesFocusDuringSelection
            var rejectOnce = losesFocusDuringSelection
            var cached: [String] = []
            var selected: [String] = []
            let deps = Core.Dependencies<Int, String, String>(
                readActual: { "EN" }, rule: { _ in ("CH", "rule") },
                select: { target, app, _ in
                    XCTAssertTrue(focused)
                    XCTAssertEqual(app, 2)
                    if rejectOnce {
                        rejectOnce = false
                        focused = false
                        return false
                    }
                    selected.append(target)
                    return true
                },
                cache: { _, source, _ in cached.append(source) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                keyboardOwner: { _ in focused ? .current : .otherApp(1) }
            )
            state = Core.reduce(state, .appChanged(2), deps: deps)
            state = Core.reduce(state, .inputSourceChanged("EN"), deps: deps)
            XCTAssertEqual(state.inputSource, "EN")
            XCTAssertTrue(cached.isEmpty)
            XCTAssertTrue(selected.isEmpty)
            focused = true
            state = Core.reduce(state, .inputSourceChanged("EN"), deps: deps)
            state = Core.reduce(state, .inputSourceChanged("CH"), deps: deps)
            XCTAssertEqual(state.inputSource, "CH")
            XCTAssertEqual(cached, ["CH"])
            XCTAssertEqual(selected, ["CH"])
        }
    }

    func testRejectedAutomaticSelectionsDoNotChangeTheDisplayOrCache() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
        var rejected: [String] = []
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { "EN" }, rule: { _ in ("CH", "rule") },
            select: { target, _, _ in
                rejected.append(target)
                return false
            },
            cache: { _, _, _ in XCTFail("No selection succeeded") },
            noChanges: "none", system: "system", shortcut: "shortcut"
        )
        state = Core.reduce(state, .appChanged(2), deps: deps)
        XCTAssertEqual(state.appKind, 2)
        XCTAssertEqual(state.inputSource, "EN")
        state = Core.reduce(state, .terminalSelection("FR"), deps: deps)
        XCTAssertEqual(state.inputSource, "EN")
        state = Core.reduce(state, .inputSourceChanged("EN"), deps: deps)
        XCTAssertEqual(rejected, ["CH", "FR"])
    }

    func testManualSourcePreventsAPendingSyntheticReturn() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let id = selection.begin(target: "CH", temporary: "EN")
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "CH")
        XCTAssertEqual(selection.sourceForReconciliation("FR"), "FR")
        XCTAssertFalse(selection.isPending)
        selection.finish(id)
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "EN")
    }

    func testPublishingTheShortcutOwnerKeepsItsSelection() {
        typealias Core = SourceReconciliationCore
        for delayed in [true, false] {
            for hasRule in [true, false] {
                var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
                var actual = "EN"
                var dispatched: [String] = []
                var saved: [Int: String] = [:]
                var cancellations = 0
                let deps = Core.Dependencies<Int, String, String>(
                    readActual: { actual },
                    rule: { _ in hasRule ? ("EN", "rule") : nil },
                    select: { target, app, _ in
                        XCTAssertEqual(app, 2)
                        dispatched.append(target)
                        if !delayed { actual = target }
                        return true
                    },
                    cache: { app, keyboard, _ in saved[app] = keyboard },
                    noChanges: "none", system: "system", shortcut: "shortcut",
                    prepareForContextChange: {
                        cancellations += 1
                        return (delayed, nil)
                    },
                    keyboardOwner: { $0 == 2 ? .current : .otherApp(2) }, sameApplication: ==
                )
                state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
                state = Core.reduce(state, .appChanged(2), deps: deps)
                XCTAssertEqual(cancellations, 0)
                XCTAssertEqual(state.appKind, 2)
                XCTAssertEqual(state.inputSource, "CH")
                XCTAssertEqual(dispatched, ["CH"])
                actual = "CH"
                state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
                XCTAssertEqual(saved, [2: "CH"])
            }
        }
    }

    func testShortcutWaitsForFirstDefinitivePaneEvenAfterGracePeriod() {
        typealias Core = SourceReconciliationCore
        for sameProcess in [false, true] {
            for moved in [false, true] {
                var state = Core.Snapshot<Int, String, String>(appKind: sameProcess ? 20 : 10, inputSource: "EN", inputSourceChangeReason: "system")
                var waiting = true
                var revision: UInt64 = 0
                var actual = "EN"
                var cached: [Int: String] = [:]
                let deps = Core.Dependencies<Int, String, String>(
                    readActual: { actual }, rule: { _ in ("FR", "rule") },
                    select: { target, _, _ in
                        actual = target
                        return true
                    },
                    cache: { app, source, _ in cached[app] = source },
                    noChanges: "none", system: "system", shortcut: "shortcut",
                    keyboardOwner: { $0 == 10 ? .otherApp(20) : .current },
                    sameApplication: { $0 / 10 == $1 / 10 },
                    shortcutContextRevision: { revision },
                    isResolvingContext: { waiting && $0 / 10 == 2 }
                )
                state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
                state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
                XCTAssertTrue(cached.isEmpty)
                state = Core.reduce(state, .appChanged(21), deps: deps)
                state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
                XCTAssertTrue(cached.isEmpty, "Do not cache the provisional keyboard in a generic app rule")
                if moved { revision += 1 }
                waiting = false
                state = Core.reduce(state, .appChanged(22), deps: deps)
                XCTAssertEqual(state.inputSource, moved ? "FR" : "CH")
                XCTAssertEqual(cached, [22: moved ? "FR" : "CH"])
            }
        }
    }

    func testPanelCancellationStillAllowsADeferredAppRule() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<Int, String, String>(appKind: nil, inputSource: "EN", inputSourceChangeReason: "system")
        var focused = 2
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: ProcessInfo.processInfo.systemUptime + 10)
        var cached: [String] = []
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { "EN" }, rule: { _ in ("FR", "rule") },
            select: { target, _, origin in
                if origin == .shortcut { queue.begin(request, target: target, current: "EN", origin: .shortcut) }
                return true
            },
            cache: { _, key, _ in cached.append(key) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { $0 == focused ? .current : .panel(focused) },
            sameApplication: ==, pendingShortcut: { queue.pendingShortcut }
        )
        state = Core.reduce(state, .appChanged(1), deps: deps)
        state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation("EN")), deps: deps)
        focused = 1
        request.cancel()
        queue.discardPending()
        queue.release(request, current: "EN")?()
        state = Core.reduce(state, .inputSourceChanged("EN"), deps: deps)
        XCTAssertEqual(state.inputSource, "FR")
        XCTAssertEqual(cached, ["FR"])
    }

    func testFailedEarlyShortcutCannotReplaceTheIncomingRule() {
        typealias Core = SourceReconciliationCore
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: ProcessInfo.processInfo.systemUptime + 10)
        var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
        var cached: [Int: String] = [:]
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { "EN" }, rule: { _ in ("FR", "rule") },
            select: { target, _, origin in
                if origin == .shortcut { queue.begin(request, target: target, current: "EN", origin: .shortcut) }
                return true
            },
            cache: { app, key, _ in cached[app] = key },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { $0 == 2 ? .current : .otherApp(2) }, sameApplication: ==,
            pendingShortcut: { queue.pendingShortcut }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
        queue.finish(
            request, current: "EN", result: .failure(.rejected(-1)),
            waitForDelivery: { XCTFail() }, fallback: { _ in }
        )?()
        state = Core.reduce(state, .inputSourceChanged("EN"), deps: deps)
        state = Core.reduce(state, .appChanged(2), deps: deps)
        XCTAssertEqual(state.inputSource, "FR")
        XCTAssertEqual(cached, [2: "FR"])
    }

    func testFirstPaneChecksTheEarlyShortcutEvenBeforeANotification() {
        checkFirstPane(queued: false, timeout: false, notified: false, delivered: false)
    }

    func testFirstPaneAllowsDelayedShortcutsAfterTimeout() {
        for queued in [false, true] {
            for notified in [false, true] {
                checkFirstPane(queued: queued, timeout: true, notified: notified, delivered: true)
            }
        }
    }

    func testFailedQueuedShortcutUsesItsDispatchKeyboard() {
        for timeout in [false, true] {
            for notified in [false, true] {
                checkFirstPane(queued: true, timeout: timeout, notified: notified, delivered: false)
            }
        }
    }

    func testResolvingBeforeTheReplyDoesNotCacheAnUnconfirmedShortcut() {
        for queued in [false, true] {
            for delivered in [false, true] {
                checkFirstPane(queued: queued, timeout: false, notified: false, delivered: delivered, earlyPane: true)
            }
        }
    }

    func testFirstPaneAllowsDeliveryUntilTheReceiveDeadline() {
        for queued in [false, true] {
            for delivered in [false, true] {
                checkFirstPane(queued: queued, timeout: true, notified: true, delivered: delivered, earlyPane: true)
            }
            checkFirstPane(queued: queued, timeout: true, notified: false, delivered: true, earlyPane: true, atReply: true)
        }
    }

    private func checkFirstPane(
        queued: Bool, timeout: Bool, notified: Bool, delivered: Bool, earlyPane: Bool = false, atReply: Bool = false
    ) {
        typealias Core = SourceReconciliationCore
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let earlier = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
        var state = Core.Snapshot<Int, String, String>(appKind: queued ? 2 : 1, inputSource: "EN", inputSourceChangeReason: "system")
        var actual = "EN"
        var resolving = true
        var cached: [Int: String] = [:]
        var picked: [String] = []
        if queued {
            queue.begin(earlier, target: "CH", current: actual, origin: .automatic)
            _ = earlier.perform(
                focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
            )
            queue.discardPending(current: actual)
        }
        let deps = Core.Dependencies<Int, String, String>(
            readActual: {
                _ = queue.isUnexpectedSource(actual)
                return queue.sourceForReconciliation(actual)
            },
            rule: { _ in ("FR", "rule") },
            select: { target, _, origin in
                picked.append(target)
                if origin == .automatic {
                    actual = target
                } else if queued {
                    queue.enqueue(target: target, current: actual, origin: .shortcut) {
                        queue.begin(request, target: target, current: actual, origin: origin)
                    }
                } else {
                    queue.begin(request, target: target, current: actual, origin: origin)
                }
                return true
            },
            cache: { app, key, _ in cached[app] = key },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { $0 == 1 ? .otherApp(2) : .current }, sameApplication: { $0 >= 2 && $1 >= 2 },
            isResolvingContext: { _ in resolving }, pendingShortcut: { queue.pendingShortcut }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("JP"), deps: deps)
        if queued {
            actual = "CH"
            queue.finish(
                earlier, current: actual, result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
        }
        if earlyPane {
            resolving = false
            state = Core.reduce(state, .appChanged(3), deps: deps)
            state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps)
            XCTAssertTrue(cached.isEmpty)
            XCTAssertEqual(state.inputSource, "JP")
        }
        let result = request.perform(
            focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
            send: { _, _, _ in
                if earlyPane, delivered, !timeout || atReply {
                    actual = "JP"
                    if !timeout { return .success(()) }
                }
                return .failure(timeout ? .transport(kCFMessagePortReceiveTimeout) : .rejected(-1))
            }
        )
        var refreshes = 0
        let refresh = queue.reconciliationRequested.sink { refreshes += 1 }
        defer { refresh.cancel() }
        queue.finish(request, current: actual, result: result, waitForDelivery: {}, fallback: { _ in })?()
        if earlyPane, delivered, !timeout || atReply {
            // The next app can arrive before the notification or heartbeat.
            XCTAssertTrue(refreshes > 0)
        }
        if notified { state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps) }
        XCTAssertTrue(cached.isEmpty)
        resolving = false
        if timeout, !atReply, earlyPane || !delivered {
            if !earlyPane { state = Core.reduce(state, .appChanged(3), deps: deps) }
            XCTAssertTrue(cached.isEmpty)
            XCTAssertEqual(picked, ["JP"])
            let beforeRelease = refreshes
            if delivered { actual = "JP" }
            queue.release(request, current: actual)?()
            XCTAssertTrue(refreshes > beforeRelease)
            state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps)
        } else if earlyPane {
            state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps)
        } else {
            if delivered { actual = "JP" }
            state = Core.reduce(state, .appChanged(3), deps: deps)
        }
        XCTAssertEqual(state.inputSource, delivered ? "JP" : "FR")
        XCTAssertEqual(picked, delivered ? ["JP"] : ["JP", "FR"])
        XCTAssertEqual(cached, [3: delivered ? "JP" : "FR"])
    }

    func testEarlyBounceIsOnlyRememberedAfterTheKeyboardReturns() throws {
        typealias Core = SourceReconciliationCore
        let original = try XCTUnwrap(InputSource.sources.first)
        guard let requested = InputSource.sources.first(where: { $0 != original }) else { throw XCTSkip("Requires two input sources") }
        for delivered in [false, true] {
            var state = Core.Snapshot<Int, InputSource, String>(appKind: 1, inputSource: original, inputSourceChangeReason: "system")
            var actual = original
            var bounce: UUID?
            var saved: [InputSource] = []
            var reasons: [Core.CacheReason] = []
            let deps = Core.Dependencies<Int, InputSource, String>(
                readActual: { InputSourceSwitcher.temporarySelection.sourceForReconciliation(actual) },
                rule: { _ in (original, "rule") },
                select: { target, _, origin in
                    if origin == .shortcut {
                        bounce = InputSourceSwitcher.temporarySelection.begin(target: target, temporary: original)
                    }
                    return true
                },
                cache: { _, keyboard, reason in
                    saved.append(keyboard)
                    reasons.append(reason)
                },
                noChanges: "none", system: "system", shortcut: "shortcut",
                keyboardOwner: { $0 == 1 ? .otherApp(2) : .current }, sameApplication: ==,
                pendingShortcut: { InputSourceSwitcher.pendingShortcut }
            )
            defer { InputSourceSwitcher.temporarySelection.cancel() }
            state = Core.reduce(state, .switchInputSourceByShortcut(requested), deps: deps)
            state = Core.reduce(state, .appChanged(2), deps: deps)
            XCTAssertTrue(saved.isEmpty)
            if delivered { actual = requested }
            let observation = InputSourceSwitcher.reconciliationRequested.sink {
                state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
            }
            defer { observation.cancel() }
            InputSourceSwitcher.cancelShortcutBounce(try XCTUnwrap(bounce))
            XCTAssertEqual(state.inputSource, actual)
            XCTAssertEqual(saved, [actual])
            XCTAssertEqual(reasons, [delivered ? .shortcut : .selection])
        }
    }

    func testBounceChecksFocusBeforeTheFirstSelection() {
        let source = InputSource.getCurrentInputSource().tisInputSource
        var selections = 0
        let result = InputSourceSwitcher.beginShortcutBounce(
            target: source, temporary: source,
            select: { _, _ in
                selections += 1
                return noErr
            },
            isStillFocused: { false }
        )
        XCTAssertEqual(result, .rejected)
        XCTAssertEqual(selections, 0)
    }

    func testFirstPaneRespectsAManualReturnFromTheTemporaryKeyboard() {
        typealias Core = SourceReconciliationCore
        for paneFirst in [true, false] {
            for posted in [true, false] {
                var bounce = InputSourceSwitcher.TemporarySelection<String>()
                var id: UUID?
                var actual = "D"
                var picked: [String] = []
                var saved: [String] = []
                let deps = Core.Dependencies<Int, String, String>(
                    readActual: { bounce.sourceForReconciliation(actual) },
                    rule: { _ in ("C", "pane") },
                    select: { target, _, origin in
                        picked.append(target)
                        if origin == .shortcut {
                            id = bounce.begin(target: target, temporary: "A", baseline: actual)
                        }
                        return true
                    },
                    cache: { _, source, _ in saved.append(source) },
                    noChanges: "none", system: "system", shortcut: "shortcut",
                    keyboardOwner: { $0 == 1 ? .otherApp(2) : .current },
                    sameApplication: ==, pendingShortcut: { bounce.pendingShortcut }
                )
                var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: actual, inputSourceChangeReason: "system")
                state = Core.reduce(state, .switchInputSourceByShortcut("B"), deps: deps)
                guard let id else { return XCTFail("No bounce") }
                if !paneFirst { actual = "A" }
                state = Core.reduce(state, .appChanged(2), deps: deps)
                XCTAssertTrue(saved.isEmpty)
                if paneFirst {
                    actual = "A"
                    state = Core.reduce(state, .inputSourceChanged(bounce.sourceForReconciliation(actual)), deps: deps)
                }
                if posted { bounce.beginReturn(id) }
                actual = "D"
                state = Core.reduce(state, .inputSourceChanged(bounce.sourceForReconciliation(actual)), deps: deps)
                XCTAssertEqual(state.inputSource, "D")
                XCTAssertEqual(picked, ["B"])
                XCTAssertEqual(saved, ["D"])
            }
        }
    }

    func testLeavingAnUnpublishedPanelPreservesThePreviousProgram() {
        typealias Core = SourceReconciliationCore
        // A regular window (21) and its panel (20) have the same PID.
        // The old program remains visible until the first panel publication.
        for atPress in [true, false] {
            for onDeparture in [true, false] where !atPress || onDeparture {
                var saved: [Int: String] = [:]
                var published: Int? = atPress ? 20 : nil
                var focused = 2
                let deps = Core.Dependencies<Int, String, String>(
                    readActual: { "B" }, rule: { _ in nil }, select: { _, _, _ in true },
                    cache: { app, source, _ in saved[app] = source },
                    noChanges: "none", system: "system", shortcut: "shortcut",
                    sameApplication: { $0 / 10 == $1 / 10 },
                    isResolvingContext: { $0 / 10 == focused },
                    isPublishedContext: { $0 == published }
                )
                var state = Core.Snapshot<Int, String, String>(
                    appKind: published ?? 21, inputSource: "A", inputSourceChangeReason: "system"
                )
                state = Core.reduce(state, .switchInputSourceByShortcut("B"), deps: deps)
                if !atPress && onDeparture {
                    published = 20
                    state = Core.reduce(state, .appChanged(20), deps: deps)
                }
                focused = 3
                _ = Core.reduce(state, .appChanged(30), deps: deps)
                XCTAssertEqual(saved[21], nil)
                XCTAssertEqual(saved[20], onDeparture ? "B" : nil)
            }
        }
    }

    func testLeavingASilentTerminalKeepsOnlyAConfirmedShortcut() {
        typealias Core = SourceReconciliationCore
        for beforeGrace in [true, false] {
            for delayed in [true, false] {
                for confirmed in [true, false] where delayed || confirmed {
                    var focused = 2
                    var pending = delayed ? Core.ShortcutAttempt(target: "B", baseline: "A") : nil
                    var saved: [Int: String] = [:]
                    let deps = Core.Dependencies<Int, String, String>(
                        readActual: { "A" }, rule: { _ in nil }, select: { _, _, _ in true },
                        cache: { app, source, _ in saved[app] = source },
                        noChanges: "none", system: "system", shortcut: "shortcut",
                        keyboardOwner: { $0 == focused ? .current : .otherApp(focused) },
                        sameApplication: ==, isResolvingContext: { $0 == 2 && focused == 2 },
                        pendingShortcut: { pending }
                    )
                    var state = Core.Snapshot<Int, String, String>(
                        appKind: beforeGrace ? 1 : 2, inputSource: "A", inputSourceChangeReason: "system"
                    )
                    state = Core.reduce(state, .switchInputSourceByShortcut("B"), deps: deps)
                    if beforeGrace { state = Core.reduce(state, .appChanged(2), deps: deps) }
                    if delayed, confirmed {
                        pending = nil
                        state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
                    }
                    XCTAssertTrue(saved.isEmpty)
                    focused = 3
                    _ = Core.reduce(state, .appChanged(3), deps: deps)
                    XCTAssertEqual(saved[2], confirmed ? "B" : nil)
                }
            }
        }
    }

    func testAnotherPaneOrCommandCanSupersedeAnEarlyShortcut() {
        typealias Core = SourceReconciliationCore
        for duringDispatch in [true, false] {
            var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "EN", inputSourceChangeReason: "system")
            var revision: UInt64 = 0
            var actual = "EN"
            var selected: [String] = []
            var cached: [Int: String] = [:]
            let deps = Core.Dependencies<Int, String, String>(
                readActual: { actual }, rule: { _ in ("FR", "rule") },
                select: { target, _, _ in
                    selected.append(target)
                    if duringDispatch { revision += 1 }
                    actual = target
                    return true
                },
                cache: { app, source, _ in cached[app] = source },
                noChanges: "none", system: "system", shortcut: "shortcut",
                keyboardOwner: { $0 == 2 ? .current : .otherApp(2) },
                sameApplication: ==, shortcutContextRevision: { revision }
            )
            state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
            if !duringDispatch { revision += 1 }
            state = Core.reduce(state, .appChanged(2), deps: deps)
            XCTAssertEqual(state.inputSource, "FR")
            XCTAssertEqual(selected, ["CH", "FR"])
            XCTAssertEqual(cached, [2: "FR"])
        }
    }

    func testADeferredRuleSurvivesPanelShortcutsAndManualHandback() {
        typealias Core = SourceReconciliationCore
        for useShortcut in [false, true] {
            var choices: [(manual: String?, observed: Bool)] = [(nil, true), ("DE", true)]
            if useShortcut { choices += [("EN", true), ("EN", false)] }
            for (manual, observed) in choices {
                var panel = true
                var actual = "EN"
                var selected: [String] = []
                var cached: [String] = []
                var state = Core.Snapshot<Int, String, String>(appKind: nil, inputSource: actual, inputSourceChangeReason: "system")
                let deps = Core.Dependencies<Int, String, String>(
                    readActual: { actual }, rule: { _ in ("FR", "rule") },
                    select: { target, _, _ in
                        actual = target
                        selected.append(target)
                        return true
                    },
                    cache: { _, keyboard, _ in cached.append(keyboard) },
                    noChanges: "none", system: "system", shortcut: "shortcut",
                    keyboardOwner: { context in panel && context != 2 ? .panel(2) : .current }
                )
                state = Core.reduce(state, .appChanged(1), deps: deps)
                if useShortcut { state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps) }
                if observed { state = Core.reduce(state, .inputSourceChanged(actual), deps: deps) }
                XCTAssertTrue(cached.isEmpty)
                panel = false
                if let manual { actual = manual }
                state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
                XCTAssertEqual(state.inputSource, manual ?? "FR")
                XCTAssertEqual(selected, (useShortcut ? ["CH"] : []) + (manual == nil ? ["FR"] : []))
                XCTAssertEqual(cached, [manual ?? "FR"])
            }
        }
    }

    func testMovingBetweenPanelsDoesNotCacheTheirKeyboards() {
        typealias Core = SourceReconciliationCore
        var focused = 2
        var actual = "EN"
        var cached: [String] = []
        var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: actual, inputSourceChangeReason: "system")
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { actual }, rule: { _ in nil },
            select: { target, _, _ in
                actual = target
                return true
            },
            cache: { _, keyboard, _ in cached.append(keyboard) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            keyboardOwner: { $0 == focused ? .current : .panel(focused) }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
        state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
        focused = 3
        actual = "FR"
        state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
        XCTAssertEqual(state.inputSource, "FR")
        focused = 1
        state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
        XCTAssertTrue(cached.isEmpty)
    }

    func testOldCompletionDoesNotClearNewTemporarySelection() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let oldID = selection.begin(target: "CH", temporary: "EN")
        selection.cancel()
        let newID = selection.begin(target: "JP", temporary: "EN")

        selection.finish(oldID)
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "JP")

        selection.finish(newID)
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "EN")
    }

    func testHotKeyGroupMovesOnFromTheShortcutWorkaroundTarget() throws {
        let group = try makeGroup()
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group), group[1])

        let id = InputSourceSwitcher.temporarySelection.begin(target: group[1], temporary: group[0])
        defer { InputSourceSwitcher.temporarySelection.cancel() }
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group), group[2])

        // The switch ended without taking effect: rotate from the actual source again.
        InputSourceSwitcher.temporarySelection.finish(id)
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group), group[1])
    }

    /// A group shortcut pressed during the bounce moves on from its target, without settling or cancelling it.
    func testNextPressReadsAPendingBounceWithoutAdvancingIt() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let id = selection.begin(target: "CH", temporary: "EN", baseline: "FR", pid: 1)
        for actual in ["FR", "EN", "CH"] {
            XCTAssertEqual(selection.sourceForNextPress(actual, focusedPID: 1), "CH")
        }
        XCTAssertEqual(selection.sourceForNextPress("DE", focusedPID: 1), "DE", "Chosen meanwhile")
        XCTAssertEqual(selection.sourceForNextPress("EN", focusedPID: 2), "EN", "Another app has the keyboard")
        XCTAssertTrue(selection.owns(id))
        XCTAssertEqual(selection.sourceForReconciliation("FR", focusedPID: 1), "CH", "The baseline was not advanced")

        selection.beginReturn(id)
        XCTAssertEqual(selection.sourceForNextPress("FR", focusedPID: 1), "FR")
        XCTAssertEqual(selection.sourceForNextPress("EN", focusedPID: 1), "CH")
        XCTAssertTrue(selection.owns(id))
    }

    func testNextPressMovesOnFromTheNewestTargetStillOnItsWay() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in true }, "A")

        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: 1)
        queue.begin(request, target: "B", current: "A", origin: .shortcut)
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in true }, "B")
        // B took effect before its reply was handled; the request may have expired meanwhile.
        XCTAssertEqual(queue.sourceForNextPress("B") { _ in false }, "B")
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in false }, "A", "An expired request is not on its way")
        XCTAssertEqual(queue.sourceForNextPress("X") { _ in true }, "X", "Another source was chosen meanwhile")

        // The second press replaces B, which can still land first.
        queue.discardPending(current: "A")
        queue.enqueue(target: "C", current: "A", origin: .shortcut) {}
        for actual in ["A", "B"] { XCTAssertEqual(queue.sourceForNextPress(actual) { _ in true }, "C") }
        // B landed and was seen, then the user went back to A by hand.
        var landed = queue
        XCTAssertFalse(landed.isUnexpectedSource("B"))
        XCTAssertEqual(landed.sourceForNextPress("B") { _ in true }, "C")
        XCTAssertEqual(landed.sourceForNextPress("A") { _ in true }, "A")

        XCTAssertNotNil(queue.release(request, current: "A"), "C is applied now")
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in true }, "A")
    }

    func testNextPressCountsASwitchWaitingForALateDelivery() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: 1)
        queue.begin(request, target: "B", current: "A", origin: .shortcut)
        var isWaiting = false
        let next = queue.finish(
            request, current: "A", result: .failure(.transport(kCFMessagePortReceiveTimeout)),
            waitForDelivery: { isWaiting = true }, fallback: { _ in XCTFail("The app may still switch") }
        )
        next?()
        XCTAssertTrue(isWaiting)
        XCTAssertEqual(queue.sourceForReconciliation("A"), "A", "What to remember is still rolled back")
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in true }, "B")
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in false }, "A")
    }

    func testNextPressStartsFromTheActualSourceWhenACancelledSwitchLandsLate() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: 1)
        queue.begin(request, target: "B", current: "A", origin: .shortcut)
        queue.discardPending(current: "A")
        XCTAssertEqual(queue.sourceForReconciliation("B"), "A")
        for actual in ["A", "B"] { XCTAssertEqual(queue.sourceForNextPress(actual) { _ in true }, actual) }
    }

    /// The current source followed by two installed ones. Nothing is selected.
    private func makeGroup() throws -> [InputSource] {
        let current = InputSource.getCurrentInputSource()
        let installed = TISCreateInputSourceList(nil, true).takeRetainedValue() as NSArray as? [TISInputSource] ?? []
        let group = InputSource.deduplicatedByPersistentIdentifier(
            [current] + installed.map { InputSource(tisInputSource: $0) }
        )
        return Array(try XCTUnwrap(group.count >= 3 ? group : nil).prefix(3))
    }

    func testRestorationEndsWhenAnyOtherAppIsFrontmost() {
        var restoration = InputSourceSwitcher.ApplicationRestoration(checks: 3)

        XCTAssertFalse(restoration.isFinished(frontPID: 1, selfPID: 1))
        XCTAssertFalse(restoration.isFinished(frontPID: nil, selfPID: 1))
        XCTAssertTrue(restoration.isFinished(frontPID: 42, selfPID: 1))
    }

    func testRestorationGivesUpWhileThisAppStaysFrontmost() {
        var restoration = InputSourceSwitcher.ApplicationRestoration(checks: 2)

        XCTAssertFalse(restoration.isFinished(frontPID: 1, selfPID: 1))
        XCTAssertTrue(restoration.isFinished(frontPID: 1, selfPID: 1))
    }

    func testWindowShownDuringRestorationReturnsFocusToTheRestoringApp() {
        XCTAssertEqual(InputSourceSwitcher.applicationToRestore(frontmost: "ISP", frontmostIsSelf: true, restoring: "App"), "App")
        XCTAssertEqual(InputSourceSwitcher.applicationToRestore(frontmost: "ISP", frontmostIsSelf: true, restoring: nil), "ISP")
        XCTAssertEqual(InputSourceSwitcher.applicationToRestore(frontmost: "Other", frontmostIsSelf: false, restoring: "App"), "Other")
        XCTAssertEqual(InputSourceSwitcher.applicationToRestore(frontmost: nil as String?, frontmostIsSelf: false, restoring: "App"), "App")
        XCTAssertNil(InputSourceSwitcher.applicationToRestore(frontmost: nil as String?, frontmostIsSelf: false, restoring: nil))
    }

    @MainActor
    private final class Harness {
        typealias Action = SourceReconciliationCore.Action<String, String>
        typealias Snapshot = SourceReconciliationCore.Snapshot<String, String, String>

        let actions = SourceReconciliationCore.SerializedActionRelay<Action>(
            onFault: { XCTFail("Unexpected action relay fault: \($0)") }
        )
        var actual = "EN"
        var failedSource: String?
        var cache: [String: String]
        private(set) var selected: [String] = []
        @Published private(set) var state = Snapshot(
            appKind: "A", inputSource: "EN", inputSourceChangeReason: "noChanges"
        )

        private var temporarySelection = InputSourceSwitcher.TemporarySelection<String>()
        private var pendingSelectionID: UUID?
        private let tokens = PassthroughSubject<Void, Never>()
        private var observations: AnyCancellable?

        init(cache: [String: String] = [:]) {
            self.cache = cache
            SourceReconciliationCore.states(
                actions: actions.publisher,
                initial: state,
                dependencies: { [weak self] in
                    guard let self else { return nil }
                    return SourceReconciliationCore.Dependencies(
                        readActual: { self.sourceForReconciliation() },
                        rule: { context in self.cache[context].map { ($0, "cached") } },
                        select: { source, _, _ in
                            self.select(source)
                            return true
                        },
                        cache: { context, source, _ in self.cache[context] = source },
                        noChanges: "noChanges",
                        system: "system",
                        shortcut: "shortcut"
                    )
                },
                sameContext: ==
            )
            .assign(to: &$state)
            observations = SourceReconciliationCore.observations(
                tokens: tokens.eraseToAnyPublisher(),
                readActual: { [unowned self] in self.sourceForReconciliation() },
                observed: { _ in }
            )
            .sink { [weak self] in self?.actions.send(.inputSourceChanged($0)) }
            actions.send(.start)
        }

        func observe() {
            tokens.send(())
        }

        func finishPendingSelection(actual: String) {
            guard let id = pendingSelectionID else {
                XCTFail("Expected a pending temporary selection")
                return
            }
            self.actual = actual
            temporarySelection.finish(id)
            pendingSelectionID = nil
        }

        func cancelPendingSelection() {
            temporarySelection.cancel()
            pendingSelectionID = nil
        }

        private func sourceForReconciliation() -> String {
            temporarySelection.sourceForReconciliation(actual)
        }

        private func select(_ source: String) {
            selected.append(source)
            cancelPendingSelection()
            if source == "CH" {
                pendingSelectionID = temporarySelection.begin(target: source, temporary: "EN")
                actual = "EN"
            } else if source != failedSource {
                actual = source
            }
        }
    }
}
