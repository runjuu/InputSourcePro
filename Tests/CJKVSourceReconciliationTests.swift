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
            },
            cache: { _, source, _ in cached.append(source) },
            noChanges: "none", system: "system", shortcut: "shortcut",
            ownsKeyboard: { $0 == 2 }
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
                        select: { source, _, _ in self.select(source) },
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
