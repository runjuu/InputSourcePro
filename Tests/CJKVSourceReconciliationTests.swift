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
        typealias Focus = InputSourceSwitcher.GroupFocus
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
            InputSourceSwitcher.GroupFocus(expectedPID: 1, keyFocus: key, frontmost: front).canUseFocusWorkarounds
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
                    isPanelFocused: { $0 / 10 == 2 },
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
            isPanelFocused: { $0 == focused }, panelSelectionSources: { queue.panelSelectionSources },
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

    func testDeferredRuleProtectsTheCurrentKeyboardBeforePanelDelivery() {
        typealias Core = SourceReconciliationCore
        var focus = 2
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var state = Core.Snapshot<Int, String, String>(appKind: nil, inputSource: "EN", inputSourceChangeReason: "system")
        var cached: [String] = []
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { "EN" }, rule: { _ in ("EN", "rule") },
            select: { target, app, _ in
                queue.discardPending(replacing: true)
                _ = queue.waitForFallback(
                    target: target, baseline: "EN", pid: pid_t(app ?? -1), deadline: ProcessInfo.processInfo.systemUptime + 10
                )
                return true
            },
            cache: { _, key, _ in cached.append(key) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            prepareForContextChange: { queue.prepareForContextChange(current: "EN", focusedPID: pid_t(focus)) },
            isPanelFocused: { $0 == focus }, panelSelectionSources: { queue.panelSelectionSources },
            keyboardOwner: { $0 == focus ? .current : .panel(focus) },
            prepareForPanelHandback: { queue.prepareForPanelHandback() }
        )
        state = Core.reduce(state, .appChanged(1), deps: deps)
        state = Core.reduce(state, .switchInputSourceByShortcut("DE"), deps: deps)
        focus = 1
        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation("EN")), deps: deps)
        XCTAssertEqual(state.inputSource, "EN")
        XCTAssertFalse(queue.isUnexpectedSource("DE"))
        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation("DE")), deps: deps)
        XCTAssertEqual(state.inputSource, "EN")
        XCTAssertEqual(cached, ["EN"])
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "DE") } ?? false)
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
            isPanelFocused: { $0 == 2 }, panelSelectionSources: { queue.panelSelectionSources },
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
            isPanelFocused: { $0 >= 2 }, panelSelectionSources: { queue.panelSelectionSources },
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
                if posted { bounce.beginReturn(id, postingShortcut: true) }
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
                    isPanelFocused: { $0 / 10 == focused },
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
                        isPanelFocused: { $0 == focused },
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
                    isPanelFocused: { panel && $0 == 2 },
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

    func testPageChangeBehindAPanelKeepsTheOutstandingKeyboardSeparate() {
        typealias Core = SourceReconciliationCore
        for manual in [false, true] {
            var panel = true
            var actual = "A"
            var selected: [String] = []
            var cached: [String] = []
            var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: actual, inputSourceChangeReason: "system")
            let deps = Core.Dependencies<Int, String, String>(
                readActual: { actual }, rule: { _ in ("C", "rule") },
                select: { target, _, _ in selected.append(target); return true },
                cache: { app, source, _ in
                    XCTAssertEqual(app, 3)
                    cached.append(source)
                },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { panel && $0 == 2 },
                panelSelectionSources: { .init(values: ["A", "B"]) },
                keyboardOwner: { panel && $0 != 2 ? .panel(2) : .current }
            )
            state = Core.reduce(state, .switchInputSourceByShortcut("B"), deps: deps)
            state = Core.reduce(state, .appChanged(3), deps: deps)
            XCTAssertTrue(cached.isEmpty)
            panel = false
            actual = manual ? "D" : "B"
            state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
            XCTAssertEqual(state.inputSource, manual ? "D" : "C")
            XCTAssertEqual(selected, manual ? ["B"] : ["B", "C"])
            XCTAssertEqual(cached, [manual ? "D" : "C"])
        }
    }

    func testPageChangeAfterASynchronousPanelShortcutAllowsAManualReturn() {
        typealias Core = SourceReconciliationCore
        for manual in [false, true] {
            var panel = true
            var actual = "A"
            var cached: [String] = []
            var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: actual, inputSourceChangeReason: "system")
            let deps = Core.Dependencies<Int, String, String>(
                readActual: { actual }, rule: { _ in ("C", "rule") },
                select: { target, _, _ in actual = target; return true },
                cache: { app, source, _ in
                    XCTAssertEqual(app, 3)
                    cached.append(source)
                },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { panel && $0 == 2 },
                panelSelectionSources: { .init() },
                keyboardOwner: { panel && $0 != 2 ? .panel(2) : .current }
            )
            state = Core.reduce(state, .switchInputSourceByShortcut("B"), deps: deps)
            XCTAssertEqual(actual, "B")
            // Page navigation sees B before its notification. There are no
            // outstanding requests that can change the keyboard back to A.
            state = Core.reduce(state, .appChanged(3), deps: deps)
            XCTAssertTrue(cached.isEmpty)
            panel = false
            if manual { actual = "A" }
            state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
            XCTAssertEqual(state.inputSource, manual ? "A" : "C")
            XCTAssertEqual(actual, manual ? "A" : "C")
            XCTAssertEqual(cached, [actual])
        }
    }

    func testDelayedPanelTargetDoesNotReplaceTheDeferredRule() {
        typealias Core = SourceReconciliationCore
        var panel = true
        var actual = "EN"
        var cached: [String] = []
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: 10)
        var state = Core.Snapshot<Int, String, String>(appKind: nil, inputSource: actual, inputSourceChangeReason: "system")
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { actual }, rule: { _ in ("FR", "rule") },
            select: { target, _, origin in
                if origin == .shortcut {
                    queue.begin(request, target: target, current: actual, origin: .shortcut)
                } else {
                    actual = target
                }
                return true
            },
            cache: { _, keyboard, _ in cached.append(keyboard) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            prepareForContextChange: { queue.prepareForContextChange(current: actual) },
            isPanelFocused: { panel && $0 == 2 },
            panelSelectionSources: { queue.panelSelectionSources },
            keyboardOwner: { panel && $0 != 2 ? .panel(2) : .current }
        )
        state = Core.reduce(state, .appChanged(1), deps: deps)
        state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
        queue.finish(
            request, current: actual, result: .failure(.transport(kCFMessagePortReceiveTimeout)),
            waitForDelivery: {}, fallback: { _ in XCTFail("Still waiting") }
        )?()
        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps)
        XCTAssertEqual(state.inputSource, "EN")
        panel = false
        actual = "CH"
        queue.release(request, current: actual)?()
        state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
        XCTAssertEqual(state.inputSource, "FR")
        XCTAssertEqual(actual, "FR")
        XCTAssertEqual(cached, ["FR"])
    }

    func testOutstandingDeliveriesSurviveMovingBetweenPanels() {
        typealias Core = SourceReconciliationCore
        for deferred in [false, true] {
            var focus = 2
            var actual = "EN"
            var cached: [String] = []
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: actual, inputSourceChangeReason: "system")
            let deps = Core.Dependencies<Int, String, String>(
                readActual: { actual }, rule: { _ in ("FR", "rule") },
                select: { target, _, origin in
                    if origin == .shortcut {
                        _ = queue.waitForFallback(
                            target: target, baseline: actual, pid: 2,
                            deadline: ProcessInfo.processInfo.systemUptime + 10
                        )
                    } else {
                        actual = target
                    }
                    return true
                },
                cache: { _, keyboard, _ in cached.append(keyboard) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { $0 == focus },
                panelSelectionSources: { queue.panelSelectionSources },
                keyboardOwner: { $0 == focus ? .current : .panel(focus) }
            )
            if deferred { state = Core.reduce(state, .appChanged(1), deps: deps) }
            state = Core.reduce(state, .switchInputSourceByShortcut("CH"), deps: deps)
            focus = 3
            actual = "DE"
            _ = queue.isUnexpectedSource(actual)
            state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
            XCTAssertEqual(state.inputSource, "DE")
            XCTAssertTrue(cached.isEmpty)
            focus = 1
            actual = "CH"
            _ = queue.isUnexpectedSource(actual)
            state = Core.reduce(state, .inputSourceChanged(actual), deps: deps)
            XCTAssertEqual(state.inputSource, deferred ? "FR" : "CH")
            XCTAssertEqual(cached, deferred ? ["FR"] : [])
            state = Core.reduce(state, .inputSourceChanged("ES"), deps: deps)
            XCTAssertEqual(cached.last, "ES")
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
            isPanelFocused: { $0 == focused },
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

        XCTAssertFalse(selection.owns(oldID))
        XCTAssertTrue(selection.owns(newID))
        selection.finish(oldID)
        XCTAssertTrue(selection.isPending)
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "JP")

        selection.finish(newID)
        XCTAssertFalse(selection.isPending)
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "EN")
    }

    func testHotKeyGroupMovesOnFromTheShortcutWorkaroundTarget() throws {
        let group = try makeGroup()
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, group[1])

        let id = InputSourceSwitcher.temporarySelection.begin(target: group[1], temporary: group[0])
        defer { InputSourceSwitcher.temporarySelection.cancel() }
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, group[2])

        // The switch ended without taking effect: rotate from the actual source again.
        InputSourceSwitcher.temporarySelection.finish(id)
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, group[1])
    }

    func testHotKeyGroupRotatesFromExternalReturnToTemporarySourceBeforeShortcutFinishes() throws {
        let group = Array(try makeGroup().prefix(2))
        let temporary = group[0], target = group[1]
        let id = InputSourceSwitcher.temporarySelection.begin(target: target, temporary: temporary)
        defer { InputSourceSwitcher.temporarySelection.finish(id) }

        // The initial target sample and a read by the shortcut must leave the bounce in progress.
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, temporary)
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(target), target)
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, temporary)
        InputSourceSwitcher.temporarySelection.beginReturn(id)
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, temporary)

        // The shortcut restored the target, then the user chose the temporary source by hand.
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(target), target)
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, target)
        XCTAssertEqual(InputSourceSwitcher.inputSourceForReconciliation(), target)
        XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, target)
    }

    func testAnUnresolvableReplacementKeepsThePreviousBounce() throws {
        let group = try makeGroup()
        let id = InputSourceSwitcher.temporarySelection.begin(target: group[1], temporary: group[0])
        defer { InputSourceSwitcher.temporarySelection.finish(id) }
        XCTAssertFalse(InputSourceSwitcher.switchToInputMode(
            modeID: "test.missing-mode-before-bounce-finishes", origin: .shortcut
        ))
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForNextPress(group[0]), group[1])
    }

    func testGroupPressTargetsTheNonactivatingPanelWithoutChangingTheAppRule() throws {
        typealias Focus = InputSourceSwitcher.GroupFocus
        let focus = Focus(expectedPID: 1, keyFocus: 2, frontmost: 1)
        XCTAssertEqual(focus.pid, 2)
        XCTAssertEqual(focus.panelPID, 2)
        XCTAssertFalse(focus.canUseFocusWorkarounds)
        XCTAssertFalse(Focus(expectedPID: 2, keyFocus: 2, frontmost: 1).canUseFocusWorkarounds)
        XCTAssertTrue(Focus(expectedPID: 2, keyFocus: 2, frontmost: 2).canUseFocusWorkarounds)
        XCTAssertNil(Focus(expectedPID: 1, keyFocus: 2, frontmost: 2).panelPID)
        XCTAssertNil(Focus(expectedPID: 1, keyFocus: 1, frontmost: 1).panelPID)

        let state = SourceReconciliationCore.Snapshot<pid_t, String, String>(
            appKind: 1, inputSource: "A", inputSourceChangeReason: "system"
        )
        var requested: pid_t?
        let result = SourceReconciliationCore.reduce(
            state, .switchInputSourceByShortcut("B", panel: focus.panelPID),
            deps: .init(
                readActual: { "A" }, rule: { _ in nil },
                select: { _, app, origin in
                    XCTAssertEqual(origin, .shortcut)
                    requested = app
                    return true
                },
                cache: { _, _, _ in XCTFail("The underlying app has no new choice") },
                noChanges: "none", system: "system", shortcut: "shortcut"
            )
        )
        XCTAssertEqual(requested, 2)
        XCTAssertEqual(result.inputSource, "B")
        XCTAssertEqual(result.appKind, 1)
    }

    func testGroupUsesTheFrontmostAppForFallbackOnlyWhenPrivateFocusIsUnavailable() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: 6)
        func next(keyFocus: pid_t?, front: pid_t) -> String? {
            let focus = InputSourceSwitcher.GroupFocus(expectedPID: 2, keyFocus: keyFocus, frontmost: front)
            return queue.sourceForNextPress(
                "A", expectedPID: focus.panelPID ?? 2, focusedPID: focus.pid, now: { 5 }
            ) { _ in false }
        }
        XCTAssertEqual(next(keyFocus: nil, front: 2), "B")
        XCTAssertNil(next(keyFocus: nil, front: 3))
        XCTAssertEqual(next(keyFocus: 3, front: 2), "A")
        XCTAssertEqual(next(keyFocus: 2, front: 3), "B")
    }

    func testRejectedSecondPressResumesTheFirstShortcutReturn() throws {
        let group = try makeGroup()
        let id = InputSourceSwitcher.temporarySelection.begin(target: group[1], temporary: group[0])
        defer { InputSourceSwitcher.temporarySelection.finish(id) }
        let accepted = InputSourceSwitcher.replacePendingSelection(origin: .shortcut) {
            let result = InputSourceSwitcher.beginShortcutBounce(
                target: group[2].tisInputSource, temporary: group[0].tisInputSource,
                select: { _, _ in -1 }, current: { group[0] }
            )
            return result != .rejected
        }
        XCTAssertFalse(accepted)
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForNextPress(group[0]), group[1])
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(group[0]), group[1])
    }

    func testRejectedTargetDoesNotSelectATemporaryKeyboard() throws {
        let group = try makeGroup()
        for rejectTarget in [true, false] {
            var selections = [InputSource]()
            let result = InputSourceSwitcher.beginShortcutBounce(
                target: group[1].tisInputSource, temporary: group[0].tisInputSource,
                select: { source, _ in
                    selections.append(InputSource(tisInputSource: source))
                    return rejectTarget || selections.count == 2 ? -1 : noErr
                },
                current: { group[0] }
            )
            XCTAssertEqual(result, rejectTarget ? .rejected : .selected)
            XCTAssertEqual(selections, rejectTarget ? [group[1]] : [group[1], group[0]])
            XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForNextPress(group[0]), group[0])
        }
    }

    func testPanelTimeoutAndLateDeliveryNeverTeachTheUnderlyingApp() {
        typealias Core = SourceReconciliationCore
        for beforeLeaving in [false, true] {
            var cached: [String] = []
            var state = Core.Snapshot<pid_t, String, String>(
                appKind: 1, inputSource: "A", inputSourceChangeReason: "system"
            )
            var deps = Core.Dependencies<pid_t, String, String>(
                readActual: { "C" }, rule: { _ in nil }, select: { _, _, _ in true },
                cache: { app, source, _ in if app == 1 { cached.append(source) } },
                noChanges: "none", system: "system", shortcut: "shortcut"
            )
            deps.isPanelFocused = { $0 == 2 }
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            state = Core.reduce(state, .inputSourceChanged("A"), deps: deps)
            XCTAssertEqual(state.inputSource, "A")
            if beforeLeaving {
                state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
                XCTAssertEqual(state.inputSource, "B")
            }
            deps.prepareForContextChange = { (false, "B") }
            _ = Core.reduce(state, .appChanged(3), deps: deps)
            XCTAssertTrue(cached.isEmpty, "Late panel updates belong to the panel")
        }
    }

    func testEarlierTISSelectionSurvivesAFailedDirectRequestsFallback() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "C", current: "A", origin: .shortcut)
        let action = queue.finish(
            request, current: "A", result: .failure(.noPort), waitForDelivery: { XCTFail("No reply expected") }
        ) { _ in
            _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
        }
        action?()
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "C")
    }

    func testInitialSamplesDoNotCancelADelayedBounce() {
        for baseline in ["A", "D"] {
            var temporary = InputSourceSwitcher.TemporarySelection<String>()
            let id = temporary.begin(target: "B", temporary: "A", baseline: baseline, pid: 1)
            XCTAssertEqual(temporary.sourceForNextPress(baseline, focusedPID: 1), "B")
            for sample in [baseline, "B", "A"] {
                XCTAssertEqual(temporary.sourceForReconciliation(sample, focusedPID: 1), "B")
                XCTAssertTrue(temporary.isPending)
            }
            temporary.beginReturn(id)
            XCTAssertEqual(temporary.sourceForReconciliation("B", focusedPID: 1), "B")
            XCTAssertEqual(temporary.sourceForNextPress("A", focusedPID: 1), "A")
        }
    }

    func testWrappingToTheCurrentLayoutRetainsAnUnsettledTISSelection() {
        for observed in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            let previous = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertTrue(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 1))
            XCTAssertFalse(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 2))
            let id = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
            if observed { XCTAssertFalse(queue.isUnexpectedSource("B")) }
            XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "A")
            XCTAssertFalse(queue.needsReturn(previous, current: "B"))
            XCTAssertTrue(queue.needsReturn(id, current: "B"))
            XCTAssertFalse(queue.needsReturn(id, current: "A"))
            XCTAssertFalse(queue.needsReturn(id, current: "D"))
            XCTAssertTrue(queue.finishFallback(id))
            XCTAssertFalse(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 1))
            XCTAssertFalse(queue.needsReturn(id, current: "B"))
        }
    }

    func testPanelRetainsTheLastConfirmedKeyboardAcrossASecondRequest() {
        typealias Core = SourceReconciliationCore
        for lateTarget in [true, false] {
            var cached: [String] = []
            var state = Core.Snapshot<pid_t, String, String>(
                appKind: 1, inputSource: "A", inputSourceChangeReason: "system"
            )
            var focused: pid_t = 2
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: { "B" }, rule: { _ in nil }, select: { _, _, _ in true },
                cache: { _, source, _ in cached.append(source) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { $0 == focused }
            )
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
            state = Core.reduce(state, .switchInputSourceByShortcut("C", panel: 2), deps: deps)
            if lateTarget {
                // A receive timeout publishes B while the panel still owns focus.
                state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
            }
            focused = 1
            state = Core.reduce(state, .inputSourceChanged(lateTarget ? "C" : "B"), deps: deps)
            XCTAssertEqual(cached, [])
            _ = Core.reduce(state, .inputSourceChanged("D"), deps: deps)
            XCTAssertEqual(cached, ["D"])
        }
    }

    func testSynchronousTargetEndsInitialBounceSuppression() throws {
        let group = try makeGroup()
        let temporary = group[0], target = group[1]
        for baseline in [temporary, group[2]] {
            let result = InputSourceSwitcher.beginShortcutBounce(
                target: target.tisInputSource, temporary: temporary.tisInputSource, baseline: baseline,
                select: { _, _ in noErr }, current: { target }
            )
            guard case let .pending(id) = result else { return XCTFail("Expected a pending bounce") }
            defer { InputSourceSwitcher.temporarySelection.finish(id) }
            if baseline == temporary {
                _ = InputSourceSwitcher.temporarySelection.sourceForReconciliation(temporary)
                _ = InputSourceSwitcher.temporarySelection.sourceForReconciliation(target)
            } else {
                XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(baseline), baseline)
            }
            XCTAssertFalse(InputSourceSwitcher.temporarySelection.isPending)
            XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForNextPress(baseline), baseline)
        }
    }

    func testWrappingWhileAnEarlierKeyboardAppearsDuringSelection() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        XCTAssertTrue(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "B", pid: 1))
        // Selecting A was a no-op. B appeared during the subsequent system read.
        let id = queue.waitForFallback(target: "A", baseline: "A", current: "B", pid: 1, deadline: deadline)
        XCTAssertTrue(queue.needsReturn(id, current: "B"))
        XCTAssertFalse(queue.needsReturn(id, current: "D"))
    }

    func testSuccessfulDirectMismatchCanArriveAfterBothFallbacks() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "B", current: "A", origin: .shortcut)
        let reply = request.perform(
            focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
        )
        queue.finish(
            request, current: "A", result: reply,
            waitForDelivery: { XCTFail("The app has already replied") },
            fallback: { _ in
                _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            }
        )?()
        XCTAssertEqual(queue.sourceForNextPress("A", focusedPID: 1) { _ in true }, "B")
        queue.discardPending(keepFallback: true, replacing: true)
        let latest = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        // TIS may coalesce B into C. The direct activation can still deliver B.
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertTrue(queue.needsReturn(latest, current: "B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "B", "A later manual choice must survive")
    }

    func testTISFallbackNotificationDoesNotAlsoConfirmTheDirectActivation() throws {
        enum Timing: CaseIterable { case synchronous, synchronousWithEarlierCall, delayed }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for timing in Timing.allCases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            if timing == .synchronousWithEarlierCall {
                _ = queue.waitForFallback(target: "D", baseline: "A", pid: 1, deadline: deadline)
            }
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "B", current: "A", origin: .shortcut)
            let reply = request.perform(
                focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
            )
            queue.finish(request, current: "A", result: reply, waitForDelivery: { XCTFail() }) { _ in
                let current = timing == .delayed ? "A" : "B"
                if queue.shouldWaitForTIS(target: "B", baseline: "A", current: current, pid: 1) {
                    _ = queue.waitForFallback(target: "B", baseline: "A", current: current, pid: 1, deadline: deadline)
                }
            }?()
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "B")

            queue.discardPending(keepFallback: true, replacing: true)
            if queue.shouldWaitForTIS(target: "C", baseline: "B", current: "B", pid: 1) {
                _ = queue.waitForFallback(target: "C", baseline: "B", current: "B", pid: 1, deadline: deadline + 1)
            }
            XCTAssertFalse(queue.isUnexpectedSource("C"))
            let id = try XCTUnwrap(queue.fallbackID, "\(timing)")
            XCTAssertFalse(queue.isManualChangeDuringRestoration("B"))
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertTrue(queue.needsReturn(id, current: "B", now: deadline + 1))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
            XCTAssertFalse(queue.isUnexpectedSource("C"))
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "B", "A second B is manual")
        }
    }

    func testAmbiguousDirectAndTISResultKeepsEarlierCallsUntilBothLand() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for synchronous in [false, true] {
            for earlierLandsFirst in [false, true] {
                var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
                _ = queue.waitForFallback(target: "D", baseline: "A", pid: 1, deadline: deadline)
                let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline + 0.02)
                queue.begin(request, target: "B", current: "A", origin: .shortcut)
                let reply = request.perform(
                    focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
                )
                queue.finish(request, current: "A", result: reply, waitForDelivery: { XCTFail() }) { _ in
                    _ = queue.waitForFallback(
                        target: "B", baseline: "A", current: synchronous ? "B" : "A", pid: 1, deadline: deadline + 0.10
                    )
                }?()
                XCTAssertFalse(queue.isUnexpectedSource("B"))
                XCTAssertEqual(queue.delayedSelections.map(\.target), ["D", "B"])
                if earlierLandsFirst {
                    XCTAssertFalse(queue.isUnexpectedSource("D"))
                    XCTAssertEqual(queue.sourceForNextPress("D", focusedPID: 1) { _ in false }, "B")
                    XCTAssertFalse(queue.isUnexpectedSource("B"))
                    XCTAssertTrue(queue.delayedSelections.isEmpty)
                } else {
                    var outstanding = queue.delayedSelections
                    XCTAssertFalse(InputSourceSwitcher.DelayedSelection.observe("C", in: &outstanding))
                    XCTAssertTrue(InputSourceSwitcher.DelayedSelection.observe("B", in: &outstanding))
                    XCTAssertTrue(outstanding.isEmpty, "Both B calls arrived, so the older TIS call can coalesce")
                }
            }
        }
    }

    func testDirectAndFallbackCanDeliverTheSameKeyboardOnDifferentDeadlines() throws {
        let first = ProcessInfo.processInfo.systemUptime + 10
        for expired in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            func activate(_ target: String, from baseline: String, deadline: TimeInterval, current: String) {
                let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
                queue.begin(request, target: target, current: baseline, origin: .shortcut)
                let reply = request.perform(
                    focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
                )
                queue.finish(request, current: current, result: reply, trackReturn: {
                    _ = queue.waitForFallback(target: target, baseline: current, pid: 1, deadline: first + 0.18, tracking: .confirmed)
                }, waitForDelivery: { XCTFail() }) { _ in
                    _ = queue.waitForFallback(target: target, baseline: baseline, pid: 1, deadline: first + 0.10)
                }?()
            }
            activate("B", from: "A", deadline: first, current: "A")
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            queue.discardPending(keepFallback: true, replacing: true)
            activate("C", from: "B", deadline: first + 0.15, current: "C")
            let id = try XCTUnwrap(queue.fallbackID)
            let arrival = first + (expired ? 0.11 : 0.05)
            XCTAssertFalse(queue.isUnexpectedSource("B", now: arrival))
            XCTAssertEqual(queue.needsReturn(id, current: "B", now: first + 0.18), !expired)
            XCTAssertEqual(queue.sourceForReconciliation("B"), expired ? "B" : "C")
        }
    }

    func testCoalescedFallbackCannotExtendTheDirectDeliveryDeadline() {
        let start = ProcessInfo.processInfo.systemUptime + 10
        let timeout = PrivateInputSourceSelector.deliveryTimeout
        for arrival in [0.35, 0.405] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "D", baseline: "A", pid: 1, deadline: start + timeout)
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: start + 0.06 + timeout)
            queue.begin(request, target: "B", current: "A", origin: .shortcut)
            let reply = request.perform(
                focusPID: { 1 }, now: { start + 0.06 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
            )
            queue.finish(request, current: "A", result: reply, waitForDelivery: { XCTFail() }) { _ in
                _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: start + 0.16 + timeout)
            }?()
            XCTAssertFalse(queue.isUnexpectedSource("B", now: start + 0.17))
            XCTAssertFalse(queue.isUnexpectedSource("D", now: start + 0.21))
            queue.discardPending(keepFallback: true, replacing: true)
            let retry = start + 0.25 + timeout
            let id = queue.waitForFallback(target: "C", baseline: "D", pid: 1, deadline: retry)

            // C settles the TIS fallback whether it lands during this request or after a handoff.
            var outstanding = queue.delayedSelections
            XCTAssertTrue(InputSourceSwitcher.DelayedSelection.observe("C", in: &outstanding))
            XCTAssertEqual(outstanding.map(\.deadline), [request.deadline])
            var late = queue
            XCTAssertFalse(late.isUnexpectedSource("C", now: start + 0.39))
            XCTAssertNil(late.fallbackID, "No earlier delivery is still possible")
            XCTAssertFalse(queue.isUnexpectedSource("C", now: start + 0.26))
            XCTAssertFalse(queue.isUnexpectedSource("B", now: start + arrival))
            let directStillPending = start + arrival < request.deadline
            XCTAssertEqual(queue.needsReturn(id, current: "B", now: retry), directStillPending)
            XCTAssertEqual(queue.sourceForReconciliation("B"), directStillPending ? "C" : "B")
        }
    }

    func testTimeoutRestoresADirectTargetDisplacedByAnEarlierTISSelection() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for notified in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline + 1)
            queue.begin(request, target: "C", current: "A", origin: .shortcut)
            let timeout = request.perform(
                focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    XCTAssertFalse(queue.isUnexpectedSource("C"))
                    if notified { XCTAssertFalse(queue.isUnexpectedSource("B")) }
                    return .failure(.transport(kCFMessagePortReceiveTimeout))
                }
            )
            var actual = "B"
            queue.finish(
                request, current: actual, result: timeout,
                waitForDelivery: { XCTFail("C has already arrived") }
            ) { _ in
                actual = "C"
                XCTAssertFalse(queue.shouldWaitForTIS(target: "C", baseline: "B", current: actual, pid: 1))
            }?()
            XCTAssertEqual(actual, "C")
            XCTAssertFalse(queue.isBusy)
            XCTAssertNil(queue.status.unconfirmedShortcut)
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "B")
        }
    }

    func testDirectTargetCanBeDisplacedDuringTheDeliveryWait() {
        enum Outcome: CaseIterable { case displaced, manual, cancelled, focusChanged }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for outcome in Outcome.allCases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline + 1)
            queue.begin(request, target: "C", current: "A", origin: .shortcut)
            let timeout = request.perform(
                focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in .failure(.transport(kCFMessagePortReceiveTimeout)) }
            )
            queue.finish(
                request, current: "A", result: timeout,
                waitForDelivery: {}, fallback: { _ in XCTFail("No delivery yet") }
            )?()
            XCTAssertEqual(queue.status.unconfirmedShortcut, "C")
            XCTAssertFalse(queue.isUnexpectedSource("C"))
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
            if outcome == .cancelled { queue.discardPending(current: "B") }
            let actual = outcome == .manual ? "D" : "B"
            var restored = false
            queue.finishDeliveryWait(request, current: actual, focusedPID: outcome == .focusChanged ? 2 : 1) {
                restored = true
            }?()
            XCTAssertFalse(queue.isBusy)
            XCTAssertEqual(restored, outcome == .displaced, "\(outcome)")
        }
    }

    func testTimedOutDirectConfirmationKeepsAnEarlierTISReturn() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "C", current: "A", origin: .shortcut)
        let timeout = request.perform(
            focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) },
            send: { _, _, _ in .failure(.transport(kCFMessagePortReceiveTimeout)) }
        )
        queue.finish(
            request, current: "C", result: timeout,
            trackReturn: {
                if queue.shouldWaitForTIS(target: "C", baseline: "C", current: "C", pid: 1) {
                    _ = queue.waitForFallback(target: "C", baseline: "C", pid: 1, deadline: deadline, tracking: .confirmed)
                }
            },
            waitForDelivery: { XCTFail("The source has already changed") },
            fallback: { _ in XCTFail("The activation succeeded") }
        )?()
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "B") } ?? false)
        XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
    }

    func testDirectSuccessDoesNotForgetAnEarlierGroupSelection() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "A", current: "A", origin: .shortcut)
        queue.finish(
            request, current: "A", result: .success(()),
            trackReturn: {
                _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline, tracking: .confirmed)
            },
            waitForDelivery: { XCTFail("Received a reply") }, fallback: { _ in XCTFail("Already current") }
        )?()
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "A")
    }

    func testReplacingAnUnsettledBounceProtectsBothDelayedSelections() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for target in ["C", "A"] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var temporary = InputSourceSwitcher.TemporarySelection<String>()
            _ = temporary.begin(target: "B", temporary: "A", baseline: "A", pid: 1)
            queue.carryBounce(temporary)
            temporary.cancel()
            XCTAssertTrue(queue.shouldWaitForTIS(target: target, baseline: "A", current: "A", pid: 1))
            let id = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
            for source in ["A", "B", "A"] {
                XCTAssertFalse(queue.isUnexpectedSource(source))
                XCTAssertEqual(queue.sourceForNextPress(source, focusedPID: 1) { _ in false }, target)
                XCTAssertEqual(queue.sourceForNextPress(source, focusedPID: 2) { _ in false }, source)
                XCTAssertEqual(queue.needsReturn(id, current: source), target == "A" && source == "B")
            }
            XCTAssertEqual(queue.sourceForNextPress("D", focusedPID: 1) { _ in false }, "D")
        }
    }

    func testOnlyObservedOrLiveEarlierSelectionsCanTriggerAReturn() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for observed in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let id = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline + 1)
            if observed { XCTAssertFalse(queue.isUnexpectedSource("B")) }
            XCTAssertEqual(queue.needsReturn(id, current: "B", now: deadline + 1), observed)
        }
    }

    func testMultiplePanelPressesCanBeFollowedByAHeartbeatAfterDismissal() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
        var focused = true
        var pending = true
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { "A" }, rule: { _ in nil }, select: { _, _, _ in true },
            cache: { _, _, _ in XCTFail("The underlying app has no new choice") },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { _ in focused }, panelSelectionSources: { .init(values: pending ? ["A", "B"] : []) }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
        state = Core.reduce(state, .switchInputSourceByShortcut("C", panel: 2), deps: deps)
        focused = false
        state = Core.reduce(state, .inputSourceChanged("A"), deps: deps)
        state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
        pending = false
        state = Core.reduce(state, .inputSourceChanged("C"), deps: deps)
        XCTAssertEqual(state.inputSource, "C")
        XCTAssertNil(state.panelSelection)
    }

    func testOutstandingPanelTargetSurvivesReplacingAQueuedShortcut() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
        var inFlight = true
        var cached: [String] = []
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { "A" }, rule: { _ in nil }, select: { _, _, _ in true },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { _ in inFlight }, panelSelectionSources: { .init(values: inFlight ? ["A", "B"] : []) }
        )
        for target in ["B", "C", "D", "E"] {
            state = Core.reduce(state, .switchInputSourceByShortcut(target, panel: 2), deps: deps)
        }
        // The panel loses focus before the queued choice runs. Only B was ever sent.
        inFlight = false
        state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
        XCTAssertTrue(cached.isEmpty)
        _ = Core.reduce(state, .inputSourceChanged("C"), deps: deps)
        XCTAssertEqual(cached, ["C"])
    }

    func testGroupCarriesOnlyAnAlreadySentDirectSelection() {
        for delivered in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "B", current: "A", origin: .shortcut)
            _ = request.perform(
                focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    request.cancel()
                    return delivered ? .success(()) : .failure(.rejected(-1))
                }
            )
            queue.discardPending(current: "A", keepFallback: true)
            var selected = false
            queue.enqueue(target: "A", current: "A", origin: .shortcut) {
                selected = true
                if queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 1) {
                    _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
                }
            }
            queue.finish(
                request, current: "A", result: nil,
                waitForDelivery: { XCTFail("Already completed") }, fallback: { _ in XCTFail("Cancelled") }
            )?()
            XCTAssertTrue(selected)
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, delivered ? "A" : "B")
        }
    }

    func testARepeatedDirectSelectionSurvivesTheFirstDeliveryWhileTheGroupWraps() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let cases: [(InputSourceSelectionOrigin, Bool, Bool)] = [
            (.shortcut, false, true), (.shortcut, true, true), (.automatic, true, true), (.shortcut, true, false)
        ]
        for (origin, notified, accepted) in cases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let first = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(first, target: "B", current: "A", origin: .automatic)
            _ = first.perform(
                focusPID: { 1 }, now: { deadline - 0.25 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    queue.discardPending(current: "A", keepFallback: true, replacing: true)
                    first.cancel()
                    queue.enqueue(target: "C", current: "A", origin: .shortcut) {
                        if queue.shouldWaitForTIS(target: "C", baseline: "A", current: "C", pid: 1) {
                            _ = queue.waitForFallback(
                                target: "C", baseline: "A", current: "C", pid: 1, deadline: deadline + 0.05
                            )
                        }
                    }
                    return .success(())
                }
            )
            queue.finish(first, current: "A", result: nil, waitForDelivery: { XCTFail() }) { _ in XCTFail() }?()
            XCTAssertEqual(queue.sourceForNextPress("C", focusedPID: 1) { _ in true }, "C")
            queue.discardPending(current: "C", keepFallback: true, replacing: true)

            // Both direct requests were accepted. Only one has reached the keyboard.
            let second = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline + 0.1)
            queue.begin(second, target: "B", current: "C", origin: origin)
            let reply = second.perform(
                focusPID: { 1 }, now: { deadline - 0.2 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    if notified { XCTAssertFalse(queue.isUnexpectedSource("B")) }
                    return accepted ? .success(()) : .failure(.rejected(-1))
                }
            )
            queue.finish(second, current: "B", result: reply, waitForDelivery: { XCTFail() }) { _ in
                XCTAssertFalse(accepted)
            }?()
            guard accepted else {
                XCTAssertTrue(queue.delayedSelections.isEmpty, "A rejected second call cannot arrive")
                continue
            }
            XCTAssertTrue(queue.isManualChangeDuringRestoration("C"))
            XCTAssertEqual(queue.delayedSelections.map(\.deadline), [second.deadline])

            // The next group press can be the only observation of a manual choice.
            // A rejected press cannot give the second delivery priority over it.
            var rejected = queue
            XCTAssertEqual(rejected.sourceForNextPress("F", focusedPID: 1) { _ in false }, "F")
            rejected.discardPending(keepFallback: true, replacing: true)
            XCTAssertFalse(rejected.isUnexpectedSource("B"))
            XCTAssertEqual(rejected.sourceForReconciliation("B"), "F")
            XCTAssertTrue(rejected.fallbackID.map { rejected.needsReturn($0, current: "B") } ?? false)

            var other = queue
            XCTAssertEqual(other.sourceForNextPress("F", focusedPID: 2) { _ in false }, "F")
            XCTAssertNil(other.fallbackID, "The direct request belongs to the first process")
            var expired = queue
            XCTAssertEqual(expired.sourceForNextPress("F", focusedPID: 1, now: { second.deadline }) { _ in false }, "F")
            XCTAssertNil(expired.fallbackID)

            queue.discardPending(current: "B", keepFallback: true, replacing: true)
            XCTAssertTrue(queue.shouldWaitForTIS(target: "C", baseline: "B", current: "C", pid: 1))
            let id = queue.waitForFallback(target: "C", baseline: "B", current: "C", pid: 1, deadline: deadline + 0.15)
            XCTAssertFalse(queue.isUnexpectedSource("B", now: deadline + 0.01))
            XCTAssertTrue(queue.needsReturn(id, current: "B", now: deadline + 0.15))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
            XCTAssertFalse(queue.isUnexpectedSource("C"))
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "B", "Both requests have now landed")
        }
    }

    func testDelayedTISShortcutCannotConfirmAnEarlierDirectActivation() throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var now = deadline - PrivateInputSourceSelector.deliveryTimeout
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "B", current: "A", origin: .shortcut)
        _ = request.perform(
            focusPID: { 1 }, now: { now }, connect: { _ in .success(1) },
            send: { _, _, _ in
                XCTAssertEqual(queue.sourceForNextPress("A", focusedPID: 1) { _ in true }, "B")
                queue.discardPending(current: "A", keepFallback: true, replacing: true)
                request.cancel()
                queue.enqueue(target: "C", current: "A", origin: .shortcut) {
                    if queue.shouldWaitForTIS(target: "C", baseline: "A", current: "A", pid: 1) {
                        _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline + 1)
                    }
                }
                now = deadline - 0.05
                return .failure(.transport(kCFMessagePortReceiveTimeout))
            }
        )
        queue.finish(
            request, current: "A", result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()
        let id = try XCTUnwrap(queue.fallbackID)
        XCTAssertFalse(queue.isUnexpectedSource("C", now: deadline - 0.04))
        XCTAssertFalse(queue.shouldWaitForTIS(target: "C", baseline: "C", current: "C", pid: 2))
        XCTAssertFalse(queue.needsReturn(id, current: "B", now: deadline))
        XCTAssertFalse(queue.isManualChangeDuringRestoration("B"))
        XCTAssertFalse(queue.isUnexpectedSource("B", now: deadline - 0.01))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "C")
        XCTAssertTrue(queue.needsReturn(id, current: "B", now: deadline + 1))

        // Once B has arrived, a second transition to it is a manual choice.
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "B")
    }

    func testDelayedTISShortcutCanCoalesceAnEarlierTISSelection() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let id = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "B")
        XCTAssertFalse(queue.needsReturn(id, current: "B"))
    }

    func testAnEarlierSelectionArrivingDuringTheReturnRemainsSuppressed() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let id = selection.begin(target: "C", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
        selection.reachedTarget(id)
        selection.beginReturn(id)
        for _ in 0..<3 {
            XCTAssertEqual(selection.sourceForReconciliation("B", focusedPID: 1), "C")
            XCTAssertEqual(selection.sourceForNextPress("B", focusedPID: 1), "C")
            XCTAssertTrue(selection.isPending)
        }
        XCTAssertEqual(selection.sourceForReconciliation("C", focusedPID: 1), "C")
        XCTAssertEqual(selection.sourceForNextPress("B", focusedPID: 1), "B")
    }

    func testAppCanChooseThePreviousConfirmedPanelKeyboard() {
        typealias Core = SourceReconciliationCore
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
        var focused = true
        var cached: [String] = []
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { "A" }, rule: { _ in nil }, select: { _, _, _ in true },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { _ in focused }
        )
        for target in ["B", "C"] {
            state = Core.reduce(state, .switchInputSourceByShortcut(target, panel: 2), deps: deps)
            state = Core.reduce(state, .inputSourceChanged(target), deps: deps)
        }
        focused = false
        _ = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
        XCTAssertEqual(cached, ["B"])
    }

    func testAppCanChooseThePreviousPanelKeyboardBeforeTheLatestNotification() {
        typealias Core = SourceReconciliationCore
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
        var actual = "A"
        var focus: pid_t = 2
        var cached: [String] = []
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: {
                XCTAssertFalse(queue.isUnexpectedSource(actual))
                return queue.sourceForReconciliation(actual)
            },
            rule: { _ in nil },
            select: { target, owner, _ in
                XCTAssertEqual(owner, focus)
                let baseline = actual
                actual = target
                XCTAssertFalse(queue.shouldWaitForTIS(target: target, baseline: baseline, current: actual, pid: focus))
                return true
            },
            cache: { app, source, reason in
                XCTAssertEqual(app, 1)
                XCTAssertEqual(reason, .observation)
                cached.append(source)
            },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { $0 == focus }, panelSelectionSources: { queue.panelSelectionSources },
            prepareForPanelHandback: { queue.prepareForPanelHandback() }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
        state = Core.reduce(state, .inputSourceChanged(deps.readActual()), deps: deps)
        state = Core.reduce(state, .switchInputSourceByShortcut("C", panel: 2), deps: deps)
        XCTAssertTrue(cached.isEmpty)

        // TIS already confirmed C, but its queued notification first samples the browser's B.
        focus = 1
        actual = "B"
        state = Core.reduce(state, .inputSourceChanged(deps.readActual()), deps: deps)
        XCTAssertEqual(cached, ["B"])
        XCTAssertNil(state.panelSelection)
    }

    func testAppCanChooseThePreviousPanelKeyboardAfterADeferredTISSelection() {
        typealias Core = SourceReconciliationCore
        for queued in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
            var actual = "A"
            var focus: pid_t = 2
            var cached: [String] = []
            let request = PrivateInputSourceSelector.Request(
                pid: 2, data: Data(), deadline: ProcessInfo.processInfo.systemUptime + 10
            )
            func selectTIS(_ target: String, origin: InputSourceSelectionOrigin) {
                let baseline = actual
                actual = target
                XCTAssertFalse(queue.shouldWaitForTIS(target: target, baseline: baseline, current: actual, pid: focus))
                queue.reconcileAfterDeferredSelection(accepted: true, origin: origin, temporarySelectionPending: false)
            }
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: {
                    XCTAssertFalse(queue.isUnexpectedSource(actual))
                    return queue.sourceForReconciliation(actual)
                },
                rule: { _ in nil },
                select: { target, owner, origin in
                    XCTAssertEqual(owner, focus)
                    if target == "B" {
                        actual = target
                    } else if queue.isBusy {
                        queue.discardPending(current: actual, keepFallback: true, replacing: true)
                        request.cancel()
                        queue.enqueue(target: target, current: actual, origin: origin, isStillFocused: { focus == owner }) {
                            selectTIS(target, origin: origin)
                        }
                    } else {
                        queue.begin(request, target: target, current: actual, origin: origin)
                    }
                    return true
                },
                cache: { app, source, reason in
                    XCTAssertEqual(app, 1)
                    XCTAssertEqual(reason, .observation)
                    cached.append(source)
                },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { $0 == focus }, panelSelectionSources: { queue.panelSelectionSources },
                prepareForPanelHandback: { queue.prepareForPanelHandback() }
            )
            func observe() {
                state = Core.reduce(state, .inputSourceChanged(deps.readActual()), deps: deps)
            }
            let updates = queue.reconciliationRequested.sink { observe() }
            defer { updates.cancel() }
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            observe()
            state = Core.reduce(state, .switchInputSourceByShortcut(queued ? "D" : "C", panel: 2), deps: deps)
            let result = request.perform(
                focusPID: { focus }, now: { 0 },
                connect: { _ -> Result<Int, PrivateInputSourceSelector.Failure> in
                    if queued { state = Core.reduce(state, .switchInputSourceByShortcut("C", panel: 2), deps: deps) }
                    return .failure(.noPort)
                },
                send: { _, _, _ in XCTFail("No port"); return .success(()) }
            )
            queue.finish(
                request, current: actual, result: queued ? nil : result, waitForDelivery: { XCTFail("No dispatch") }
            ) { _ in
                XCTAssertFalse(queued)
                selectTIS("C", origin: .shortcut)
            }?()
            XCTAssertEqual(actual, "C")
            XCTAssertTrue(cached.isEmpty)

            // The first TIS notification after the reply samples the browser's own B.
            focus = 1
            actual = "B"
            observe()
            XCTAssertEqual(cached, ["B"], queued ? "Queued selection" : "Direct fallback")
            XCTAssertNil(state.panelSelection)
        }
    }

    func testDeferredSelectionWaitsForPendingWorkAndReconcilesFailureOnce() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var count = 0
        let updates = queue.reconciliationRequested.sink { count += 1 }
        defer { updates.cancel() }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
        queue.reconcileAfterDeferredSelection(accepted: true, origin: .automatic, temporarySelectionPending: false)
        queue.reconcileAfterDeferredSelection(accepted: true, origin: .shortcut, temporarySelectionPending: true)
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: deadline)
        queue.reconcileAfterDeferredSelection(accepted: true, origin: .shortcut, temporarySelectionPending: false)
        queue.begin(request, target: "C", current: "A", origin: .shortcut)
        queue.reconcileAfterDeferredSelection(accepted: true, origin: .shortcut, temporarySelectionPending: false)
        XCTAssertEqual(count, 0)
        queue.finish(
            request, current: "A", result: .failure(.noPort), waitForDelivery: { XCTFail("No dispatch") }
        ) { _ in
            queue.reconcileAfterDeferredSelection(accepted: false, origin: .shortcut, temporarySelectionPending: false)
        }?()
        XCTAssertEqual(count, 1)
    }

    func testReadingAnEarlierSourceBeforeSelectingRetiresIt() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
        let id = queue.waitForFallback(target: "D", baseline: "B", current: "D", pid: 1, deadline: deadline)
        // The previous read already saw B. The second B is a new choice.
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertFalse(queue.needsReturn(id, current: "B"))
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "B")
    }

    func testSyntheticReturnDoesNotRetryAfterANewerSelection() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        func start() -> UUID {
            let id = selection.begin(target: "B", temporary: "A", baseline: "D")
            selection.reachedTarget(id)
            selection.beginReturn(id, postingShortcut: true)
            return id
        }
        let first = start()
        XCTAssertEqual(selection.sourceForReconciliation("D"), "D")
        XCTAssertFalse(selection.finishReturn(first, current: "D"))
        let second = start()
        XCTAssertFalse(selection.finishReturn(second, current: "D"), "TIS notifications can be delayed")
        let third = start()
        XCTAssertFalse(selection.finishReturn(second, current: "A"))
        XCTAssertTrue(selection.finishReturn(third, current: "A"), "Retry when the workaround did fail")
        XCTAssertFalse(selection.isPending)
        let fourth = start()
        XCTAssertEqual(selection.sourceForReconciliation("B"), "B")
        XCTAssertFalse(selection.finishReturn(fourth, current: "A"), "The user has returned to A")
    }

    func testTemporaryWindowRetryRecognizesOnlyLiveSelectionsFromTheSameRequest() {
        enum Arrival: CaseIterable { case duringSelection, notification, retry }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for arrival in Arrival.allCases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "FR", baseline: "US", pid: 1, deadline: deadline)
            let observed = arrival == .duringSelection ? "FR" : "US"
            XCTAssertTrue(queue.shouldWaitForTIS(target: "JP", baseline: "US", current: observed, pid: 1))
            let id = queue.waitForFallback(target: "JP", baseline: "US", current: observed, pid: 1, deadline: deadline)
            if arrival == .notification { XCTAssertFalse(queue.isUnexpectedSource("FR")) }
            XCTAssertTrue(queue.canRetryWindowSelection(id, original: "US", current: "FR"))
            XCTAssertFalse(queue.canRetryWindowSelection(id, original: "US", current: "DE"))
            XCTAssertFalse(queue.canRetryWindowSelection(id, original: "US", current: "JP"))
            XCTAssertFalse(queue.canRetryWindowSelection(id, original: "US", current: "FR", now: deadline))
            _ = queue.waitForFallback(target: "DE", baseline: "FR", pid: 1, deadline: deadline)
            XCTAssertFalse(queue.canRetryWindowSelection(id, original: "US", current: "FR"))
        }
    }

    func testRepeatedGroupPressKeepsTheNewCallWhenAnEarlierMatchLandsInsideTIS() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for observedInCall in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
            // The first B is visible either during the third call or just after it.
            let current = observedInCall ? "B" : "A"
            XCTAssertTrue(queue.shouldWaitForTIS(target: "B", baseline: "A", current: current, pid: 1))
            _ = queue.waitForFallback(target: "B", baseline: "A", current: current, pid: 1, deadline: deadline)
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertFalse(queue.isUnexpectedSource("A"))
            XCTAssertEqual(queue.sourceForNextPress("A", focusedPID: 1) { _ in false }, "B")

            // The fourth press returns to A. The third request can still displace it.
            XCTAssertTrue(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 1))
            let last = queue.waitForFallback(target: "A", baseline: "A", current: "A", pid: 1, deadline: deadline)
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertTrue(queue.needsReturn(last, current: "B"))
            XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "A")
            XCTAssertFalse(queue.needsReturn(last, current: "C"))
        }
    }

    func testGroupFollowsDelayedSelectionsAcrossRepeatedWraps() {
        for size in 2...8 {
            for presses in 2...(2 * size + 1) {
                var queue = InputSourceSwitcher.PrivateSelectionQueue<Int>()
                let deadline = ProcessInfo.processInfo.systemUptime + 10
                for step in 1...presses {
                    let target = step % size
                    if queue.shouldWaitForTIS(target: target, baseline: 0, current: 0, pid: 1) {
                        _ = queue.waitForFallback(target: target, baseline: 0, pid: 1, deadline: deadline)
                    }
                }
                for arrival in 1...presses {
                    let current = arrival % size
                    XCTAssertFalse(queue.isUnexpectedSource(current))
                    let next = queue.sourceForNextPress(current, focusedPID: 1) { _ in false }
                    guard next == presses % size else {
                        return XCTFail("Group of \(size), \(presses) presses, sample \(arrival) lost the last choice")
                    }
                }
            }
        }
    }

    func testTheFirstAppChoiceCanMatchAnUnsentPanelRequest() {
        typealias Core = SourceReconciliationCore
        for first in ["B", "C", "D"] {
            var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
            var inFlight = true
            var cached: [String] = []
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: { "A" }, rule: { _ in nil }, select: { _, _, _ in true },
                cache: { _, source, _ in cached.append(source) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { _ in inFlight }, panelSelectionSources: { .init(values: inFlight ? ["A", "B"] : []) }
            )
            for target in ["B", "C", "D", "E"] {
                state = Core.reduce(state, .switchInputSourceByShortcut(target, panel: 2), deps: deps)
                if target == "B" { state = Core.reduce(state, .inputSourceChanged("A"), deps: deps) }
            }
            inFlight = false
            _ = Core.reduce(state, .inputSourceChanged(first), deps: deps)
            XCTAssertEqual(cached, first == "B" ? [] : [first])
        }
    }

    func testPanelConfirmationAfterAnEarlySampleReconcilesAgain() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: 10)
        var reconciled = false
        let observation = queue.reconciliationRequested.sink { reconciled = true }
        defer { observation.cancel() }
        queue.begin(request, target: "C", current: "B", origin: .shortcut)
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        queue.finish(
            request, current: "C", result: .success(()),
            waitForDelivery: { XCTFail("Already delivered") }, fallback: { _ in XCTFail("Already current") }
        )?()
        XCTAssertTrue(reconciled)
        XCTAssertFalse(queue.isBusy)
    }

    func testARejectedRequestCannotExplainAManualChangeAfterAnotherPress() {
        for notified in [true, false] {
            for sent in [true, false] {
                var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
                let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: 10)
                queue.begin(request, target: "B", current: "A", origin: .shortcut)
                var replaced = false
                func anotherPress() {
                    request.cancel()
                    queue.discardPending(current: "A", keepFallback: true)
                    queue.enqueue(target: "C", current: "A", origin: .shortcut) { replaced = true }
                    if notified { _ = queue.isUnexpectedSource("B") }
                }
                _ = request.perform(
                    focusPID: { 1 }, now: { 0 },
                    connect: { _ in
                        if !sent { anotherPress() }
                        return .success(1)
                    },
                    send: { _, _, _ in
                        anotherPress()
                        return .failure(.rejected(-1))
                    }
                )
                queue.finish(
                    request, current: "B", result: nil,
                    waitForDelivery: { XCTFail("Cancelled") }, fallback: { _ in XCTFail("Cancelled") }
                )?()
                XCTAssertFalse(replaced, "The newer manual choice of B must win")
            }
        }
    }

    func testBounceRetiresTheSourceAlreadyObservedBeforeDispatch() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let id = selection.begin(target: "C", temporary: "A", baseline: "B", pid: 1, earlier: queue.delayedSelections)
        selection.reachedTarget(id)
        selection.beginReturn(id, postingShortcut: true)
        XCTAssertEqual(selection.sourceForReconciliation("B", focusedPID: 1), "B")
        XCTAssertFalse(selection.finishReturn(id, current: "B"))
    }

    func testRejectedGroupPressAfterObservingThePostedReturnKeepsTheNextManualChoice() throws {
        let group = try makeGroup()
        let original = group[0]
        let target = group[1]
        let id = InputSourceSwitcher.temporarySelection.begin(target: target, temporary: original, baseline: original)
        defer { InputSourceSwitcher.temporarySelection.finish(id) }
        InputSourceSwitcher.temporarySelection.reachedTarget(id)
        InputSourceSwitcher.temporarySelection.beginReturn(id, postingShortcut: true)

        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForNextPress(original, queued: target), target)
        XCTAssertTrue(InputSourceSwitcher.temporarySelection.isPending, "A queued choice is not a physical observation")

        // Only the next press sees the posted return before its notification.
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForNextPress(target), target)
        XCTAssertFalse(InputSourceSwitcher.replacePendingSelection(origin: .shortcut) { false })
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(original), original)
        XCTAssertFalse(InputSourceSwitcher.temporarySelection.finishReturn(id, current: original))
    }

    func testAConfirmedReturnExposesTheUsersSubsequentKeyboard() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let id = selection.begin(target: "B", temporary: "A", baseline: "D")
        selection.reachedTarget(id)
        selection.beginReturn(id, postingShortcut: true)
        XCTAssertEqual(selection.sourceForReconciliation("B"), "B")
        XCTAssertEqual(selection.sourceForReconciliation("A"), "A")
        XCTAssertFalse(selection.finishReturn(id, current: "A"))
    }

    func testUseDirectReturnWhenThePreviousKeyboardIsUnknown() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        for sawTarget in [false, true] {
            let id = selection.begin(target: "B", temporary: "A", baseline: "D")
            if sawTarget { selection.reachedTarget(id) }
            selection.beginReturn(id)
            XCTAssertEqual(selection.canPostReturn(id, current: "A"), sawTarget)
            XCTAssertFalse(selection.canPostReturn(id, current: "D"))
            XCTAssertTrue(selection.finishReturn(id, current: "A"))
            XCTAssertFalse(selection.isPending)
        }
        let id = selection.begin(target: "B", temporary: "A", baseline: "D")
        selection.beginReturn(id)
        XCTAssertFalse(selection.finishReturn(id, current: "D"), "A manual choice after A must win")
    }

    func testUnsentDuplicateDoesNotDiscardAQueuedChoiceAfterEarlierDelivery() {
        for notified in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "B", current: "A", origin: .shortcut)
            var selected = false
            _ = request.perform(
                focusPID: { 1 }, now: { 0 },
                connect: { _ in
                    request.cancel()
                    queue.discardPending(current: "A", keepFallback: true)
                    queue.enqueue(target: "A", current: "A", origin: .shortcut) { selected = true }
                    if notified { XCTAssertFalse(queue.isUnexpectedSource("B")) }
                    return .success(1)
                },
                send: { _, _, _ in XCTFail("Cancelled during lookup"); return .success(()) }
            )
            queue.finish(
                request, current: "B", result: nil,
                waitForDelivery: { XCTFail("Cancelled") }, fallback: { _ in XCTFail("Cancelled") }
            )?()
            XCTAssertTrue(selected, "The first request had already selected B")
        }
    }

    func testBounceRetiresOnlyTheDeliveredPrefixOfRepeatedSelections() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for baseline in ["A", "C"] {
            for repeated in [true, false] {
                var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
                var selection = InputSourceSwitcher.TemporarySelection<String>()
                let sequence = repeated ? ["B", "C", "B"] : ["B", "C"]
                for target in sequence {
                    _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
                }
                let id = selection.begin(
                    target: "D", temporary: "A", baseline: baseline, pid: 1, earlier: queue.delayedSelections
                )
                selection.reachedTarget(id)
                selection.beginReturn(id)
                if baseline == "A" {
                    for sample in sequence {
                        for _ in 0..<2 {
                            XCTAssertEqual(selection.sourceForReconciliation(sample, focusedPID: 1), "D")
                            XCTAssertEqual(selection.sourceForNextPress(sample, focusedPID: 1), "D")
                        }
                    }
                    XCTAssertTrue(selection.isPending)
                } else {
                    let result = selection.sourceForReconciliation("B", focusedPID: 1)
                    XCTAssertEqual(result, repeated ? "D" : "B")
                    XCTAssertEqual(selection.finishReturn(id, current: "B"), repeated)
                }
            }
        }
    }

    func testDirectReturnRetainsTheTemporaryCallUntilItLands() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var bounce = InputSourceSwitcher.TemporarySelection<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let id = bounce.begin(target: "B", temporary: "A", baseline: "A", pid: 1)
        XCTAssertFalse(bounce.canPostReturn(id, current: "A"))
        XCTAssertTrue(queue.finishBounce(&bounce, id: id, current: "A"))
        XCTAssertTrue(queue.shouldWaitForTIS(target: "B", baseline: "A", current: "B", pid: 1))
        let retry = queue.waitForFallback(target: "B", baseline: "A", current: "B", pid: 1, deadline: deadline)
        XCTAssertFalse(queue.isUnexpectedSource("A"))
        XCTAssertTrue(queue.needsReturn(retry, current: "A"))
        XCTAssertEqual(queue.sourceForNextPress("A", focusedPID: 1) { _ in false }, "B")
    }

    func testUndeliveredPanelSelectionDoesNotHideAManualChoiceOnDismissal() {
        typealias Core = SourceReconciliationCore
        let cases: [(Bool, Bool?)] = [(false, nil), (false, true), (false, false), (true, true), (true, false)]
        for (delivered, observedInPanel) in cases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
            let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: 1)
            var focused = true
            var cache = [String]()
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: { "A" }, rule: { _ in nil },
                select: { target, _, origin in
                    if queue.isBusy {
                        request.cancel()
                        queue.discardPending(current: "A", keepFallback: true)
                        queue.enqueue(target: target, current: "A", origin: origin, isStillFocused: { focused }) {
                            XCTFail("The panel closed before C was dispatched")
                        }
                    } else {
                        queue.begin(request, target: target, current: "A", origin: origin)
                    }
                    return true
                },
                cache: { _, source, _ in cache.append(source) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { _ in focused }, panelSelectionSources: { queue.panelSelectionSources }
            )
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            _ = request.perform(
                focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    state = Core.reduce(state, .switchInputSourceByShortcut("C", panel: 2), deps: deps)
                    if let observedInPanel {
                        focused = observedInPanel
                        XCTAssertFalse(queue.isUnexpectedSource("B"))
                        let published = queue.sourceForReconciliation("B")
                        state = Core.reduce(state, .inputSourceChanged(published), deps: deps)
                    }
                    focused = false
                    if observedInPanel == true {
                        // A second observation after dismissal cannot move the
                        // first one into the underlying app's history.
                        XCTAssertFalse(queue.isUnexpectedSource("B"))
                        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation("B")), deps: deps)
                    }
                    return delivered ? .success(()) : .failure(.rejected(-1))
                }
            )
            queue.finish(
                request, current: "B", result: nil,
                waitForDelivery: { XCTFail("Cancelled") }, fallback: { _ in XCTFail("Cancelled") }
            )?()
            state = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
            _ = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
            XCTAssertEqual(cache, delivered || observedInPanel == true ? [] : ["B"])
        }
    }

    func testBounceCanReuseAnEarlierTargetAndTheOriginalTemporaryLayout() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let sequence = ["B", "A", "B", "A"]
        for target in sequence {
            _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
        }
        var bounce = InputSourceSwitcher.TemporarySelection<String>()
        let id = bounce.begin(target: "B", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
        bounce.reachedTarget(id)
        bounce.beginReturn(id)
        for source in sequence {
            XCTAssertEqual(bounce.sourceForReconciliation(source, focusedPID: 1), "B")
            XCTAssertTrue(bounce.isPending)
        }
        XCTAssertEqual(bounce.sourceForReconciliation("B", focusedPID: 1), "B")
        XCTAssertFalse(bounce.isPending)
    }

    func testRepeatedBaselineAtBounceHandoffKeepsTheNextGroupCycle() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for observed in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            for target in ["B", "C", "B", "D"] {
                _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
            }
            if observed { XCTAssertFalse(queue.isUnexpectedSource("B")) }
            var bounce = InputSourceSwitcher.TemporarySelection<String>()
            let id = bounce.begin(target: "E", temporary: "A", baseline: "B", pid: 1, earlier: queue.delayedSelections)
            for actual in ["B", "C", "C", "B", "D", "A"] {
                XCTAssertEqual(bounce.sourceForReconciliation(actual, focusedPID: 1), "E")
                XCTAssertEqual(bounce.sourceForNextPress(actual, focusedPID: 1), "E")
            }
            XCTAssertTrue(bounce.finishReturn(id, current: "A"))
        }
    }

    func testManualChoiceDuringBounceSurvivesAnEarlierDelayedSelection() throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let first = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        var bounce = InputSourceSwitcher.TemporarySelection<String>()
        let id = bounce.begin(target: "C", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
        _ = queue.finishFallback(first)
        bounce.reachedTarget(id)
        bounce.beginReturn(id)
        for source in ["A", "B", "C"] {
            XCTAssertNil(queue.protectManualBounceChoice(&bounce, current: source, pid: 1))
        }
        XCTAssertNil(queue.protectManualBounceChoice(&bounce, current: "D", pid: 2))
        XCTAssertTrue(bounce.isPending)
        let retry = try XCTUnwrap(queue.protectManualBounceChoice(&bounce, current: "D", pid: 1))
        XCTAssertFalse(bounce.isPending)
        XCTAssertFalse(queue.finishBounce(&bounce, id: id, current: "A"))
        XCTAssertFalse(queue.needsReturn(retry, current: "D"))
        XCTAssertFalse(queue.needsReturn(retry, current: "E"))
        XCTAssertTrue(queue.needsReturn(retry, current: "B"))
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "D")
        XCTAssertTrue(queue.needsReturn(retry, current: "B"))
    }

    func testManualChoiceSurvivesBothOrdersOfOutstandingBounceCalls() throws {
        for order in [["A", "B"], ["B", "A"]] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            let first = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            var bounce = InputSourceSwitcher.TemporarySelection<String>()
            let id = bounce.begin(target: "C", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
            _ = queue.finishFallback(first)
            bounce.reachedTarget(id)
            let retry = try XCTUnwrap(queue.protectManualBounceChoice(&bounce, current: "D", pid: 1))
            for actual in order {
                XCTAssertFalse(queue.isUnexpectedSource(actual))
                XCTAssertEqual(queue.sourceForReconciliation(actual), "D")
                XCTAssertTrue(queue.needsReturn(retry, current: actual))
            }
            XCTAssertFalse(queue.isUnexpectedSource("E"))
            XCTAssertFalse(queue.needsReturn(retry, current: "E"))
        }
    }

    func testAnEarlierDuplicateTargetCannotUndoAManualChoiceAfterThePostedReturn() {
        var previous = InputSourceSwitcher.TemporarySelection<String>()
        _ = previous.begin(target: "B", temporary: "A", baseline: "C", pid: 1)
        XCTAssertEqual(previous.sourceForReconciliation("A", focusedPID: 1), "B")
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        queue.carryBounce(previous)
        var bounce = InputSourceSwitcher.TemporarySelection<String>()
        let id = bounce.begin(target: "B", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
        bounce.reachedTarget(id)
        bounce.beginReturn(id)
        XCTAssertTrue(bounce.canPostReturn(id, current: "A"))
        bounce.beginReturn(id, postingShortcut: true)
        XCTAssertEqual(bounce.sourceForReconciliation("B", focusedPID: 1), "B")
        XCTAssertFalse(bounce.isPending)
        XCTAssertEqual(bounce.sourceForNextPress("A", focusedPID: 1), "A")
        XCTAssertEqual(bounce.sourceForReconciliation("A", focusedPID: 1), "A")
        XCTAssertFalse(bounce.finishReturn(id, current: "A"))
    }

    func testDirectReleaseDoesNotRetireTheSameGroupSourceAgainAtHandoff() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for target in ["B", "A", "B"] {
            _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
        }
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "C", current: "A", origin: .shortcut)
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        request.cancel()
        queue.discardPending(current: "B", keepFallback: true)
        queue.enqueue(target: "D", current: "B", origin: .shortcut) { }
        queue.release(request, current: "B")?()
        let next = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(next, target: "D", current: "B", origin: .shortcut)
        for delayed in ["A", "B"] {
            XCTAssertFalse(queue.isUnexpectedSource(delayed))
            XCTAssertEqual(queue.sourceForReconciliation(delayed), "D")
        }
    }

    func testUndispatchedPanelShortcutKeepsTheFirstChoiceWithItsOwner() {
        typealias Core = SourceReconciliationCore
        enum When: CaseIterable { case inPanel, afterDismissal, afterReply }
        for when in When.allCases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
            let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: 10)
            var focused = true
            var actual = "A"
            var cached: [String] = []
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: { actual }, rule: { _ in nil },
                select: { target, _, origin in
                    queue.begin(request, target: target, current: actual, origin: origin)
                    return true
                },
                cache: { _, keyboard, _ in cached.append(keyboard) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { _ in focused }, panelSelectionSources: { queue.panelSelectionSources }
            )
            func observe() {
                _ = queue.isUnexpectedSource(actual)
                state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps)
            }
            let updates = queue.reconciliationRequested.sink { observe() }
            defer { updates.cancel() }
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            _ = request.perform(
                focusPID: { focused ? 2 : 1 }, now: { 0 },
                connect: { _ in
                    if when == .inPanel {
                        actual = "B"
                        observe()
                    }
                    focused = false
                    if when == .afterDismissal { actual = "B" }
                    return .success(1)
                },
                send: { _, _, _ in
                    XCTFail("The panel was dismissed during lookup")
                    return .success(())
                }
            )
            XCTAssertTrue(request.finishedWithoutDelivery)
            queue.finish(
                request, current: actual, result: nil,
                waitForDelivery: { XCTFail("Not sent") }, fallback: { _ in XCTFail("Focus moved") }
            )?()
            XCTAssertEqual(state.inputSource, actual)
            actual = "B"
            observe()
            observe()
            XCTAssertEqual(cached, when == .inPanel ? [] : ["B"])
        }
    }

    func testReturningToTheInitialKeyboardAfterADelayedChangeIsManual() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(
            target: "B", baseline: "A", pid: 1, deadline: ProcessInfo.processInfo.systemUptime + 10
        )
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let id = selection.begin(target: "C", temporary: "D", baseline: "A", pid: 1, earlier: queue.delayedSelections)
        XCTAssertEqual(selection.sourceForReconciliation("A", focusedPID: 1), "C")
        XCTAssertEqual(selection.sourceForReconciliation("B", focusedPID: 1), "C")
        // The next key press or completion can precede the notification for A.
        XCTAssertEqual(selection.sourceForNextPress("A", focusedPID: 1), "A")
        XCTAssertFalse(selection.finishReturn(id, current: "A"))
    }

    func testPostingTheReturnDoesNotConsumeAnotherTemporaryKeyboardReading() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for observed in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            for target in ["B", "A", "C", "A"] {
                _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
            }
            var bounce = InputSourceSwitcher.TemporarySelection<String>()
            let id = bounce.begin(target: "D", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
            bounce.reachedTarget(id)
            bounce.beginReturn(id)
            if observed {
                XCTAssertEqual(bounce.sourceForReconciliation("B", focusedPID: 1), "D")
                XCTAssertEqual(bounce.sourceForReconciliation("A", focusedPID: 1), "D")
            }
            bounce.beginReturn(id, postingShortcut: true)
            let samples = observed ? ["A", "C", "A"] : ["A", "B", "A", "C", "A"]
            for sample in samples {
                XCTAssertEqual(bounce.sourceForReconciliation(sample, focusedPID: 1), "D")
                XCTAssertEqual(bounce.sourceForNextPress(sample, focusedPID: 1), "D")
            }
            XCTAssertTrue(bounce.finishReturn(id, current: "A"))
        }
    }

    func testChoosingTheTemporaryKeyboardAfterAnInterruptionIsManualUnlessStillPending() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for stillPending in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let targets = stillPending ? ["B", "C", "A"] : ["B", "C"]
            for target in targets {
                _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
            }
            var bounce = InputSourceSwitcher.TemporarySelection<String>()
            let id = bounce.begin(target: "B", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
            bounce.reachedTarget(id)
            bounce.beginReturn(id, postingShortcut: true)
            XCTAssertEqual(bounce.sourceForReconciliation("B", focusedPID: 1), "B")
            var notified = bounce
            let expected = stillPending ? "B" : "A"
            XCTAssertEqual(notified.sourceForReconciliation("A", focusedPID: 1), expected)
            XCTAssertEqual(bounce.sourceForNextPress("A", focusedPID: 1), expected)
            XCTAssertEqual(bounce.finishReturn(id, current: "A"), stillPending)
        }
    }

    func testDismissingAPanelDropsUnsentChoicesButKeepsEarlierDeliveries() {
        typealias Core = SourceReconciliationCore
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        enum Choice: CaseIterable { case inPanel, beforeReply, duringReply, afterReply, afterDelivery, sent }
        for earlier in [[], ["B"], ["B", "D"]] {
            for queued in [false, true] {
                for timing in Choice.allCases {
                    let directChoice = timing == .sent ? "G" : "C"
                    let choice = queued ? "E" : directChoice
                    var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
                    var state = Core.Snapshot<pid_t, String, String>(
                        appKind: 1, inputSource: "A", inputSourceChangeReason: "system"
                    )
                    var focused = true
                    var cached: [String] = []
                    var actual = "A"
                    let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
                    let deps = Core.Dependencies<pid_t, String, String>(
                        readActual: { actual }, rule: { _ in nil },
                        select: { target, _, origin in
                            if earlier.contains(target) {
                                _ = queue.waitForFallback(target: target, baseline: actual, pid: 2, deadline: deadline)
                            } else if queue.isBusy {
                                queue.discardPending(current: actual, keepFallback: true)
                                request.cancel()
                                queue.enqueue(target: target, current: actual, origin: origin, isStillFocused: { focused }) {
                                    XCTFail("The panel closed before dispatch")
                                }
                            } else {
                                queue.begin(request, target: target, current: actual, origin: origin)
                            }
                            return true
                        },
                        cache: { _, keyboard, _ in cached.append(keyboard) },
                        noChanges: "none", system: "system", shortcut: "shortcut",
                        isPanelFocused: { _ in focused }, panelSelectionSources: { queue.panelSelectionSources },
                        pendingShortcut: { queue.pendingShortcut }
                    )
                    func press(_ key: String) {
                        state = Core.reduce(state, .switchInputSourceByShortcut(key, panel: 2), deps: deps)
                    }
                    func observe(_ key: String) {
                        actual = key
                        if queue.isUnexpectedSource(key) {
                            queue.discardPending()
                            request.cancel()
                            let owner = focused
                            queue.enqueue(target: key, current: key, isStillFocused: { focused == owner }) { }
                        }
                        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(key)), deps: deps)
                    }
                    let updates = queue.reconciliationRequested.sink { observe(actual) }
                    defer { updates.cancel() }
                    earlier.forEach(press)
                    press("C")
                    _ = request.perform(
                        focusPID: { focused ? 2 : 1 }, now: { 0 },
                        connect: { _ in
                            if timing == .sent { return .success(1) }
                            if queued { press("E") }
                            if timing == .inPanel { observe(choice) }
                            focused = false
                            if timing == .beforeReply { observe(choice) }
                            if timing == .duringReply { actual = choice }
                            return .success(1)
                        },
                        send: { _, _, _ in
                            XCTAssertEqual(timing, .sent)
                            if queued { press("E") }
                            focused = false
                            return .success(())
                        }
                    )
                    queue.finish(
                        request, current: actual, result: nil,
                        waitForDelivery: { XCTFail("Not sent") }, fallback: { _ in XCTFail("Not focused") }
                    )?()
                    XCTAssertEqual(state.inputSource, actual)
                    if timing == .afterReply || timing == .sent { observe(choice) }
                    for delayed in earlier + (timing == .sent ? ["C"] : []) {
                        observe(delayed)
                        observe(delayed)
                    }
                    if timing == .afterDelivery { observe(choice) }
                    let expected = timing == .inPanel ? [] : [choice]
                    XCTAssertEqual(cached, expected, "Choice \(timing) after \(earlier)")
                    observe("F")
                    observe("B")
                    XCTAssertEqual(cached, expected + ["F", "B"])
                }
            }
        }
    }

    func testFirstReadingAtEnqueueCanConfirmAnIssuedRequest() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for beforeSending in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "B", current: "A", origin: .shortcut)
            _ = request.perform(
                focusPID: { 1 }, now: { 0 },
                connect: { _ in
                    if beforeSending { XCTAssertFalse(queue.isUnexpectedSource("B")) }
                    return .success(1)
                },
                send: { _, _, _ in
                    if beforeSending {
                        XCTAssertTrue(queue.isUnexpectedSource("D"))
                        queue.discardPending()
                        queue.enqueue(
                            target: "D", current: "D", recheck: { "D" }, protect: { _ in }
                        ) { XCTFail() }
                    } else {
                        queue.discardPending(current: "A", keepFallback: true)
                        queue.enqueue(target: "C", current: "B", origin: .shortcut) { XCTFail() }
                    }
                    request.cancel()
                    return .success(())
                }
            )
            queue.finish(
                request, current: "D", result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            XCTAssertEqual(queue.delayedSelections.map(\.target), beforeSending ? ["B"] : [])
        }
    }

    func testAutomaticCancellationRetainsEarlierSelections() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for contextChanged in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "C", current: "A", origin: .automatic)
            if contextChanged {
                XCTAssertTrue(queue.prepareForContextChange(current: "A", focusedPID: 1).pending)
            } else {
                XCTAssertTrue(queue.isUnexpectedSource("D"))
                queue.discardPending()
            }
            XCTAssertEqual(queue.delayedSelections.map(\.target), ["B"])
            let next = contextChanged ? "A" : "D"
            queue.enqueue(target: next, current: next, recheck: { next }, protect: { _ in }) { XCTFail() }
            queue.finish(
                request, current: next, result: nil,
                waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            XCTAssertTrue(queue.shouldWaitForTIS(target: next, baseline: next, current: next, pid: 1))
        }
    }

    func testRestoringManualChoiceStillAccountsForASecondOutstandingRequest() {
        // Notifications read the latest keyboard. The restoration may
        // happen entirely between two reads, including inside TISSelect.
        for (immediate, observed) in [("B", true), ("B", false), ("C", false), ("D", true)] {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "C", current: "A", origin: .shortcut)
            _ = request.perform(
                focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    XCTAssertTrue(queue.isUnexpectedSource("D"))
                    request.cancel()
                    queue.discardPending()
                    queue.enqueue(
                        target: "D", current: "D", recheck: { queue.recheckBeforeRestoration("B") },
                        protect: { _ in XCTFail("B requires a restoration") }
                    ) {
                        queue.trackRestoration("D", pid: 1)
                        if let baseline = queue.restorationBaseline(for: "D", pid: 1) {
                            _ = queue.waitForFallback(
                                target: "D", baseline: baseline, current: immediate, pid: 1, deadline: deadline, tracking: .manual
                            )
                        }
                    }
                    return .success(())
                }
            )
            queue.finish(
                request, current: "B", result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            if observed { XCTAssertFalse(queue.isUnexpectedSource("D")) }
            XCTAssertFalse(queue.isUnexpectedSource("C"))
            XCTAssertEqual(queue.sourceForReconciliation("C"), "D")
            XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "C") } ?? false)
        }
    }

    func testImmediatePaneSelectionStillProtectsAgainstADispatchedGroupReturn() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let old = queue.waitForFallback(target: "A", baseline: "A", current: "B", pid: 1, deadline: deadline)
        queue.discardPending(replacing: true)
        XCTAssertFalse(queue.shouldWaitForTIS(target: "C", baseline: "B", current: "C", pid: 2))
        if queue.shouldWaitForTIS(target: "C", baseline: "B", current: "C", pid: 1) {
            _ = queue.waitForFallback(target: "C", baseline: "B", current: "C", pid: 1, deadline: deadline)
        }
        _ = queue.finishFallback(old)
        XCTAssertFalse(queue.isUnexpectedSource("A"))
        XCTAssertEqual(queue.sourceForReconciliation("A"), "C")
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "A") } ?? false)
    }

    func testWriterReappliesItsRuleWhenThePhysicalKeyboardIsStillWrong() {
        typealias Core = SourceReconciliationCore
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        XCTAssertFalse(queue.isUnexpectedSource("D"))
        let manual = queue.waitForFallback(target: "D", baseline: "D", pid: 1, deadline: deadline, tracking: .manual)
        XCTAssertFalse(queue.isUnexpectedSource("B"))

        // The delayed group selection has arrived. The manual return still
        // displays D, but the new writer needs to switch from B immediately.
        var selections: [String] = []
        let deps = Core.Dependencies<Int, String, String>(
            readActual: { queue.sourceForReconciliation("B") },
            rule: { _ in ("D", "pane") },
            select: { target, _, _ in
                queue.discardPending(replacing: true)
                selections.append(target)
                // The plain layout was accepted, but TIS still reports B.
                if queue.needsDeliveryTracking,
                   queue.shouldWaitForTIS(target: target, baseline: "B", current: "B", pid: 1) {
                    _ = queue.waitForFallback(target: target, baseline: "B", pid: 1, deadline: deadline)
                }
                _ = queue.finishFallback(manual)
                return true
            },
            cache: { _, _, _ in },
            noChanges: "none", system: "system", shortcut: "shortcut",
            prepareForContextChange: { queue.prepareForContextChange(current: "B", focusedPID: 1) }
        )
        let state = Core.Snapshot<Int, String, String>(appKind: 1, inputSource: "D", inputSourceChangeReason: "system")
        let next = Core.reduce(state, .appChanged(2), deps: deps)
        XCTAssertEqual(next.inputSource, "D")
        XCTAssertEqual(selections, ["D"])
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "D")
        XCTAssertFalse(queue.isUnexpectedSource("D"))
        XCTAssertEqual(queue.sourceForNextPress("A", focusedPID: 1) { _ in false }, "A")
    }

    func testGroupPressConsumesTheFirstLiveOccurrenceOfARepeatedLayout() {
        let time = ProcessInfo.processInfo.systemUptime + 10
        for expired in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: time)
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: time + 2)
            _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: time + 3)
            // If the first B has expired, this read must consume the second one.
            let next = queue.sourceForNextPress("B", focusedPID: 1, now: { expired ? time + 1 : time - 1 }) { _ in false }
            XCTAssertEqual(next, "C")
            XCTAssertEqual(queue.delayedSelections.map(\.target), expired ? ["C"] : ["B", "C"])

            queue.discardPending(keepFallback: true, replacing: true)
            let id = queue.waitForFallback(target: "D", baseline: "B", current: "D", pid: 1, deadline: time + 4)
            XCTAssertEqual(queue.needsReturn(id, current: "B", now: time + 1), !expired)
        }
    }

    func testGroupPressKeepsUnseenCallsWhenTheProtectedLayoutReturnsBeforePreflight() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
        _ = queue.waitForFallback(target: "D", baseline: "A", current: "D", pid: 1, deadline: deadline)
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForNextPress("D", focusedPID: 1) { _ in false }, "D")
        queue.discardPending(keepFallback: true, replacing: true)
        XCTAssertTrue(queue.shouldWaitForTIS(target: "E", baseline: "D", current: "E", pid: 1))
        let id = queue.waitForFallback(target: "E", baseline: "D", current: "E", pid: 1, deadline: deadline)
        XCTAssertEqual(queue.delayedSelections.map(\.target), ["C"])
        XCTAssertTrue(queue.needsReturn(id, current: "C"))
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        XCTAssertEqual(queue.sourceForReconciliation("C"), "E")
    }

    func testRejectedGroupPressProtectsTheManualKeyboardBeforeItsNotification() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let original = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        // The group samples F before its notification. The attempted selection fails.
        var timer: UUID?
        let sample = queue.sourceForNextPress("F", focusedPID: 1, protectManual: { id, source, pid in
            XCTAssertEqual(source, "F")
            XCTAssertEqual(pid, 1)
            timer = id
        }) { _ in false }
        XCTAssertEqual(sample, "F")
        queue.discardPending(keepFallback: true, replacing: true)
        XCTAssertFalse(queue.finishFallback(original))
        XCTAssertNotNil(timer)
        XCTAssertEqual(queue.fallbackID, timer)
        XCTAssertTrue(queue.hasManualReturn)
        XCTAssertFalse(queue.isUnexpectedSource("F"))
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "F")
        XCTAssertTrue(timer.map { queue.needsReturn($0, current: "B") } ?? false)
    }

    func testRejectedGroupPressPreservesAManualReturnToTheOriginalLayout() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        XCTAssertEqual(queue.sourceForNextPress("F", focusedPID: 1) { _ in false }, "F")
        queue.discardPending(keepFallback: true, replacing: true)
        // The user returns to A before the notification for F is delivered.
        let manual = queue.isManualChangeDuringRestoration("A")
        XCTAssertTrue(manual)
        XCTAssertFalse(queue.isUnexpectedSource("A"))
        if manual {
            _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline, tracking: .manual)
        }
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "A")
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "B") } ?? false)
    }

    func testDelayedGroupReplacementProtectsAgainstCallsFromBeforeAManualChange() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for replacementFirst in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertEqual(queue.sourceForNextPress("F", focusedPID: 1) { _ in false }, "F")
            queue.discardPending(keepFallback: true, replacing: true)
            let id = queue.waitForFallback(target: "C", baseline: "F", pid: 1, deadline: deadline)
            if replacementFirst { _ = queue.isUnexpectedSource("C") }
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
            if replacementFirst {
                XCTAssertTrue(queue.needsReturn(id, current: "B"))
            } else {
                XCTAssertFalse(queue.isUnexpectedSource("C"))
                XCTAssertFalse(queue.needsReturn(id, current: "B"))
            }
        }
    }

    func testAnExternalPreflightSeparatesTwoReadingsOfTheSameLayout() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for preflight in ["A", "F"] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertEqual(queue.sourceForNextPress(preflight, focusedPID: 1) { _ in false }, preflight)
            queue.discardPending(keepFallback: true, replacing: true)
            // Only F → A proves the group's pending return has arrived.
            let id = queue.waitForFallback(target: "B", baseline: "A", current: "B", pid: 1, deadline: deadline)
            XCTAssertEqual(queue.needsReturn(id, current: "A"), preflight == "A")
            XCTAssertFalse(queue.isUnexpectedSource("A"))
            XCTAssertEqual(queue.sourceForReconciliation("A"), preflight == "A" ? "B" : "A")
        }
    }

    func testGroupReadDuringDirectActivationCountsEachDeliveryOnlyOnce() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for arrived in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            let direct = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(direct, target: "C", current: "A", origin: .shortcut)
            XCTAssertEqual(queue.sourceForNextPress(arrived ? "B" : "A", focusedPID: 1) { _ in true }, "C")
            queue.discardPending(current: "C", keepFallback: true, replacing: true)
            var dispatched = false
            queue.enqueue(target: "D", current: "C", origin: .shortcut) { dispatched = true }
            XCTAssertFalse(dispatched)
            queue.release(direct, current: "C")?()
            XCTAssertTrue(dispatched)
            XCTAssertEqual(queue.shouldWaitForTIS(target: "D", baseline: "C", current: "D", pid: 1), !arrived)
            if queue.shouldWaitForTIS(target: "D", baseline: "C", current: "D", pid: 1) {
                _ = queue.waitForFallback(target: "D", baseline: "C", current: "D", pid: 1, deadline: deadline)
            }
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), arrived ? "B" : "D")
        }
    }

    func testGroupPressKeepsUnseenCallsWhenTheProtectedLayoutReappears() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for baseline in ["D", "F"] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
            _ = queue.waitForFallback(target: "D", baseline: "A", current: "D", pid: 1, deadline: deadline)
            XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "D")
            // D or an unrelated keyboard appears between the group read and dispatch.
            queue.discardPending(keepFallback: true, replacing: true)
            XCTAssertTrue(queue.shouldWaitForTIS(target: "E", baseline: baseline, current: "E", pid: 1))
            let id = queue.waitForFallback(target: "E", baseline: baseline, current: "E", pid: 1, deadline: deadline)
            XCTAssertEqual(queue.delayedSelections.map(\.target), ["C"])
            XCTAssertFalse(queue.needsReturn(id, current: "B"))
            XCTAssertTrue(queue.needsReturn(id, current: "C"))
            XCTAssertFalse(queue.isUnexpectedSource("C"))
            XCTAssertEqual(queue.sourceForReconciliation("C"), "E")
        }
    }

    func testGroupPressRetiresOnlyADeliveryItActuallyObserved() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for arrived in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "D", baseline: "B", pid: 1, deadline: deadline)
            // The group moves on from D in either case. Only a physical
            // reading of D confirms that the first switch has landed.
            let preflight = arrived ? "D" : "B"
            XCTAssertEqual(queue.sourceForNextPress(preflight, focusedPID: 1) { _ in false }, "D")
            queue.discardPending(keepFallback: true, replacing: true)
            // An unrelated F appears before dispatch. C lands immediately.
            if queue.shouldWaitForTIS(target: "C", baseline: "F", current: "C", pid: 1) {
                _ = queue.waitForFallback(target: "C", baseline: "F", current: "C", pid: 1, deadline: deadline)
            }
            let timer = queue.fallbackID
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            XCTAssertEqual(timer.map { queue.needsReturn($0, current: "D") } ?? false, !arrived)
            XCTAssertEqual(queue.sourceForNextPress("D", focusedPID: 1) { _ in false }, arrived ? "D" : "C")
        }
    }

    func testAcceptedWriterProtectsItsLayoutAcrossAnInterveningKeyboardChange() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for target in ["F", "C"] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "D", baseline: "B", pid: 1, deadline: deadline)
            queue.discardPending(replacing: true)

            // The preflight read saw B, but an external change to F landed
            // before dispatch. The writer succeeds immediately, even for F.
            XCTAssertTrue(queue.shouldWaitForTIS(target: target, baseline: "F", current: target, pid: 1))
            let id = queue.waitForFallback(
                target: target, baseline: "F", current: target, pid: 1, deadline: deadline
            )
            XCTAssertTrue(queue.needsReturn(id, current: "D"))
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            XCTAssertTrue(queue.needsReturn(id, current: "D"))
            XCTAssertEqual(queue.sourceForNextPress("D", focusedPID: 1) { _ in false }, target)
            XCTAssertFalse(queue.needsReturn(id, current: "E"))
        }
    }

    func testRejectedWriterKeepsAnAcceptedLayoutUntilItArrives() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "D", baseline: "B", pid: 1, deadline: deadline)

        // A second command from the same writer fails before dispatch.
        // The first selection can still land while the user cycles the group.
        queue.discardPending(replacing: true)
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "D")
        XCTAssertFalse(queue.isUnexpectedSource("D"))
        XCTAssertTrue(queue.delayedSelections.isEmpty)
        XCTAssertFalse(queue.isManualChangeDuringRestoration("F"))
        XCTAssertFalse(queue.isUnexpectedSource("F"))
        XCTAssertFalse(queue.isUnexpectedSource("D"))
        XCTAssertEqual(queue.sourceForReconciliation("D"), "D")
    }

    func testWriterChangesKeepAManualReturnOnlyInTheFocusedApp() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for pid: pid_t in [1, 2] {
            for accepted in [false, true] {
                for arrived in [false, true] {
                    var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
                    _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
                    XCTAssertFalse(queue.isUnexpectedSource("D"))
                    let manual = queue.waitForFallback(
                        target: "D", baseline: "D", pid: 1, deadline: deadline, tracking: .manual
                    )
                    let current = arrived ? "B" : "D"
                    if arrived { XCTAssertFalse(queue.isUnexpectedSource(current)) }
                    _ = queue.prepareForContextChange(current: current, focusedPID: pid)
                    queue.discardPending(replacing: true)
                    if accepted {
                        if queue.shouldWaitForTIS(target: "C", baseline: current, current: current, pid: pid) {
                            _ = queue.waitForFallback(target: "C", baseline: current, pid: pid, deadline: deadline)
                        }
                        _ = queue.finishFallback(manual)
                    }
                    XCTAssertEqual(queue.fallbackID == manual, pid == 1 && !accepted)
                    if pid == 1 {
                        XCTAssertFalse(queue.isUnexpectedSource("B"))
                        XCTAssertEqual(queue.sourceForReconciliation("B"), accepted ? "C" : "D")
                        XCTAssertEqual(queue.needsReturn(manual, current: "B"), !accepted)
                    }
                }
            }
        }
    }

    func testManualReturnSurvivesARejectedAutomaticReplacement() {
        for accepted in [false, true] {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertTrue(queue.isManualChangeDuringRestoration("D"))
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            let manual = queue.waitForFallback(
                target: "D", baseline: "D", pid: 1, deadline: deadline, tracking: .manual
            )
            XCTAssertEqual(queue.delayedSelections.map(\.target), ["B"])
            queue.discardPending(replacing: true)
            if accepted {
                _ = queue.waitForFallback(target: "C", baseline: "D", pid: 1, deadline: deadline)
                _ = queue.finishFallback(manual)
            }
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), accepted ? "C" : "D")
            XCTAssertEqual(queue.needsReturn(manual, current: "B"), !accepted)
        }
    }

    func testRejectedPaneCommandRetainsTheTemporaryKeyboardReturn() throws {
        let group = try makeGroup()
        let id = InputSourceSwitcher.temporarySelection.begin(target: group[1], temporary: group[0])
        defer { InputSourceSwitcher.temporarySelection.finish(id) }
        XCTAssertFalse(InputSourceSwitcher.replacePendingSelection(origin: .automatic) {
            XCTAssertTrue(InputSourceSwitcher.isLayoutChangeInProgress)
            return false
        })
        XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(group[0]), group[1])
    }

    func testAutomaticReplacementKeepsBothDispatchedBounceSteps() throws {
        let group = try makeGroup()
        let id = InputSourceSwitcher.temporarySelection.begin(
            target: group[1], temporary: group[0], baseline: group[2], pid: 999_888
        )
        defer {
            InputSourceSwitcher.temporarySelection.finish(id)
            _ = InputSourceSwitcher.prepareForContextChange()
        }
        XCTAssertTrue(InputSourceSwitcher.replacePendingSelection(origin: .automatic) {
            let pending = InputSourceSwitcher.panelSelectionSources.values
            XCTAssertTrue(pending.contains(group[0]))
            XCTAssertTrue(pending.contains(group[1]))
            return true
        })
    }

    func testRepeatedCommandCanReuseTheCurrentPanesPendingReturn() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
        XCTAssertFalse(queue.status.needsReapplication(of: "A", in: 1))
        XCTAssertTrue(queue.status.needsReapplication(of: "A", in: 2))
        XCTAssertTrue(queue.status.needsReapplication(of: "C", in: 1))
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertTrue(queue.status.needsReapplication(of: "A", in: 1))
    }

    func testManualChoiceSurvivesAllOutstandingGroupSelections() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for keys in [["B", "C"], ["C", "B"]] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertTrue(queue.isManualChangeDuringRestoration("D"))
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            let retry = queue.waitForFallback(
                target: "D", baseline: "D", pid: 1, deadline: deadline, tracking: .manual
            )
            for key in keys {
                XCTAssertFalse(queue.isManualChangeDuringRestoration(key))
                XCTAssertFalse(queue.isUnexpectedSource(key))
                XCTAssertEqual(queue.sourceForReconciliation(key), "D")
                XCTAssertTrue(queue.needsReturn(retry, current: key))
            }
            XCTAssertTrue(queue.delayedSelections.isEmpty)
        }
    }

    func testAutomaticReplacementRearmsAGroupReturnInTheSameProcess() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for tabChange in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
            _ = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertTrue(queue.status.needsReapplication)
            if tabChange {
                let change = queue.prepareForContextChange(current: "A", focusedPID: 1)
                XCTAssertTrue(change.pending)
            }
            queue.discardPending(replacing: true)
            XCTAssertTrue(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 1))
            XCTAssertFalse(queue.shouldWaitForTIS(target: "A", baseline: "A", current: "A", pid: 2))
            let retry = queue.waitForFallback(target: "A", baseline: "A", pid: 1, deadline: deadline)
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "A")
            XCTAssertTrue(queue.needsReturn(retry, current: "B"))
        }
    }

    func testConfirmedDirectSelectionDoesNotInventATISDelivery() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: deadline)
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        queue.begin(request, target: "C", current: "A", origin: .shortcut)
        queue.finish(
            request, current: "C", result: .success(()),
            trackReturn: {
                _ = queue.waitForFallback(target: "C", baseline: "C", pid: 1, deadline: deadline, tracking: .confirmed)
            },
            waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()
        XCTAssertEqual(queue.delayedSelections.map(\.target), ["B"])
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertFalse(queue.isUnexpectedSource("F"))
        XCTAssertFalse(queue.isUnexpectedSource("C"))
        XCTAssertEqual(queue.sourceForReconciliation("C"), "C")
        XCTAssertTrue(queue.delayedSelections.isEmpty)
    }

    func testManualSourceFirstSeenByTheReplySurvivesLateDelivery() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for queued in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(request, target: "B", current: "A", origin: .shortcut)
            _ = request.perform(
                focusPID: { 1 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    if queued {
                        XCTAssertTrue(queue.isUnexpectedSource("D"))
                        queue.discardPending()
                        request.cancel()
                        queue.enqueue(
                            target: "D", current: "D", recheck: { "E" },
                            protect: { _ in XCTFail("The reply already saw E") }
                        ) { XCTFail("Superseded manual choice") }
                    }
                    return .success(())
                }
            )
            queue.finish(
                request, current: "E", result: queued ? nil : .success(()),
                protect: { key in
                    XCTAssertEqual(key, "E")
                    _ = queue.waitForFallback(target: key, baseline: key, pid: 1, deadline: deadline, tracking: .manual)
                },
                waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "E")
            XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "B") } ?? false)
        }
    }

    func testDeliveryAtRecheckIsConsumedBeforeRestoration() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let request = PrivateInputSourceSelector.Request(
            pid: 2, data: Data(), deadline: ProcessInfo.processInfo.systemUptime + 10
        )
        queue.begin(request, target: "B", current: "A", origin: .shortcut)
        let outcome = queue.panelSelectionSources.outcome
        _ = request.perform(
            focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
            send: { _, _, _ in
                XCTAssertTrue(queue.isUnexpectedSource("D"))
                queue.discardPending()
                request.cancel()
                queue.enqueue(
                    target: "D", current: "D", recheck: { queue.recheckBeforeRestoration("B") },
                    protect: { _ in XCTFail("B requires restoration") }
                ) {
                    queue.trackRestoration("D", pid: 1)
                }
                return .success(())
            }
        )
        queue.finish(
            request, current: "D", result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()
        XCTAssertEqual(queue.delayedSelections.map(\.target), ["D"])
        _ = queue.isUnexpectedSource("D")
        _ = outcome?.afterCancellation?("D")
        XCTAssertEqual(outcome?.afterCancellation?("B").manual, true)
        XCTAssertTrue(queue.delayedSelections.isEmpty)
    }

    func testManualChoiceAfterDispatchWaitsOnlyForRealSelections() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for pressAgain in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            queue.trackRestoration("D", pid: 2)
            _ = queue.waitForFallback(target: "E", baseline: "B", pid: 1, deadline: deadline)
            XCTAssertTrue(queue.isManualChangeDuringRestoration("F"))
            XCTAssertFalse(queue.isUnexpectedSource("F"))
            let id = queue.waitForFallback(
                target: "F", baseline: "F", pid: 1, deadline: deadline, tracking: .manual
            )
            // The timer protects F. Only D and E were actually sent to TIS.
            XCTAssertEqual(queue.delayedSelections.map(\.target), ["D", "E"])
            if pressAgain {
                _ = queue.waitForFallback(target: "G", baseline: "F", current: "G", pid: 1, deadline: deadline)
                XCTAssertTrue(queue.isManualChangeDuringRestoration("F"))
                XCTAssertFalse(queue.isUnexpectedSource("F"))
                XCTAssertEqual(queue.sourceForReconciliation("F"), "F")
            } else {
                for delivered in ["E", "D"] {
                    XCTAssertFalse(queue.isManualChangeDuringRestoration(delivered))
                    XCTAssertFalse(queue.isUnexpectedSource(delivered))
                    XCTAssertEqual(queue.sourceForReconciliation(delivered), "F")
                    XCTAssertTrue(queue.needsReturn(id, current: delivered))
                }
                XCTAssertTrue(queue.status.needsReapplication, "The terminal may regain focus before F is restored")
                XCTAssertTrue(queue.finishFallback(id))
                XCTAssertFalse(queue.status.needsReapplication)
            }
        }
    }

    func testManualSourceStillCurrentAtRecheckSurvivesALateDelivery() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for owner: pid_t in [1, 2] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var actual = "A"
            let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            queue.begin(request, target: "B", current: actual, origin: .shortcut)
            _ = request.perform(
                focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    actual = "D"
                    XCTAssertTrue(queue.isUnexpectedSource(actual))
                    queue.discardPending()
                    request.cancel()
                    queue.enqueue(
                        target: actual, current: actual, recheck: { actual },
                        protect: { choice in
                            guard queue.shouldWaitForTIS(target: choice, baseline: choice, current: actual, pid: owner) else { return }
                            _ = queue.waitForFallback(
                                target: choice, baseline: choice, pid: owner, deadline: deadline, tracking: .manual
                            )
                        }
                    ) {
                        XCTFail("D is already current")
                    }
                    return .success(())
                }
            )
            queue.finish(
                request, current: actual, result: nil,
                waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            actual = "B"
            XCTAssertFalse(queue.isUnexpectedSource(actual))
            XCTAssertEqual(queue.sourceForReconciliation(actual), "D")
            XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: actual) } ?? false)
        }
    }

    func testLaterHandoffsKeepAnUnobservedRestoration() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for beforeLookup in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            queue.trackRestoration("D", pid: 2)
            _ = queue.waitForFallback(target: "E", baseline: "B", pid: 1, deadline: deadline)
            queue.discardPending(keepFallback: true)
            let next = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(next, target: "G", current: beforeLookup ? "E" : "B", origin: .shortcut)
            // The app can publish E first. D is independent of E's delivery.
            XCTAssertFalse(queue.isUnexpectedSource("E"))
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            XCTAssertEqual(queue.sourceForReconciliation("D"), "G")
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            XCTAssertTrue(queue.isUnexpectedSource("F"))
        }
    }

    func testRejectedGroupPressProtectsAChoiceDuringAStandaloneRestoration() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        queue.trackRestoration("D", pid: 2)
        XCTAssertNil(queue.fallbackID)
        XCTAssertEqual(queue.sourceForNextPress("F", focusedPID: 1) { _ in false }, "F")
        queue.discardPending(keepFallback: true, replacing: true)
        XCTAssertFalse(queue.isUnexpectedSource("D"))
        XCTAssertEqual(queue.sourceForReconciliation("D"), "F")
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "D") } ?? false)
    }

    func testFirstBrowserPressSeesManualChoiceAfterPanelDismissal() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: deadline)
        XCTAssertNotNil(queue.panelSelectionSources.outcome)
        // F is seen only at the browser's preflight before a rejected switch.
        XCTAssertEqual(queue.sourceForNextPress("F", expectedPID: 1, focusedPID: 1) { _ in false }, "F")
        queue.discardPending(keepFallback: true, replacing: true)
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertTrue(queue.prepareForContextChange(current: "B", focusedPID: 1).pending)
        XCTAssertEqual(queue.sourceForReconciliation("B"), "F")
    }

    func testResolvedTerminalKeepsItsManualKeyboardAfterAnEarlyShortcut() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: deadline)
        // The old snapshot belonged to an unpublished terminal. The reducer
        // now handles the resolved terminal as a regular app.
        XCTAssertNotNil(queue.panelSelectionSources.outcome)
        XCTAssertTrue(queue.isManualChangeDuringRestoration("F"))
        _ = queue.isUnexpectedSource("F")
        _ = queue.waitForFallback(target: "F", baseline: "F", pid: 2, deadline: deadline, tracking: .manual)
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "F")
    }

    func testTabChangeKeepsTheManualChoiceMadeAfterPanelDismissal() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: deadline)
        XCTAssertNotNil(queue.panelSelectionSources.outcome)
        // The browser has focus again. Its manual F must survive the
        // panel's late B even when the current tab changes before retry.
        XCTAssertTrue(queue.isManualChangeDuringRestoration("F"))
        XCTAssertFalse(queue.isUnexpectedSource("F"))
        let id = queue.waitForFallback(target: "F", baseline: "F", pid: 1, deadline: deadline, tracking: .manual)
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertTrue(queue.prepareForContextChange(current: "B", focusedPID: 1).pending)
        XCTAssertEqual(queue.sourceForReconciliation("B"), "F")
        XCTAssertTrue(queue.needsReturn(id, current: "B"))
    }

    func testManualChoiceSurvivesThePendingRestoration() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for hasRule in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            queue.trackRestoration("D", pid: 2)
            XCTAssertTrue(queue.status.needsReapplication, "Even a command selecting B must run")
            if hasRule {
                _ = queue.waitForFallback(target: "B", baseline: "B", pid: 1, deadline: deadline)
            }
            XCTAssertFalse(queue.isManualChangeDuringRestoration("B"))
            XCTAssertFalse(queue.isManualChangeDuringRestoration("D"))
            XCTAssertTrue(queue.isManualChangeDuringRestoration("F"))
            XCTAssertFalse(queue.isUnexpectedSource("F"))
            let change = queue.prepareForContextChange(current: "F")
            XCTAssertTrue(change.pending)
            XCTAssertTrue(queue.shouldWaitForTIS(target: "F", baseline: "F", current: "F", pid: 3))
            let id = queue.waitForFallback(target: "F", baseline: "F", pid: 3, deadline: deadline)
            XCTAssertFalse(queue.isUnexpectedSource("D"))
            XCTAssertEqual(queue.sourceForReconciliation("D"), "F")
            XCTAssertTrue(queue.needsReturn(id, current: "D"))
            XCTAssertFalse(queue.isUnexpectedSource("H"))
            XCTAssertFalse(queue.needsReturn(id, current: "H"))
        }
    }

    func testRestorationCannotDisplaceANewerShortcutOrAppRule() {
        enum Path: CaseIterable {
            case panelShortcut, appShortcut, fallback, fallbackLandsFirst, rule, alreadyRestored, manual, lateReply
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for path in Path.allCases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var actual = "A"
            var restored = false
            let first = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            queue.begin(first, target: "B", current: actual, origin: .shortcut)
            _ = first.perform(
                focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in
                    actual = "D"
                    XCTAssertTrue(queue.isUnexpectedSource(actual))
                    queue.discardPending()
                    first.cancel()
                    queue.enqueue(target: "D", current: actual, recheck: { actual }) {
                        guard actual != "D" else { return }
                        restored = true
                        queue.trackRestoration("D", pid: 2)
                    }
                    if path != .lateReply { actual = "B" }
                    return .success(())
                }
            )
            let dispatch = queue.finish(
                first, current: actual, result: nil,
                waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )
            if path == .manual { actual = "F" }
            if path == .lateReply { actual = "B" }
            dispatch?()
            if path == .manual {
                XCTAssertFalse(restored, "The user changed keyboards between the reply and restoration")
                continue
            }
            XCTAssertTrue(restored)
            let owner: pid_t = path == .panelShortcut ? 2 : 1
            if path == .alreadyRestored {
                XCTAssertFalse(queue.isUnexpectedSource("D"))
                XCTAssertFalse(queue.isUnexpectedSource("F"))
                actual = "F"
            }
            if path == .rule {
                let change = queue.prepareForContextChange(current: actual)
                XCTAssertTrue(change.pending, "The new app needs its rule even when it matches the current layout")
            }
            queue.discardPending(keepFallback: path != .rule)
            switch path {
            case .panelShortcut, .appShortcut, .alreadyRestored, .lateReply:
                let next = PrivateInputSourceSelector.Request(pid: owner, data: Data(), deadline: deadline)
                queue.begin(next, target: "E", current: actual, origin: .shortcut)
                _ = next.perform(
                    focusPID: { owner }, now: { 0 },
                    connect: { _ in
                        let cancel = queue.isUnexpectedSource("D")
                        XCTAssertEqual(cancel, path == .alreadyRestored, "Unexpected cancellation for \(path)")
                        if cancel { next.cancel() }
                        return .success(1)
                    },
                    send: { _, _, _ in
                        actual = "E"
                        return .success(())
                    }
                )
                XCTAssertEqual(actual, path == .alreadyRestored ? "F" : "E")
            case .rule, .fallback, .fallbackLandsFirst:
                let target = path == .rule ? "B" : "E"
                XCTAssertTrue(queue.shouldWaitForTIS(target: target, baseline: actual, current: actual, pid: owner))
                let id = queue.waitForFallback(target: target, baseline: actual, pid: owner, deadline: deadline)
                if path == .fallbackLandsFirst { XCTAssertFalse(queue.isUnexpectedSource(target)) }
                XCTAssertFalse(queue.isUnexpectedSource("D"))
                XCTAssertEqual(queue.fallbackID, id)
                XCTAssertEqual(queue.sourceForReconciliation("D"), target)
                XCTAssertEqual(queue.needsReturn(id, current: "D"), path != .fallback)
            case .manual:
                XCTFail()
            }
        }
    }

    func testPublishedAppKeepsItsKeyboardWhenThePanelsRequestLandsLate() {
        typealias Core = SourceReconciliationCore
        let actions: [Core.Action<pid_t, String>] = [.appChanged(1), .switchInputSourceByShortcut("C"), .terminalSelection("C")]
        for action in actions {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
            var focus: pid_t = 2
            var cached: [String] = []
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: { "A" }, rule: { _ in ("C", "rule") },
                select: { target, app, _ in
                    queue.discardPending(replacing: true)
                    _ = queue.waitForFallback(target: target, baseline: "A", pid: app ?? -1, deadline: deadline)
                    return true
                },
                cache: { _, source, _ in cached.append(source) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                prepareForContextChange: { queue.prepareForContextChange(current: "A", focusedPID: focus) },
                isPanelFocused: { $0 == focus }, panelSelectionSources: { queue.panelSelectionSources },
                keyboardOwner: { $0 == focus ? .current : .panel(focus) },
                prepareForPanelHandback: { queue.prepareForPanelHandback() }
            )
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            focus = 1
            state = Core.reduce(state, action, deps: deps)
            XCTAssertEqual(state.inputSource, "C")
            _ = queue.isUnexpectedSource("C")
            _ = queue.isUnexpectedSource("B")
            state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation("B")), deps: deps)
            XCTAssertEqual(state.inputSource, "C")
            XCTAssertEqual(cached, ["C"])
            XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "B") } ?? false)
        }
    }

    func testBrowserGroupCountsPanelDeliveriesDuringDirectActivation() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for (preflight, dispatch) in [("B", "C"), ("C", "B"), ("A", "C")] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: deadline)
            let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            queue.begin(request, target: "C", current: "A", origin: .shortcut)
            _ = request.perform(
                focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) }, send: { _, _, _ in .success(()) }
            )
            // The panel closes. The browser's group press can be the only
            // read of either delivery before the other one arrives.
            XCTAssertEqual(queue.sourceForNextPress(preflight, expectedPID: 1, focusedPID: 1) { _ in false }, preflight)
            queue.prepareForPanelHandback()
            queue.discardPending(current: dispatch, keepFallback: true, replacing: true)
            var dispatched = false
            queue.enqueue(target: "D", current: dispatch, origin: .shortcut) { dispatched = true }
            queue.release(request, current: dispatch)?()
            XCTAssertTrue(dispatched)
            let awaitingB = preflight == "A"
            XCTAssertEqual(queue.shouldWaitForTIS(target: "D", baseline: dispatch, current: "D", pid: 1), awaitingB)
            if queue.shouldWaitForTIS(target: "D", baseline: dispatch, current: "D", pid: 1) {
                _ = queue.waitForFallback(target: "D", baseline: dispatch, current: "D", pid: 1, deadline: deadline)
            }
            let manual = awaitingB ? "B" : preflight
            XCTAssertFalse(queue.isUnexpectedSource(manual))
            XCTAssertEqual(queue.sourceForReconciliation(manual), awaitingB ? "D" : manual)
        }
    }

    func testBrowserPressObservingAPanelActivationKeepsTheEarlierTISSelection() {
        typealias Core = SourceReconciliationCore
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let panelC = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
        let panelD = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
        let browserD = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
        var actual = "A"
        var focus: pid_t = 2
        var cached: [String] = []
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { actual }, rule: { _ in nil },
            select: { target, owner, origin in
                queue.discardPending(current: queue.isBusy ? actual : nil, keepFallback: true, replacing: true)
                if target == "B" {
                    _ = queue.waitForFallback(target: target, baseline: actual, pid: 2, deadline: deadline)
                } else if target == "C" {
                    queue.begin(panelC, target: target, current: actual, origin: origin)
                } else {
                    let request = owner == 2 ? panelD : browserD
                    (owner == 2 ? panelC : panelD).cancel()
                    queue.enqueue(target: target, current: actual, origin: origin, isStillFocused: { owner == focus }) {
                        queue.begin(request, target: target, current: actual, origin: origin)
                    }
                }
                return true
            },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { $0 == focus }, panelSelectionSources: { queue.panelSelectionSources },
            prepareForPanelHandback: { queue.prepareForPanelHandback() }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
        state = Core.reduce(state, .switchInputSourceByShortcut("C", panel: 2), deps: deps)
        _ = panelC.perform(
            focusPID: { focus }, now: { 0 }, connect: { _ in .success(1) },
            send: { _, _, _ in
                state = Core.reduce(state, .switchInputSourceByShortcut("D", panel: 2), deps: deps)
                return .success(())
            }
        )
        queue.finish(
            panelC, current: actual, result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()

        // The browser's group read precedes the reducer's panel handback.
        _ = panelD.perform(
            focusPID: { focus }, now: { 0 },
            connect: { _ in
                focus = 1
                actual = "C"
                XCTAssertEqual(queue.sourceForNextPress(actual, expectedPID: 1, focusedPID: 1) { $0.pid == focus }, "C")
                state = Core.reduce(state, .switchInputSourceByShortcut("D"), deps: deps)
                return .success(1)
            },
            send: { _, _, _ in
                XCTFail("Panel dismissed")
                return .success(())
            }
        )
        queue.finish(
            panelD, current: actual, result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()
        let result = browserD.perform(
            focusPID: { focus }, now: { 0 }, connect: { _ in .success(1) },
            send: { _, _, _ in
                actual = "D"
                return .success(())
            }
        )
        queue.finish(
            browserD, current: actual, result: result,
            trackReturn: {
                if queue.shouldWaitForTIS(target: "D", baseline: actual, current: actual, pid: 1) {
                    _ = queue.waitForFallback(target: "D", baseline: actual, pid: 1, deadline: deadline, tracking: .confirmed)
                }
            },
            waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()
        actual = "B"
        XCTAssertFalse(queue.isUnexpectedSource(actual))
        state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(actual)), deps: deps)
        XCTAssertEqual(state.inputSource, "D")
        XCTAssertEqual(cached, ["D"])
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: actual) } ?? false)
    }

    func testBrowserCanChooseThePanelKeyboardAgainAfterObservingItAtHandback() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for (preflight, baseline) in [("B", "B"), ("B", "F"), ("A", "B")] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: deadline)
            XCTAssertEqual(queue.sourceForNextPress(preflight, expectedPID: 1, focusedPID: 1) { _ in false }, preflight)
            queue.prepareForPanelHandback()
            queue.discardPending(keepFallback: true, replacing: true)
            if queue.shouldWaitForTIS(target: "C", baseline: baseline, current: "C", pid: 1) {
                _ = queue.waitForFallback(target: "C", baseline: baseline, current: "C", pid: 1, deadline: deadline)
            }
            // The browser switched synchronously. A second B is a manual choice.
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "B")
            XCTAssertFalse(queue.fallbackID.map { queue.needsReturn($0, current: "B") } ?? false)
        }
    }

    func testPanelReplyOnAnUnchangedKeyboardKeepsEarlierCallsForTheBrowser() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for sent in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            for target in sent ? ["B", "A"] : ["B"] {
                _ = queue.waitForFallback(target: target, baseline: "A", pid: 2, deadline: deadline)
            }
            let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            queue.begin(request, target: "C", current: "A", origin: .shortcut)
            var focus: pid_t = 2
            _ = request.perform(
                focusPID: { focus }, now: { 0 },
                connect: { _ in
                    if !sent { focus = 1 }
                    return .success(1)
                },
                send: { _, _, _ in
                    focus = 1
                    return .success(())
                }
            )
            queue.finish(
                request, current: "A", result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            // The cancellation observation still sees A, even after B → A.
            XCTAssertFalse(queue.isUnexpectedSource("A"))
            queue.prepareForPanelHandback()
            XCTAssertEqual(queue.delayedSelections.map(\.target), sent ? ["B", "A", "C"] : ["B"])
            queue.discardPending(keepFallback: true, replacing: true)
            XCTAssertTrue(queue.shouldWaitForTIS(target: "D", baseline: "A", current: "D", pid: 1))
            let id = queue.waitForFallback(target: "D", baseline: "A", current: "D", pid: 1, deadline: deadline)
            XCTAssertFalse(queue.isUnexpectedSource("B"))
            XCTAssertEqual(queue.sourceForReconciliation("B"), "D")
            XCTAssertTrue(queue.needsReturn(id, current: "B"))
        }
    }

    func testManualBrowserChoiceAfterPanelReplySurvivesLateDeliveryWithoutAnAppChange() {
        typealias Core = SourceReconciliationCore
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let request = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
        var focus: pid_t = 2
        var cached: [String] = []
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { "A" }, rule: { _ in nil },
            select: { target, _, origin in
                queue.begin(request, target: target, current: "A", origin: origin)
                return true
            },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { $0 == focus }, panelSelectionSources: { queue.panelSelectionSources },
            keyboardOwner: { $0 == focus ? .current : .panel(focus) },
            prepareForPanelHandback: { queue.prepareForPanelHandback() }
        )
        func observe(_ key: String) {
            let manual = queue.isManualChangeDuringRestoration(key)
            XCTAssertFalse(queue.isUnexpectedSource(key))
            if manual, queue.shouldWaitForTIS(target: key, baseline: key, current: key, pid: focus) {
                _ = queue.waitForFallback(target: key, baseline: key, pid: focus, deadline: deadline, tracking: .manual)
            }
            state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(key)), deps: deps)
        }
        let updates = queue.reconciliationRequested.sink { observe("A") }
        defer { updates.cancel() }
        state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
        _ = request.perform(
            focusPID: { focus }, now: { 0 }, connect: { _ in .success(1) },
            send: { _, _, _ in
                focus = 1
                return .success(())
            }
        )
        queue.finish(
            request, current: "A", result: nil, waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
        )?()
        observe("F")
        observe("B")
        XCTAssertEqual(state.inputSource, "F")
        XCTAssertEqual(cached, ["F"])
        XCTAssertTrue(queue.fallbackID.map { queue.needsReturn($0, current: "B") } ?? false)
    }

    func testPanelReplyBeforeBrowserSelectionRetainsTheUnobservedKeyboard() {
        enum Path: CaseIterable { case handback, ordinaryApp, alreadyObserved, cancelled }
        for path in Path.allCases {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let first = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            queue.begin(first, target: "B", current: "A", origin: .shortcut)
            if path == .cancelled { first.cancel() }
            _ = first.perform(
                focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
                send: { _, _, _ in .success(()) }
            )
            queue.discardPending()
            queue.finish(
                first, current: "A", result: nil,
                waitForDelivery: { XCTFail() }, fallback: { _ in XCTFail() }
            )?()
            if path == .alreadyObserved {
                _ = queue.isUnexpectedSource("B")
                _ = queue.isUnexpectedSource("A")
            }
            if path != .ordinaryApp { queue.prepareForPanelHandback() }
            queue.discardPending(keepFallback: true, replacing: true)
            let browser = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: deadline)
            queue.begin(browser, target: "C", current: "A", origin: .shortcut)
            XCTAssertEqual(queue.isUnexpectedSource("B"), path != .handback, "\(path)")
            if path == .handback { XCTAssertEqual(queue.sourceForReconciliation("B"), "C") }
            XCTAssertTrue(queue.isUnexpectedSource("D"))
        }
    }

    func testPanelOwnershipSurvivesDispatchAndLateDelivery() {
        typealias Core = SourceReconciliationCore
        enum Path: CaseIterable {
            case preflight, preflightNotified, directFallback
            case delayedTIS, delivered, deliveredEarly, slowRestoration, rejected, queued
            case secondChoiceDuringLookup, secondChoiceBeforeRejection, panelRestoration
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for path in Path.allCases {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            var state = Core.Snapshot<pid_t, String, String>(appKind: 1, inputSource: "A", inputSourceChangeReason: "system")
            var actual = "A"
            var focused = true
            var cached: [String] = []
            let first = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            let next = PrivateInputSourceSelector.Request(pid: 2, data: Data(), deadline: deadline)
            let deps = Core.Dependencies<pid_t, String, String>(
                readActual: { actual }, rule: { _ in nil },
                select: { target, _, origin in
                    if path == .delayedTIS || path == .preflight || path == .preflightNotified {
                        _ = queue.waitForFallback(target: target, baseline: actual, pid: 2, deadline: deadline)
                    } else if queue.isBusy {
                        queue.discardPending(current: actual, keepFallback: true)
                        first.cancel()
                        queue.enqueue(target: target, current: actual, origin: origin, isStillFocused: { focused }) {
                            queue.begin(next, target: target, current: actual, origin: origin)
                        }
                    } else {
                        queue.begin(first, target: target, current: actual, origin: origin)
                    }
                    return true
                },
                cache: { _, source, _ in cached.append(source) },
                noChanges: "none", system: "system", shortcut: "shortcut",
                isPanelFocused: { _ in focused }, panelSelectionSources: { queue.panelSelectionSources }
            )
            func observe(_ key: String) {
                actual = key
                if queue.isUnexpectedSource(key) {
                    queue.discardPending()
                    first.cancel()
                    queue.enqueue(target: key, current: key, recheck: { actual }) {
                        // The queued restoration brings the app back to its
                        // manual choice if the sent request arrived first.
                        guard actual != key else { return }
                        if path != .slowRestoration && path != .panelRestoration { actual = key }
                        queue.trackRestoration(key, pid: focused ? 2 : 1)
                    }
                }
                state = Core.reduce(state, .inputSourceChanged(queue.sourceForReconciliation(key)), deps: deps)
            }
            func finish(_ request: PrivateInputSourceSelector.Request) {
                queue.finish(
                    request, current: actual, result: nil,
                    waitForDelivery: { XCTFail("Cancelled") }, fallback: { _ in XCTFail("Cancelled") }
                )?()
            }
            let updates = queue.reconciliationRequested.sink { observe(actual) }
            defer { updates.cancel() }
            state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
            switch path {
            case .preflight, .preflightNotified, .directFallback:
                if path == .directFallback {
                    // The panel was recorded before the port lookup fell back.
                    queue.finish(
                        first, current: actual, result: .failure(.noPort),
                        waitForDelivery: { XCTFail("The port did not exist") }
                    ) { _ in
                        _ = queue.waitForFallback(target: "B", baseline: actual, pid: 2, deadline: deadline)
                    }?()
                }
                // The panel still owns F at preflight. It closes before dispatch,
                // so the next shortcut fails and the old B can still arrive.
                actual = "F"
                XCTAssertEqual(queue.sourceForNextPress(actual, focusedPID: 2) { _ in false }, "F")
                focused = false
                queue.discardPending(keepFallback: true, replacing: true)
                if path == .preflightNotified { observe("F") }
                observe("B")
                XCTAssertTrue(cached.isEmpty, "Neither the panel choice nor its delivery belongs to the app")
                if let id = queue.fallbackID { _ = queue.finishFallback(id) }
                observe("B")
                XCTAssertTrue(cached.isEmpty)
                observe("D")
                observe("B")
                XCTAssertEqual(cached, ["D", "B"])
                continue
            case .delayedTIS:
                focused = false
                observe("D")
            case .secondChoiceDuringLookup, .secondChoiceBeforeRejection:
                func changeTwice() {
                    focused = false
                    observe("D")
                    // The second choice matches a request that did not succeed.
                    observe("B")
                    observe("B")
                }
                _ = first.perform(
                    focusPID: { focused ? 2 : 1 }, now: { 0 },
                    connect: { _ in
                        if path == .secondChoiceDuringLookup { changeTwice() }
                        return .success(1)
                    },
                    send: { _, _, _ in
                        XCTAssertEqual(path, .secondChoiceBeforeRejection)
                        changeTwice()
                        return .failure(.rejected(-1))
                    }
                )
                finish(first)
                observe("B")
                XCTAssertEqual(cached, ["D", "B"], "Both changes belong to the app")
                continue
            case .delivered, .deliveredEarly, .slowRestoration, .panelRestoration, .rejected:
                _ = first.perform(
                    focusPID: { 2 }, now: { 0 }, connect: { _ in .success(1) },
                    send: { _, _, _ in
                        focused = path == .panelRestoration
                        observe("D")
                        if path == .deliveredEarly || path == .slowRestoration || path == .panelRestoration {
                            observe("B")
                        }
                        return path == .rejected ? .failure(.rejected(-1)) : .success(())
                    }
                )
                finish(first)
                if path == .panelRestoration {
                    focused = false
                    observe("D")
                    observe("D")
                    XCTAssertTrue(cached.isEmpty, "D was restored for the panel")
                    observe("E")
                    observe("D")
                    XCTAssertEqual(cached, ["E", "D"])
                    continue
                }
            case .queued:
                // No system notification between the two direct requests.
                state = Core.reduce(state, .switchInputSourceByShortcut("D", panel: 2), deps: deps)
                finish(first)
                XCTAssertTrue(queue.isBusy)
                _ = next.perform(
                    focusPID: { focused ? 2 : 1 }, now: { 0 },
                    connect: { _ in
                        focused = false
                        actual = "D"
                        return .success(1)
                    },
                    send: { _, _, _ in
                        XCTFail("Panel was dismissed")
                        return .success(())
                    }
                )
                finish(next)
            }
            XCTAssertEqual(cached, ["D"], "First app choice after \(path)")
            observe("B")
            observe("B")
            if path == .slowRestoration {
                XCTAssertEqual(cached, ["D"], "The panel keyboard is still visible while D is on its way")
                observe("D")
                XCTAssertEqual(cached.last, "D")
                continue
            }
            let expected = path == .delayedTIS || path == .delivered ? ["D"] : ["D", "B"]
            XCTAssertEqual(cached, expected, "Only accepted requests can land after \(path)")
            observe("E")
            observe("B")
            XCTAssertEqual(cached, expected + ["E", "B"])
        }
    }

    func testManualReturnToTheTemporaryKeyboardBeforePostingCancelsTheShortcut() {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for delayedReturn in [false, true] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            for target in delayedReturn ? ["B", "A"] : ["B"] {
                _ = queue.waitForFallback(target: target, baseline: "A", pid: 1, deadline: deadline)
            }
            var bounce = InputSourceSwitcher.TemporarySelection<String>()
            let id = bounce.begin(target: "C", temporary: "A", baseline: "A", pid: 1, earlier: queue.delayedSelections)
            bounce.reachedTarget(id)
            bounce.beginReturn(id)
            XCTAssertEqual(bounce.sourceForReconciliation("B", focusedPID: 1), "C")
            let expected = delayedReturn ? "C" : "A"
            XCTAssertFalse(bounce.canPostReturn(id, current: "A"), "Previous would now select B")
            XCTAssertEqual(bounce.sourceForNextPress("A", focusedPID: 1), expected)
            var silent = bounce
            XCTAssertEqual(silent.finishReturn(id, current: "A"), delayedReturn)
            for _ in 0..<2 {
                XCTAssertEqual(bounce.sourceForReconciliation("A", focusedPID: 1), expected)
            }
            XCTAssertEqual(bounce.isPending, delayedReturn)
            XCTAssertFalse(bounce.canPostReturn(id, current: "A"))
            XCTAssertEqual(bounce.finishReturn(id, current: "A"), delayedReturn, "Retry C only for a delayed A")
        }
    }

    func testAnEarlierTISSelectionLandingDoesNotCollapseTheNextGroupPress() {
        for observed in [true, false] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let expiry = ProcessInfo.processInfo.systemUptime + 1
            _ = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: expiry)
            _ = queue.waitForFallback(target: "C", baseline: "A", pid: 1, deadline: expiry)
            if observed { XCTAssertFalse(queue.isUnexpectedSource("B")) }
            XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in false }, "C")
            XCTAssertEqual(queue.sourceForNextPress("D", focusedPID: 1) { _ in false }, "D")
        }
    }

    func testPanelStopsSuppressingRealAppChoicesAfterLosingFocus() {
        typealias Core = SourceReconciliationCore
        var cached: [String] = []
        var state = Core.Snapshot<pid_t, String, String>(
            appKind: 1, inputSource: "A", inputSourceChangeReason: "system"
        )
        var focused: pid_t = 2
        let deps = Core.Dependencies<pid_t, String, String>(
            readActual: { "A" }, rule: { _ in nil }, select: { _, _, _ in true },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            isPanelFocused: { $0 == focused }
        )
        state = Core.reduce(state, .switchInputSourceByShortcut("B", panel: 2), deps: deps)
        state = Core.reduce(state, .inputSourceChanged("C"), deps: deps)
        focused = 1
        // There need not be an intervening heartbeat on dismissing the panel.
        _ = Core.reduce(state, .inputSourceChanged("B"), deps: deps)
        XCTAssertEqual(cached, ["B"])
    }

    func testAnEarlierTISSelectionCanLandDuringDirectActivation() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        let expiry = ProcessInfo.processInfo.systemUptime + 1
        let id = queue.waitForFallback(target: "B", baseline: "A", pid: 1, deadline: expiry)
        queue.discardPending(keepFallback: true)
        XCTAssertEqual(queue.fallbackID, id)
        XCTAssertEqual(queue.sourceForNextPress("A", focusedPID: 1) { _ in false }, "B")
        let request = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: expiry)
        queue.begin(request, target: "C", current: "A", origin: .shortcut)
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in true }, "C")
        XCTAssertFalse(queue.isUnexpectedSource("B"))
        XCTAssertEqual(queue.sourceForReconciliation("B"), "C")
        XCTAssertEqual(queue.sourceForNextPress("B", focusedPID: 1) { _ in true }, "C")
        XCTAssertTrue(queue.isUnexpectedSource("A"))
    }

    func testAPanelDoesNotInheritThePreviousAppsTemporaryKeyboard() {
        var temporary = InputSourceSwitcher.TemporarySelection<String>()
        _ = temporary.begin(target: "B", temporary: "A", pid: 1)
        XCTAssertEqual(temporary.sourceForNextPress("A", focusedPID: 1), "B")
        XCTAssertEqual(temporary.sourceForNextPress("A", focusedPID: 2), "A")
        XCTAssertEqual(temporary.sourceForReconciliation("A", focusedPID: 2), "A")
        XCTAssertFalse(temporary.isPending)
        XCTAssertEqual(temporary.sourceForNextPress("A", focusedPID: 1), "A")
    }

    func testGroupCountsAnAcceptedFallbackOnlyUntilFocusChangeOrExpiry() {
        var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
        func next(_ actual: String, focus: pid_t = 2, now: TimeInterval = 5) -> String? {
            queue.sourceForNextPress(actual, focusedPID: focus, now: { now }) { _ in false }
        }
        let first = queue.waitForFallback(target: "B", baseline: "A", pid: 2, deadline: 6)
        XCTAssertEqual(next("A"), "B")
        XCTAssertEqual(next("A", focus: 3), "A")
        XCTAssertEqual(next("A", now: 6), "A")
        XCTAssertEqual(next("C"), "C")
        let second = queue.waitForFallback(target: "C", baseline: "A", pid: 2, deadline: 6)
        XCTAssertFalse(queue.finishFallback(first))
        XCTAssertEqual(next("A"), "C")
        XCTAssertFalse(queue.isUnexpectedSource("D"))
        XCTAssertFalse(queue.finishFallback(second))
        XCTAssertEqual(next("A"), "A")
        _ = queue.waitForFallback(target: "C", baseline: "A", pid: 2, deadline: 6)
        queue.discardPending()
        XCTAssertEqual(next("A"), "A")
    }

    func testGroupRecognizesAnExternalReturnBeforeTheFirstQueuedSample() throws {
        let group = Array(try makeGroup().prefix(2))
        let temporary = group[0], target = group[1]
        for settled in [true, false] {
            var current = temporary
            var selections = [InputSource]()
            let result = InputSourceSwitcher.beginShortcutBounce(
                target: target.tisInputSource, temporary: temporary.tisInputSource,
                select: { source, _ in
                    let selection = InputSource(tisInputSource: source)
                    selections.append(selection)
                    if settled { current = selection }
                    return noErr
                },
                current: { current }
            )
            guard case let .pending(id) = result else { return XCTFail("Expected a pending bounce") }
            defer { InputSourceSwitcher.temporarySelection.finish(id) }
            XCTAssertEqual(selections, [target, temporary])
            // If the selections have yet to take effect, this may still be the initial target.
            XCTAssertEqual(InputSourceSwitcher.temporarySelection.sourceForReconciliation(target), target)
            XCTAssertEqual(IndicatorVM.nextInputSource(in: group)?.source, settled ? target : temporary)
            XCTAssertEqual(InputSourceSwitcher.inputSourceForReconciliation(), target)
        }
    }

    func testExternalReturnToTheTemporaryLayoutBeforeTheSimulatedShortcut() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let id = selection.begin(target: "CH", temporary: "EN")

        XCTAssertEqual(selection.sourceForReconciliation("EN"), "CH")
        XCTAssertEqual(selection.sourceForReconciliation("CH"), "CH")
        XCTAssertEqual(selection.sourceForNextPress("EN"), "EN")
        selection.beginReturn(id)
        XCTAssertEqual(selection.sourceForNextPress("EN"), "EN")
        XCTAssertEqual(selection.sourceForReconciliation("EN"), "CH")
    }

    func testHotKeyGroupRotatesFromExternalReturnAfterObservingAThirdSource() {
        for beforeReturn in [true, false] {
            var selection = InputSourceSwitcher.TemporarySelection<String>()
            let id = selection.begin(target: "CH", temporary: "EN")
            if !beforeReturn { selection.beginReturn(id) }
            XCTAssertEqual(selection.sourceForNextPress("FR"), "FR")
            XCTAssertEqual(selection.sourceForNextPress("EN"), "CH")
            XCTAssertEqual(selection.sourceForReconciliation("FR"), "FR")
            if beforeReturn { selection.beginReturn(id) }
            XCTAssertEqual(selection.sourceForNextPress("EN"), "EN")
            XCTAssertEqual(selection.sourceForReconciliation("EN"), "CH")
        }
    }

    func testCancelledShortcutRestorationDoesNotAffectReplacementRotation() {
        var selection = InputSourceSwitcher.TemporarySelection<String>()
        let oldID = selection.begin(target: "CH", temporary: "EN")
        selection.beginReturn(oldID)
        XCTAssertEqual(selection.sourceForReconciliation("CH"), "CH")

        selection.cancel()
        XCTAssertEqual(selection.sourceForNextPress("EN"), "EN")
        _ = selection.begin(target: "JP", temporary: "EN")
        selection.beginReturn(oldID)
        XCTAssertEqual(selection.sourceForReconciliation("JP"), "JP")
        selection.finish(oldID)
        XCTAssertEqual(selection.sourceForNextPress("EN"), "JP")
    }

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

    func testTheNextPressChecksFocusForTheQueuedSwitchIndependently() {
        for origin in [InputSourceSelectionOrigin.automatic, .shortcut] {
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let first = PrivateInputSourceSelector.Request(pid: 1, data: Data(), deadline: 1)
            queue.begin(first, target: "B", current: "A", origin: .automatic)
            queue.discardPending(current: "A")
            var focus: pid_t = 2
            var selections = 0
            queue.enqueue(target: "C", current: "A", origin: origin, isStillFocused: { focus == 2 }) {
                selections += 1
            }
            func next(from actual: String, expectedPID: pid_t? = nil) -> String? {
                queue.sourceForNextPress(actual, expectedPID: expectedPID, focusedPID: focus) { $0.pid == focus }
            }
            // The first app's request is obsolete, but the queued one is valid.
            XCTAssertEqual(next(from: "A", expectedPID: 2), "C")
            var stillFocused = queue
            focus = 1
            XCTAssertNil(next(from: "A", expectedPID: 2), "Do not publish another choice in the previous app")
            XCTAssertEqual(next(from: "A", expectedPID: 1), "A")
            XCTAssertEqual(next(from: "B"), "B", "The previous request can still land")
            // Reading the group must neither discard nor dispatch the queue.
            focus = 2
            let delayed = queue.release(first, current: "A")
            focus = 1
            delayed?()
            XCTAssertEqual(selections, 0)
            XCTAssertNil(next(from: "A", expectedPID: 2), "The published context may still lag after release")
            XCTAssertEqual(next(from: "A", expectedPID: 1), "A")
            focus = 2
            stillFocused.release(first, current: "B")?()
            XCTAssertEqual(selections, 1)
        }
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

        var selected = false
        queue.enqueue(target: "C", current: "A", origin: .shortcut) { selected = true }
        XCTAssertEqual(queue.sourceForNextPress("A") { _ in false }, "C")
        XCTAssertEqual(queue.sourceForNextPress("B") { _ in false }, "C")
        XCTAssertEqual(queue.sourceForNextPress("X") { _ in true }, "X")
        XCTAssertFalse(selected)
        queue.release(request, current: "A")?()
        XCTAssertTrue(selected)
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

    func testSyntheticShortcutEventsWrapControlSpaceWithoutFollowUpCommand() {
        let events = InputSourceSwitcher.syntheticShortcutEvents(
            for: InputSourceSwitcher.HotKeyInfo(keyCode: CGKeyCode(kVK_Space), modifiers: .maskControl)
        )
        XCTAssertEqual(events, [
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: true, flags: .maskControl),
            .init(keyCode: CGKeyCode(kVK_Space), keyDown: true, flags: .maskControl),
            .init(keyCode: CGKeyCode(kVK_Space), keyDown: false, flags: .maskControl),
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: false, flags: []),
        ])
        XCTAssertFalse(events.contains { $0.keyCode == CGKeyCode(kVK_Command) })
    }

    func testSyntheticShortcutEventsBalanceMultipleModifiersInReverseOrder() {
        let hotKey = InputSourceSwitcher.HotKeyInfo(
            keyCode: CGKeyCode(kVK_Space),
            modifiers: [.maskControl, .maskAlternate]
        )
        let events = InputSourceSwitcher.syntheticShortcutEvents(for: hotKey)
        XCTAssertEqual(events, [
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: true, flags: [.maskControl]),
            .init(keyCode: CGKeyCode(kVK_Option), keyDown: true, flags: [.maskControl, .maskAlternate]),
            .init(keyCode: CGKeyCode(kVK_Space), keyDown: true, flags: [.maskControl, .maskAlternate]),
            .init(keyCode: CGKeyCode(kVK_Space), keyDown: false, flags: [.maskControl, .maskAlternate]),
            .init(keyCode: CGKeyCode(kVK_Option), keyDown: false, flags: [.maskControl]),
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: false, flags: []),
        ])
    }

    func testSyntheticShortcutEventsHandleModifierlessAndModifierOnlyHotKeys() {
        let f13 = InputSourceSwitcher.HotKeyInfo(keyCode: CGKeyCode(kVK_F13), modifiers: [])
        XCTAssertEqual(InputSourceSwitcher.syntheticShortcutEvents(for: f13), [
            .init(keyCode: CGKeyCode(kVK_F13), keyDown: true, flags: []),
            .init(keyCode: CGKeyCode(kVK_F13), keyDown: false, flags: []),
        ])

        let fnOnly = InputSourceSwitcher.HotKeyInfo(keyCode: CGKeyCode(kVK_Function), modifiers: .maskSecondaryFn)
        XCTAssertEqual(InputSourceSwitcher.syntheticShortcutEvents(for: fnOnly), [
            .init(keyCode: CGKeyCode(kVK_Function), keyDown: true, flags: .maskSecondaryFn),
            .init(keyCode: CGKeyCode(kVK_Function), keyDown: false, flags: []),
        ])
    }

    func testSyntheticShortcutEventsPreserveSecondaryFnWithoutFunctionWrapper() {
        let f13WithFn = InputSourceSwitcher.HotKeyInfo(keyCode: CGKeyCode(kVK_F13), modifiers: .maskSecondaryFn)
        let f13Events = InputSourceSwitcher.syntheticShortcutEvents(for: f13WithFn)
        XCTAssertEqual(f13Events, [
            .init(keyCode: CGKeyCode(kVK_F13), keyDown: true, flags: .maskSecondaryFn),
            .init(keyCode: CGKeyCode(kVK_F13), keyDown: false, flags: .maskSecondaryFn),
        ])
        XCTAssertFalse(f13Events.contains { $0.keyCode == CGKeyCode(kVK_Function) })

        let ctrlF1 = InputSourceSwitcher.HotKeyInfo(
            keyCode: CGKeyCode(kVK_F1),
            modifiers: [.maskControl, .maskSecondaryFn]
        )
        let ctrlF1Events = InputSourceSwitcher.syntheticShortcutEvents(for: ctrlF1)
        XCTAssertEqual(ctrlF1Events, [
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: true, flags: [.maskControl]),
            .init(keyCode: CGKeyCode(kVK_F1), keyDown: true, flags: [.maskControl, .maskSecondaryFn]),
            .init(keyCode: CGKeyCode(kVK_F1), keyDown: false, flags: [.maskControl, .maskSecondaryFn]),
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: false, flags: []),
        ])
        XCTAssertFalse(ctrlF1Events.contains { $0.keyCode == CGKeyCode(kVK_Function) })
    }

    func testSyntheticShortcutEventsHandleRightSideModifierHotKeys() {
        let rightControl = InputSourceSwitcher.HotKeyInfo(
            keyCode: CGKeyCode(kVK_RightControl),
            modifiers: .maskControl
        )
        XCTAssertEqual(InputSourceSwitcher.syntheticShortcutEvents(for: rightControl), [
            .init(keyCode: CGKeyCode(kVK_RightControl), keyDown: true, flags: .maskControl),
            .init(keyCode: CGKeyCode(kVK_RightControl), keyDown: false, flags: []),
        ])

        let ctrlRightOption = InputSourceSwitcher.HotKeyInfo(
            keyCode: CGKeyCode(kVK_RightOption),
            modifiers: [.maskControl, .maskAlternate]
        )
        XCTAssertEqual(InputSourceSwitcher.syntheticShortcutEvents(for: ctrlRightOption), [
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: true, flags: [.maskControl]),
            .init(keyCode: CGKeyCode(kVK_RightOption), keyDown: true, flags: [.maskControl, .maskAlternate]),
            .init(keyCode: CGKeyCode(kVK_RightOption), keyDown: false, flags: [.maskControl]),
            .init(keyCode: CGKeyCode(kVK_Control), keyDown: false, flags: []),
        ])
    }

    func testParsePreviousInputSourceShortcutRejectsDisabledAndUnassignedKeyCodes() {
        let valid: [String: Any] = [
            "60": [
                "enabled": true,
                "value": ["parameters": [32, Int(kVK_Space), 262144]],
            ],
        ]
        XCTAssertEqual(
            InputSourceSwitcher.parsePreviousInputSourceShortcut(from: valid),
            InputSourceSwitcher.HotKeyInfo(keyCode: CGKeyCode(kVK_Space), modifiers: .maskControl)
        )

        let disabled: [String: Any] = [
            "60": [
                "enabled": false,
                "value": ["parameters": [32, Int(kVK_Space), 262144]],
            ],
        ]
        XCTAssertNil(InputSourceSwitcher.parsePreviousInputSourceShortcut(from: disabled))

        let unassigned: [String: Any] = [
            "60": [
                "enabled": true,
                "value": ["parameters": [65535, 65535, 0]],
            ],
        ]
        XCTAssertNil(InputSourceSwitcher.parsePreviousInputSourceShortcut(from: unassigned))

        let withFn: [String: Any] = [
            "60": [
                "enabled": true,
                "value": ["parameters": [32, Int(kVK_Space), 262144 | 8388608]],
            ],
        ]
        XCTAssertEqual(
            InputSourceSwitcher.parsePreviousInputSourceShortcut(from: withFn),
            InputSourceSwitcher.HotKeyInfo(keyCode: CGKeyCode(kVK_Space), modifiers: [.maskControl, .maskSecondaryFn])
        )
    }
}
