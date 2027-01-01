import AppKit
import Combine
import AXSwift
import XCTest
@testable import Input_Source_Pro

#if DEBUG
private extension CaretLookups {
    func position(
        in pid: pid_t, purpose: Purpose, activationID: String? = nil,
        layout: IndicatorPosition.CaretLayout = .init(position: .above, height: 8),
        stillNeedsAccessibility: @escaping () -> Bool = { true }, lookup: @escaping Lookup
    ) -> AnyPublisher<PreferencesVM.CursorPosition?, Never> {
        geometry(in: pid, purpose: purpose, activationID: activationID,
                 stillNeedsAccessibility: stillNeedsAccessibility, lookup: lookup)
            .map { $0?.position(for: layout, screens: [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
            .eraseToAnyPublisher()
    }
}

@MainActor
final class CaretPaletteTests: XCTestCase {
    private let screen = CGRect(x: -1440, y: -200, width: 1440, height: 900)

    func testWaitingForAHelperConnectionLeavesAccessibilityAvailable() {
        var checks = 0
        func fallback(_ connection: CaretPalette.Connection, secure: Bool = false) -> CaretPalette.Fallback {
            connection.fallback(enabled: true, secureInput: secure) {
                checks += 1
                return .waiting
            }
        }

        XCTAssertEqual(fallback(.disconnected), .available)
        XCTAssertEqual(fallback(.disconnected, secure: true), .suppressed)
        XCTAssertEqual(fallback(.ready), .available)
        XCTAssertEqual(fallback(.ready, secure: true), .suppressed)
        XCTAssertEqual(checks, 0, "A listener without a verified helper cannot supply a focus answer")
        XCTAssertEqual(fallback(.verified), .waiting)
        XCTAssertEqual(fallback(.verified, secure: true), .suppressed)
        XCTAssertEqual(fallback(.disconnected), .available)
        XCTAssertEqual(fallback(.ready), .available)
        XCTAssertEqual(checks, 1)
    }

    func testUnverifiedSocketsDoNotInterruptAPendingShortcutLookup() {
        let harness = LookupHarness()
        let palette = CaretPalette(lookups: harness.lookups)
        var results: [CGFloat?] = []
        let lookup = harness.lookups.position(in: 42, purpose: .shortcutPlacement) { nil }
            .sink { results.append($0?.point.x) }
        var connections: [CaretPalette.Connection] = []
        let checks = palette.connectionChecks.sink { connections.append(palette.connection) }
        let changes = palette.changes.sink { XCTFail("An unverified socket cannot change caret tracking") }
        defer { lookup.cancel(); checks.cancel(); changes.cancel() }

        for _ in 0..<2 {
            palette.receive(.ready)
            palette.receive(.ready)
            palette.heartbeat()
            palette.receive(.position(CaretPosition(session: "session", pid: 42,
                                                    uptime: ProcessInfo.processInfo.systemUptime,
                                                    rect: "", pending: true, focusID: "")))
            XCTAssertEqual(palette.connection.fallback(enabled: true, secureInput: false) { .waiting }, .available)
            palette.disconnect()
            palette.confirmConnection()
            XCTAssertFalse(palette.isConnected)
        }
        XCTAssertEqual(connections, [.ready, .ready, .disconnected, .ready, .ready, .disconnected])
        harness.finish(x: 7, after: 0.35)
        XCTAssertEqual(results, [7])
        XCTAssertEqual(harness.started.count, 1)
    }

    func testAccessibilityFallbackExcludesSecureFieldsBeforeMeasuringTheirBounds() {
        XCTAssertFalse(UIElement.permitsCaretGeometry(for: .textField) { .secureTextField })
        XCTAssertFalse(UIElement.permitsCaretGeometry(for: .textField) { throw AXError.cannotComplete })
        XCTAssertTrue(UIElement.permitsCaretGeometry(for: .textField) { .searchField })
        XCTAssertTrue(UIElement.permitsCaretGeometry(for: .comboBox) { throw AXError.noValue })
        XCTAssertTrue(UIElement.permitsCaretGeometry(for: .textArea) { throw AXError.attributeUnsupported })
        XCTAssertTrue(UIElement.permitsCaretGeometry(for: .textField) { nil })
        XCTAssertFalse(UIElement.permitsCaretGeometry(for: .button) {
            XCTFail("A non-input element needs no subrole lookup")
            return nil
        })
    }

    func testOwnSettingsNeverUsesAccessibilityFallback() {
        let palette = CaretPalette()
        XCTAssertTrue(palette.suppressesAccessibilityFallback(for: .current))
        XCTAssertNil(palette.point(for: .current))
    }

    func testWatchingOwnSettingsCompletesWithoutRegisteringAccessibility() {
        var completed = false
        let subscription = NSRunningApplication.current
            .watchAX([.focusedUIElementChanged], [.application])
            .sink(receiveCompletion: { _ in completed = true }, receiveValue: { _ in
                XCTFail("Our own process must not produce accessibility events")
            })
        XCTAssertTrue(completed)
        subscription.cancel()
    }

    func testSlowFocusReadLeavesMainThreadResponsiveAndCleansUpOnWorker() async {
        let reading = expectation(description: "Worker started reading focus")
        let delivered = expectation(description: "Focus delivered")
        let stopped = expectation(description: "Observer stopped on its worker")
        let releaseRead = DispatchSemaphore(value: 0)
        var observer: CaretFocusObserver? = CaretFocusObserver(connect: { pid, _ in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(pid, 42)
            let owner = Thread.current
            return CaretFocusObserver.Connection(read: {
                XCTAssertTrue(Thread.current === owner)
                reading.fulfill()
                XCTAssertEqual(releaseRead.wait(timeout: .now() + 5), .success)
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: {
                XCTAssertTrue(Thread.current === owner)
                stopped.fulfill()
            })
        }, onChange: { update in
            XCTAssertEqual(update.pid, 42)
            XCTAssertEqual(update.generation, 7)
            XCTAssertEqual(update.state, .input)
            delivered.fulfill()
        })
        observer?.watch(pid: 42, generation: 7)
        await fulfillment(of: [reading], timeout: 2)
        // This continuation must run while the worker is still blocked.
        XCTAssertTrue(Thread.isMainThread)
        releaseRead.signal()
        await fulfillment(of: [delivered], timeout: 2)
        observer = nil
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testAppSwitchDiscardsSlowResultAndSkipsIntermediateApps() async {
        let reading = expectation(description: "Old app query started")
        let latest = expectation(description: "Latest app focus delivered")
        let stopped = expectation(description: "Both observers cleaned up")
        stopped.expectedFulfillmentCount = 2
        let releaseRead = DispatchSemaphore(value: 0)
        var observer: CaretFocusObserver? = CaretFocusObserver(connect: { pid, _ in
            XCTAssertNotEqual(pid, 43, "An obsolete app must not create an observer")
            return CaretFocusObserver.Connection(read: {
                if pid == 42 {
                    reading.fulfill()
                    XCTAssertEqual(releaseRead.wait(timeout: .now() + 5), .success)
                }
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: { stopped.fulfill() })
        }, onChange: { update in
            XCTAssertEqual(update.pid, 44)
            XCTAssertEqual(update.generation, 3)
            latest.fulfill()
        })
        observer?.watch(pid: 42, generation: 1)
        await fulfillment(of: [reading], timeout: 2)
        observer?.watch(pid: 43, generation: 2)
        observer?.watch(pid: 44, generation: 3)
        releaseRead.signal()
        await fulfillment(of: [latest], timeout: 2)
        observer = nil
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testStoppingFocusObservationDiscardsPendingRead() async {
        let reading = expectation(description: "Query started")
        let stopped = expectation(description: "Observation stopped")
        let releaseRead = DispatchSemaphore(value: 0)
        let observer = CaretFocusObserver(connect: { _, _ in
            CaretFocusObserver.Connection(read: {
                reading.fulfill()
                XCTAssertEqual(releaseRead.wait(timeout: .now() + 5), .success)
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: { stopped.fulfill() })
        }, onChange: { _ in XCTFail("Stopped observation must not deliver focus") })
        observer.watch(pid: 42, generation: 1)
        await fulfillment(of: [reading], timeout: 2)
        observer.watch(pid: nil, generation: 2)
        releaseRead.signal()
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testFocusNotificationBurstUsesOneAdditionalRead() async {
        let delivered = expectation(description: "Coalesced focus update")
        let stopped = expectation(description: "Observation stopped")
        var observer: CaretFocusObserver? = CaretFocusObserver(connect: { _, changed in
            var reads = 0
            return CaretFocusObserver.Connection(read: {
                reads += 1
                if reads == 1 {
                    for _ in 0..<20 { changed(.focusedUIElementChanged) }
                }
                return CaretFocusObserver.Focus(element: nil, state: reads == 1 ? .input : .nonInput)
            }, stop: {
                XCTAssertEqual(reads, 2)
                stopped.fulfill()
            })
        }, onChange: { update in
            if update.state == .nonInput { delivered.fulfill() }
        })
        observer?.watch(pid: 42, generation: 1)
        await fulfillment(of: [delivered], timeout: 2)
        observer = nil
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testFailedFocusReadInvalidatesPreviousFieldAndCanRecover() async {
        let recovered = expectation(description: "Focus recovered after timeout")
        var states: [CaretPalette.TextFocus] = []
        let observer = CaretFocusObserver(connect: { _, changed in
            var reads = 0
            return CaretFocusObserver.Connection(read: {
                reads += 1
                if reads < 3 { changed(.focusedUIElementChanged) }
                if reads == 2 { throw AXError.cannotComplete }
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: {})
        }, onChange: { update in
            states.append(update.state)
            if states.count == 3 {
                XCTAssertEqual(states, [.input, .unavailable, .input])
                recovered.fulfill()
            }
        })
        observer.watch(pid: 42, generation: 1)
        await fulfillment(of: [recovered], timeout: 2)
        XCTAssertFalse(CaretPalette.TextFocus.unavailable.permitsCaret)
        withExtendedLifetime(observer) {}
    }

    func testFocusUpdateRejectsOldAppSessionAndOutOfOrderField() {
        let update = CaretFocusObserver.Update(pid: 42, generation: 3, state: .input, uptime: 10)
        XCTAssertTrue(update.isCurrent(generation: 3, pid: 42, since: 9))
        XCTAssertFalse(update.isCurrent(generation: 4, pid: 42, since: 9))
        XCTAssertFalse(update.isCurrent(generation: 3, pid: 43, since: 9))
        XCTAssertFalse(update.isCurrent(generation: 3, pid: 42, since: 11))
    }

    func testFocusReadDuringTemporaryActivationRefreshesOnRestoration() async {
        let reading = expectation(description: "Initial focus read started")
        let deferred = expectation(description: "Focus result rejected while temporary window is frontmost")
        let restored = expectation(description: "Unchanged focus delivered after restoration")
        let stopped = expectation(description: "Both observer connections stopped")
        stopped.expectedFulfillmentCount = 2
        let releaseRead = DispatchSemaphore(value: 0)
        defer { releaseRead.signal() }
        var focus = CaretPalette.FocusReadiness()
        var generation = 1
        var focusedAt = ProcessInfo.processInfo.systemUptime
        var frontmostPID: pid_t = 42
        var reads = 0
        focus.begin(pid: 42, at: focusedAt)

        var observer: CaretFocusObserver? = CaretFocusObserver(connect: { pid, _ in
            XCTAssertEqual(pid, 42)
            return CaretFocusObserver.Connection(read: {
                reads += 1
                if reads == 1 {
                    reading.fulfill()
                    XCTAssertEqual(releaseRead.wait(timeout: .now() + 5), .success)
                }
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: { stopped.fulfill() })
        }, onChange: { update in
            Task { @MainActor in
                let accepted = focus.receive(
                    update, generation: generation, pid: 42,
                    since: focusedAt, frontmostPID: frontmostPID
                )
                if update.generation == 1 {
                    XCTAssertFalse(accepted)
                    XCTAssertEqual(focus.state, .pending)
                    XCTAssertTrue(focus.needsRefresh)
                    deferred.fulfill()
                } else {
                    XCTAssertEqual(update.generation, 2)
                    XCTAssertTrue(accepted)
                    XCTAssertEqual(focus.state, .input)
                    XCTAssertFalse(focus.needsRefresh)
                    restored.fulfill()
                }
            }
        })
        observer?.watch(pid: 42, generation: generation)
        await fulfillment(of: [reading], timeout: 2)
        frontmostPID = 1
        releaseRead.signal()
        await fulfillment(of: [deferred], timeout: 2)
        XCTAssertFalse(focus.state.permitsCaret)

        frontmostPID = 42
        if focus.needsRefresh {
            generation += 1
            focusedAt = ProcessInfo.processInfo.systemUptime
            focus.begin(pid: 42, at: focusedAt)
            observer?.watch(pid: 42, generation: generation)
        }
        await fulfillment(of: [restored], timeout: 2)
        XCTAssertTrue(focus.state.permitsCaret)
        observer = nil
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testAcceptedFocusDoesNotRequireRestorationRefresh() {
        var focus = CaretPalette.FocusReadiness()
        focus.begin(pid: 42, at: 10)
        let update = CaretFocusObserver.Update(pid: 42, generation: 1, state: .input, uptime: 10.1)

        XCTAssertTrue(focus.receive(update, generation: 1, pid: 42, since: 10, frontmostPID: 42))
        XCTAssertEqual(focus.state, .input)
        XCTAssertFalse(focus.needsRefresh)
    }

    func testObsoleteFocusResultsDoNotRequireRestorationRefresh() {
        let updates = [
            CaretFocusObserver.Update(pid: 42, generation: 1, state: .input, uptime: 10.1),
            CaretFocusObserver.Update(pid: 43, generation: 2, state: .input, uptime: 10.1),
            CaretFocusObserver.Update(pid: 42, generation: 2, state: .input, uptime: 9.9),
        ]
        for update in updates {
            var focus = CaretPalette.FocusReadiness()
            focus.begin(pid: 42, at: 10)

            XCTAssertFalse(focus.receive(update, generation: 2, pid: 42, since: 10, frontmostPID: 1))
            XCTAssertEqual(focus.state, .pending)
            XCTAssertFalse(focus.needsRefresh)
        }
    }

    func testNewFocusBindingClearsRestorationRefresh() {
        var focus = CaretPalette.FocusReadiness()
        focus.begin(pid: 42, at: 10)
        let update = CaretFocusObserver.Update(pid: 42, generation: 1, state: .input, uptime: 10.1)
        XCTAssertFalse(focus.receive(update, generation: 1, pid: 42, since: 10, frontmostPID: 1))
        XCTAssertTrue(focus.needsRefresh)

        focus.begin(pid: 43, at: 11)

        XCTAssertFalse(focus.needsRefresh)
        XCTAssertEqual(focus.state, .pending)
        XCTAssertEqual(focus.confirmation?.pid, 43)
        XCTAssertEqual(focus.confirmation?.uptime, 11)
    }

    func testFailedFocusConnectionRetriesWithoutAnAccessibilityNotification() async {
        let recovered = expectation(description: "Connection recovered after app startup")
        var attempts = 0
        var states: [CaretPalette.TextFocus] = []
        let observer = CaretFocusObserver(connect: { _, _ in
            attempts += 1
            if attempts == 1 { throw AXError.cannotComplete }
            return CaretFocusObserver.Connection(read: {
                CaretFocusObserver.Focus(element: nil, state: .unknown)
            }, stop: {})
        }, onChange: { update in
            states.append(update.state)
            if update.state == .unknown {
                XCTAssertEqual(states, [.unavailable, .unknown])
                XCTAssertEqual(attempts, 2)
                recovered.fulfill()
            }
        })
        observer.watch(pid: 42, generation: 1)
        await fulfillment(of: [recovered], timeout: 2)
        withExtendedLifetime(observer) {}
    }

    func testFailedFocusReadRetriesWithoutAnAccessibilityNotification() async {
        let recovered = expectation(description: "Focus recovered without another notification")
        var states: [CaretPalette.TextFocus] = []
        let observer = CaretFocusObserver(connect: { _, _ in
            var reads = 0
            return CaretFocusObserver.Connection(read: {
                reads += 1
                if reads == 1 { throw AXError.cannotComplete }
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: {})
        }, onChange: { update in
            states.append(update.state)
            if update.state == .input {
                XCTAssertEqual(states, [.unavailable, .input])
                recovered.fulfill()
            }
        })
        observer.watch(pid: 42, generation: 1)
        await fulfillment(of: [recovered], timeout: 2)
        withExtendedLifetime(observer) {}
    }

    func testAppSwitchCancelsFailedFocusConnectionRetry() async {
        let failed = expectation(description: "Old app connection failed")
        let switched = expectation(description: "New app focus delivered")
        let retriedOldApp = expectation(description: "Old app must not reconnect")
        retriedOldApp.isInverted = true
        var oldAttempts = 0
        let observer = CaretFocusObserver(connect: { pid, _ in
            if pid == 42 {
                oldAttempts += 1
                if oldAttempts > 1 { retriedOldApp.fulfill() }
                throw AXError.cannotComplete
            }
            return CaretFocusObserver.Connection(read: {
                CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: {})
        }, onChange: { update in
            if update.pid == 42 { failed.fulfill() }
            if update.pid == 43 { switched.fulfill() }
        })
        observer.watch(pid: 42, generation: 1)
        await fulfillment(of: [failed], timeout: 2)
        observer.watch(pid: 43, generation: 2)
        await fulfillment(of: [switched], timeout: 2)
        await fulfillment(of: [retriedOldApp], timeout: 0.6)
        withExtendedLifetime(observer) {}
    }

    func testKnownNonInputFocusCannotDisplayCaret() {
        for role: Role in [.webArea, .button, .link, .staticText, .checkBox] {
            XCTAssertFalse(CaretPalette.TextFocus(role: role).permitsCaret)
        }
    }

    func testEditableFocusAllowsCaretTracking() {
        for role: Role in [.textArea, .textField, .comboBox] {
            XCTAssertEqual(CaretPalette.TextFocus(role: role), .input)
        }
    }

    func testCustomEditorWithNoAXTextRoleKeepsHelperTracking() {
        for role: Role? in [.window, .group, nil] {
            XCTAssertEqual(CaretPalette.TextFocus(role: role), .unknown)
            XCTAssertTrue(CaretPalette.TextFocus(role: role).permitsCaret)
        }
    }

    func testAcquiringNewFieldInvalidatesOldFieldConfirmation() {
        let previous = CaretPalette.Confirmation(pid: 42, uptime: 10)
        let next = CaretPalette.Confirmation(pid: 42, uptime: 10.1)
        XCTAssertFalse(previous.isCurrent(for: 42, now: 10.2, focusedAt: 10.1))
        XCTAssertTrue(next.isCurrent(for: 42, now: 10.2, focusedAt: 10.1))
    }

    func testCodexShortTextJumpIsConfirmedRegardlessOfDistance() {
        var filter = CaretGeometryFilter()
        let previous = CGRect(x: 612, y: 152, width: 1, height: 16)
        let transient = CGRect(x: 605, y: 152, width: 1, height: 16)
        let current = CGRect(x: 620, y: 152, width: 1, height: 16)
        _ = filter.accept(previous, at: 10)
        XCTAssertNil(filter.accept(transient, at: 10.1, confirmEveryChange: true))
        XCTAssertNil(filter.accept(current, at: 10.119, confirmEveryChange: true))
        XCTAssertEqual(filter.accept(current, at: 10.139, confirmEveryChange: true), current)
    }

    func testCodexFirstPositionIsConfirmedBeforeBeingDisplayed() {
        var filter = CaretGeometryFilter()
        let transient = CGRect(x: 605, y: 152, width: 1, height: 16)
        let current = CGRect(x: 612, y: 152, width: 1, height: 16)
        XCTAssertNil(filter.accept(transient, at: 10, confirmEveryChange: true))
        XCTAssertNil(filter.accept(current, at: 10.02, confirmEveryChange: true))
        XCTAssertEqual(filter.accept(current, at: 10.04, confirmEveryChange: true), current)
    }

    func testCodexRealBackspaceAndArrowMovementAreNotDiscarded() {
        var filter = CaretGeometryFilter()
        _ = filter.accept(CGRect(x: 620, y: 152, width: 1, height: 16), at: 10)
        let backward = CGRect(x: 612, y: 152, width: 1, height: 16)
        XCTAssertNil(filter.accept(backward, at: 10.1, confirmEveryChange: true))
        XCTAssertEqual(filter.accept(backward, at: 10.12, confirmEveryChange: true), backward)
        XCTAssertEqual(filter.accept(backward, at: 10.13, confirmEveryChange: true), backward)
    }

    func testCodexChangingGeometryCannotBypassConfirmationAfterTimeout() {
        var filter = CaretGeometryFilter()
        _ = filter.accept(CGRect(x: 612, y: 152, width: 1, height: 16), at: 10)
        XCTAssertNil(filter.accept(CGRect(x: 620, y: 152, width: 1, height: 16), at: 10.1, confirmEveryChange: true))
        XCTAssertNil(filter.accept(CGRect(x: 628, y: 152, width: 1, height: 16), at: 10.12, confirmEveryChange: true))
        let latest = CGRect(x: 636, y: 152, width: 1, height: 16)
        XCTAssertNil(filter.accept(latest, at: 10.16, confirmEveryChange: true))
        XCTAssertEqual(filter.accept(latest, at: 10.18, confirmEveryChange: true), latest)
    }

    func testNewInputPreventsMatchingTransientPositionsFromConfirmingEachOther() {
        var filter = CaretGeometryFilter()
        let previous = CGRect(x: 612, y: 152, width: 1, height: 16)
        let transient = CGRect(x: 605, y: 152, width: 1, height: 16)
        _ = filter.accept(previous, at: 10)
        for now in stride(from: 10.1, through: 10.5, by: 0.02) {
            XCTAssertNil(filter.accept(transient, at: now, confirmEveryChange: true, activityAt: now - 0.001))
        }
        XCTAssertEqual(filter.accept(previous, at: 10.52, confirmEveryChange: true, activityAt: 10.499), previous)
    }

    func testGenuineMovementCanConfirmAfterInputStops() {
        var filter = CaretGeometryFilter()
        let next = CGRect(x: 620, y: 152, width: 1, height: 16)
        XCTAssertNil(filter.accept(next, at: 10, confirmEveryChange: true, activityAt: 9.99))
        XCTAssertNil(filter.accept(next, at: 10.02, confirmEveryChange: true, activityAt: 10.01))
        XCTAssertEqual(filter.accept(next, at: 10.04, confirmEveryChange: true, activityAt: 10.01), next)
    }

    func testPendingConfirmationDoesNotQueryAccessibility() {
        var queriedAccessibility = false
        var result: PreferencesVM.CursorPosition?
        var emissions = 0
        let subscription = PreferencesVM.preferredCaretPositionPublisher(
            palette: { nil },
            accessibility: {
                queriedAccessibility = true
                return Just((CGPoint(x: 1, y: 2), true)).eraseToAnyPublisher()
            },
            awaitingConfirmation: { true }
        ).sink { result = $0; emissions += 1 }
        XCTAssertEqual(emissions, 1)
        XCTAssertNil(result)
        XCTAssertFalse(queriedAccessibility)
        subscription.cancel()
    }

    func testPendingConfirmationStillUsesFreshLastConfirmedPosition() {
        var queriedAccessibility = false
        var result: PreferencesVM.CursorPosition?
        let subscription = PreferencesVM.preferredCaretPositionPublisher(
            palette: { CGPoint(x: 30, y: 40) },
            accessibility: {
                queriedAccessibility = true
                return Just(nil).eraseToAnyPublisher()
            },
            awaitingConfirmation: { true }
        ).sink { result = $0 }
        XCTAssertEqual(result?.point, CGPoint(x: 30, y: 40))
        XCTAssertFalse(queriedAccessibility)
        subscription.cancel()
    }

    func testConfirmationStartingDuringAccessibilityQuerySuppressesItsResult() {
        let accessibility = PassthroughSubject<PreferencesVM.CursorPosition?, Never>()
        var awaitingConfirmation = false
        var result: PreferencesVM.CursorPosition?
        let subscription = PreferencesVM.preferredCaretPositionPublisher(
            palette: { nil },
            accessibility: { accessibility.eraseToAnyPublisher() },
            awaitingConfirmation: { awaitingConfirmation }
        ).sink { result = $0 }
        awaitingConfirmation = true
        accessibility.send((CGPoint(x: 1, y: 2), true))
        XCTAssertNil(result)
        subscription.cancel()
    }

    func testPendingConfirmationExpiresAndCannotFollowAnotherFocus() {
        let confirmation = CaretPalette.Confirmation(pid: 42, uptime: 10)
        XCTAssertTrue(confirmation.isCurrent(for: 42, now: 10.1, focusedAt: 9))
        XCTAssertFalse(confirmation.isCurrent(for: 42, now: 10.8, focusedAt: 9))
        XCTAssertFalse(confirmation.isCurrent(for: 42, now: 9.9, focusedAt: 9))
        XCTAssertFalse(confirmation.isCurrent(for: 43, now: 10.1, focusedAt: 9))
        XCTAssertFalse(confirmation.isCurrent(for: 42, now: 10.1, focusedAt: 10.05))
    }

    func testCodexReturningToAcceptedPositionCancelsTransientCandidate() {
        var filter = CaretGeometryFilter()
        let previous = CGRect(x: 612, y: 152, width: 1, height: 16)
        let transient = CGRect(x: 605, y: 152, width: 1, height: 16)
        _ = filter.accept(previous, at: 10)
        XCTAssertNil(filter.accept(transient, at: 10.1, confirmEveryChange: true))
        XCTAssertEqual(filter.accept(previous, at: 10.12, confirmEveryChange: true), previous)
        XCTAssertNil(filter.accept(transient, at: 10.2, confirmEveryChange: true))
    }

    func testTransientCodexGeometryDoesNotMoveIndicatorBack() {
        var filter = CaretGeometryFilter()
        let previous = CGRect(x: 740, y: 152, width: 1, height: 16)
        let transient = CGRect(x: 605, y: 92, width: 1, height: 16)
        let current = CGRect(x: 747, y: 152, width: 1, height: 16)
        XCTAssertEqual(filter.accept(previous, at: 10), previous)
        XCTAssertNil(filter.accept(transient, at: 10.1))
        XCTAssertNil(filter.accept(transient, at: 10.102))
        XCTAssertEqual(filter.accept(current, at: 10.119), current)
    }

    func testNearbyTypingAndBackspaceStayImmediate() {
        var filter = CaretGeometryFilter()
        for (index, x) in [740.0, 747.0, 754.0, 747.0].enumerated() {
            let rect = CGRect(x: x, y: 152, width: 1, height: 16)
            XCTAssertEqual(filter.accept(rect, at: 10 + Double(index) * 0.02), rect)
        }
    }

    func testRealRowChangeAndHomeKeyAreConfirmed() {
        for target in [CGRect(x: 740, y: 136, width: 1, height: 16),
                       CGRect(x: 100, y: 152, width: 1, height: 16)] {
            var filter = CaretGeometryFilter()
            _ = filter.accept(CGRect(x: 740, y: 152, width: 1, height: 16), at: 10)
            XCTAssertNil(filter.accept(target, at: 10.1))
            XCTAssertEqual(filter.accept(target, at: 10.12), target)
        }
    }

    func testContinuousLargeMovementCannotStarveUpdates() {
        var filter = CaretGeometryFilter()
        _ = filter.accept(CGRect(x: 100, y: 200, width: 1, height: 16), at: 10)
        XCTAssertNil(filter.accept(CGRect(x: 100, y: 180, width: 1, height: 16), at: 10.1))
        XCTAssertNil(filter.accept(CGRect(x: 100, y: 160, width: 1, height: 16), at: 10.12))
        let latest = CGRect(x: 100, y: 120, width: 1, height: 16)
        XCTAssertEqual(filter.accept(latest, at: 10.16), latest)
    }

    func testInvalidGeometryClearsFilterInsteadOfKeepingOldCaret() {
        var filter = CaretGeometryFilter()
        _ = filter.accept(CGRect(x: 100, y: 200, width: 1, height: 16), at: 10)
        XCTAssertEqual(filter.accept(.zero, at: 10.1), .zero)
        let nextField = CGRect(x: 800, y: 600, width: 1, height: 20)
        XCTAssertEqual(filter.accept(nextField, at: 10.2), nextField)
    }

    func testPollingSlowsDownAfterInputStops() {
        var schedule = CaretPollingSchedule()
        XCTAssertEqual(schedule.interval(at: 10), CaretPollingSchedule.idleInterval)
        schedule.noteActivity(at: 10)
        XCTAssertEqual(schedule.interval(at: 10), CaretPollingSchedule.activeInterval)
        XCTAssertEqual(schedule.interval(at: 10.3), CaretPollingSchedule.activeInterval)
        XCTAssertEqual(schedule.interval(at: 10.4), CaretPollingSchedule.idleInterval)
    }

    func testRepeatedActivityKeepsPollingFastThenReturnsToIdle() {
        var schedule = CaretPollingSchedule()
        for now in stride(from: 10.0, through: 12.0, by: 0.1) {
            schedule.noteActivity(at: now)
            XCTAssertEqual(schedule.interval(at: now + 0.09), CaretPollingSchedule.activeInterval)
        }
        XCTAssertEqual(schedule.interval(at: 12.4), CaretPollingSchedule.idleInterval)
    }

    func testNewActivityImmediatelyResumesFastPollingAfterLongIdle() {
        var schedule = CaretPollingSchedule()
        schedule.noteActivity(at: 10)
        XCTAssertEqual(schedule.interval(at: 100), CaretPollingSchedule.idleInterval)
        schedule.noteActivity(at: 100)
        XCTAssertEqual(schedule.interval(at: 100), CaretPollingSchedule.activeInterval)
        XCTAssertLessThan(CaretPollingSchedule.idleInterval, 0.75)
    }

    func testSlowAnswerPausesQueriesToThatAppInProportion() {
        var backoff = CaretQueryBackoff()
        XCTAssertTrue(backoff.allowsQuery(to: 42, at: 10))
        backoff.noteAnswer(from: 42, startedAt: 10, endedAt: 10.04)
        XCTAssertTrue(backoff.allowsQuery(to: 42, at: 10.04))
        for duration: TimeInterval in [0.1, 1.5] {
            // The pause starts when the slow answer arrives, not when it was asked for.
            let endedAt = 11 + duration
            backoff.noteAnswer(from: 42, startedAt: 11, endedAt: endedAt)
            XCTAssertFalse(backoff.allowsQuery(to: 42, at: endedAt + duration * 20 - 0.01))
            XCTAssertTrue(backoff.allowsQuery(to: 42, at: endedAt + duration * 20 + 0.01))
            XCTAssertTrue(backoff.allowsQuery(to: 43, at: endedAt))
        }
        // Another app's quick answer says nothing about this one; its own ends the pause.
        backoff.noteAnswer(from: 43, startedAt: 12.5, endedAt: 12.51)
        XCTAssertFalse(backoff.allowsQuery(to: 42, at: 12.51))
        backoff.noteAnswer(from: 42, startedAt: 12.5, endedAt: 12.51)
        XCTAssertTrue(backoff.allowsQuery(to: 42, at: 12.51))
    }

    /// Accessibility lookups with a controlled clock. `finish` answers the oldest running one.
    private final class LookupHarness {
        var frontmostPID: pid_t? = 42
        var now: TimeInterval = 100
        var lastInputAt: TimeInterval = 0
        var started: [TimeInterval] = []
        var delays: [(seconds: TimeInterval, end: PassthroughSubject<Void, Never>)] = []
        private var pending: [(CaretLookups.Lookup, CaretLookups.Completion)] = []
        private(set) lazy var lookups = CaretLookups(
            now: { self.now },
            secondsSinceInput: { self.now - self.lastInputAt },
            frontmostPID: { self.frontmostPID },
            delay: {
                let end = PassthroughSubject<Void, Never>()
                self.delays.append(($0, end))
                return end.eraseToAnyPublisher()
            },
            run: { lookup, completion in
                self.started.append(self.now)
                self.pending.append((lookup, completion))
            }
        )

        /// Supply a synthetic position, or run the queued lookup against the current focus.
        func finish(x: CGFloat? = nil, after duration: TimeInterval) {
            guard !pending.isEmpty else { return XCTFail("No lookup running") }
            let startedAt = started[started.count - pending.count]
            let (lookup, completion) = pending.removeFirst()
            now = max(now, startedAt + duration)
            let result: Result<CaretLookups.Position?, Error>
            if let x {
                result = .success(CursorRectInfo(rect: CGRect(x: x, y: 300, width: 0, height: 20), kind: .caret))
            } else {
                result = Result(catching: lookup)
            }
            completion(result, startedAt, startedAt + duration)
        }

        func request(pid: pid_t = 42, repeated: Bool = true, _ receive: @escaping (CGFloat?) -> Void) -> AnyCancellable {
            lookups.position(in: pid, purpose: repeated ? .tracking : .placement) { nil }.sink { receive($0?.point.x) }
        }

        func type() {
            now += 0.12
            lastInputAt = now
        }
    }

    func testSharedActivationAndCachedTrackingProjectTheSameReadForEachLayout() {
        let harness = LookupHarness()
        var points: [String: CGPoint] = [:]
        let label = harness.lookups.position(
            in: 42, purpose: .placement, activationID: "show", layout: .init(position: .below, height: 36)
        ) { nil }.sink { points["label"] = $0?.point }
        let dot = harness.lookups.position(
            in: 42, purpose: .tracking, layout: .init(position: .below, height: 8)
        ) { nil }.sink { points["dot"] = $0?.point }
        harness.finish(x: 401, after: 0.1)
        let moved = harness.lookups.position(
            in: 42, purpose: .tracking, layout: .init(position: .above, height: 8)
        ) { nil }.sink { points["moved"] = $0?.point }
        defer {
            label.cancel()
            dot.cancel()
            moved.cancel()
        }

        XCTAssertEqual(harness.started.count, 1)
        XCTAssertEqual(points["label"], CGPoint(x: 401, y: 258))
        XCTAssertEqual(points["dot"], CGPoint(x: 401, y: 286))
        XCTAssertEqual(points["moved"], CGPoint(x: 401, y: 326))
    }

    private final class TrackingHarness {
        let harness = LookupHarness()
        let quiet = PassthroughSubject<Date, Never>()
        var helper: CGFloat?
        var lookup: CaretLookups.Lookup = { nil }
        var received: [CGFloat?] = []
        lazy var gate = CaretQueryGate<CGFloat>(
            now: { [unowned self] in harness.now },
            tracking: (harness.lookups, 42),
            delay: { [unowned self] _ in quiet.eraseToAnyPublisher() },
            helper: { [unowned self] in helper },
            query: { [unowned self] in
                harness.lookups.position(in: 42, purpose: .tracking, lookup: lookup)
                    .map { $0?.point.x ?? 0 }
                    .eraseToAnyPublisher()
            },
            send: { [unowned self] in received.append($0) }
        )

        func triggerDelay() {
            gate.receive(.resumed)
            harness.finish(x: 1, after: 0.1)
            harness.type()
            gate.receive(.text)
            harness.now += CaretLookups.typingPause + 0.01
            quiet.send(Date())
        }
    }

    func testTypingGateAllowsALabelWhileTheDotIsHiddenEvenForAShortReply() async {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        let harness = tracking.harness
        // This is slow enough for the typing gate but below the per-app backoff.
        harness.finish(x: 1, after: 0.035)
        harness.type()
        tracking.gate.receive(.text)
        XCTAssertEqual(tracking.received, [1, nil])

        let fallback = CGPoint(x: 200, y: 300)
        let decided = expectation(description: "Selected a visible indicator")
        let show = PreferencesVM.positionUnlessCaretAvailablePublisher(
            caret: PreferencesVM.visibleCaretPublisher(
                harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil },
                isVisible: { (tracking.received.last ?? nil) != nil }
            ),
            fallback: { Just((.nearMouse, fallback)).eraseToAnyPublisher() }
        ).sink {
            XCTAssertEqual($0?.point, fallback)
            decided.fulfill()
        }
        defer { show.cancel() }
        harness.finish(x: 2, after: 0.035)
        await fulfillment(of: [decided], timeout: 2)
    }

    func testObserverAttachmentInvalidatesGeometryReadDuringStartup() {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.activated)
        let harness = tracking.harness
        harness.now += TimeInterval(AXWatchRetry.messagingTimeout)
        tracking.quiet.send(Date())
        harness.finish(x: 1, after: 0.2)
        XCTAssertEqual(tracking.received.last, 1)

        // The field changed without an input event while the observer was attaching.
        tracking.gate.receive(.refresh)
        XCTAssertEqual(tracking.received.last, 0, "The old field must not be shown during the pause")
        XCTAssertEqual(harness.started.count, 1)
        harness.now += 4.1
        tracking.gate.receive(.poll)
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(tracking.received.last, 2)
    }

    func testSelectionDuringScrollingInvalidatesPendingAndCachedActivationPositions() {
        for inFlight in [true, false] {
            let tracking = TrackingHarness()
            let harness = tracking.harness
            defer { tracking.gate.cancel() }
            tracking.gate.receive(.scrolling)
            var labels: [CGFloat?] = []
            let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                .sink { labels.append($0?.point.x) }
            defer { label.cancel() }
            if !inFlight { harness.finish(x: 1, after: 0.35) }
            harness.now += 0.1
            tracking.gate.receive(.text)
            harness.now += 0.2
            tracking.gate.receive(.resumed)
            if inFlight { harness.finish(x: 1, after: 0.35) }
            XCTAssertEqual(labels, inFlight ? [nil] : [1])
            XCTAssertEqual(tracking.received, [nil, 0], "The point from before the edit must stay hidden")
            XCTAssertEqual(harness.started.count, 1, "Scrolling does not end the app pause")
            harness.now += 7.1
            tracking.gate.receive(.poll)
            harness.finish(x: 2, after: 0.002)
            XCTAssertEqual(tracking.received.last, 2)
        }
    }

    func testGateDoesNotRedisplayTheOldSelectionDuringAnAppPause() {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        harness.finish(x: 1, after: 0.35)
        tracking.gate.receive(.text) // The editor moved the selection without any keyboard input.
        harness.now += CaretLookups.typingPause + 0.01
        tracking.quiet.send(Date())
        XCTAssertEqual(tracking.received, [1, nil, 0], "The stale point must not be restored")
        XCTAssertEqual(harness.started.count, 1)
        harness.now += 7
        tracking.gate.receive(.poll)
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(tracking.received.last, 2)
    }

    func testSpacedPollsHideStaleGeometryEvenWithoutASelectionNotification() {
        for moved in [false, true] {
            let tracking = TrackingHarness()
            let harness = tracking.harness
            defer { tracking.gate.cancel() }
            tracking.gate.receive(.resumed)
            harness.finish(x: 1, after: 0.35)
            if moved { harness.type() }
            for second in 1...6 {
                harness.now = 100 + Double(second)
                tracking.gate.receive(.poll)
                XCTAssertEqual(tracking.received.last ?? nil, moved ? nil : 1)
                XCTAssertEqual(harness.started.count, 1, "No extra AX calls during the app pause")
            }
            harness.now = 108
            tracking.gate.receive(.poll)
            harness.finish(x: 2, after: 0.002)
            XCTAssertEqual(tracking.received.last, 2)
        }
    }

    func testSpacedPollClearsAnInvalidatedTerminalPaneWithoutQueryingTheApp() {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        harness.finish(x: 1, after: 0.35)
        harness.lookups.focusChanged(in: 43, confirmedAt: harness.now)
        harness.now = 101
        tracking.gate.receive(.poll)
        XCTAssertEqual(tracking.received, [1], "The floating panel still owns the caret")

        harness.lookups.focusChanged() // Another client changed the terminal pane.
        harness.now = 102
        tracking.gate.receive(.poll)
        XCTAssertEqual(tracking.received, [1, nil])
        XCTAssertEqual(harness.started.count, 1)
    }

    func testSkippedPollCanRefreshTheDotFromAShortcutInTheSameField() {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }

        tracking.gate.receive(.resumed)
        harness.finish(x: 1, after: 0.35)

        // Keyboard feedback completes between polls. Its result is current,
        // but its slow reply postpones the next actual Accessibility request.
        for index in 0 ..< 3 {
            let nextPoll = TimeInterval(101 + 3 * index)
            let x = CGFloat(index + 2)
            harness.type()
            let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show-\(index)") { nil }
                .sink { XCTAssertEqual($0?.point.x, x) }
            defer { label.cancel() }
            harness.finish(x: x, after: 0.35)
            harness.now = nextPoll
            tracking.gate.receive(.poll)
            XCTAssertEqual(tracking.received.last, x)
            harness.now += 1
            tracking.gate.receive(.poll)
            XCTAssertEqual(tracking.received.count, index + 2, "A cached label should be used once")
            XCTAssertEqual(harness.started.count, index + 2, "A skipped poll must not issue another request")
            harness.now += 1
        }
    }

    func testSkippedPollReusesTheShortcutAfterAMissingCaretOrAModerateReply() {
        for duration in [0.035, 0.35] {
            for initial: CGFloat? in [nil, 1] {
                let tracking = TrackingHarness()
                let harness = tracking.harness
                defer { tracking.gate.cancel() }
                tracking.gate.receive(.resumed)
                harness.finish(x: initial, after: duration)

                for second in 1 ... 3 {
                    // A modifier-only shortcut can reveal a moved field without a key-down event.
                    if second == 2 { harness.now += 0.12 } else { harness.type() }
                    let x = CGFloat(second + 1)
                    let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show-\(second)") { nil }
                        .sink { XCTAssertEqual($0?.point.x, x) }
                    defer { label.cancel() }
                    harness.finish(x: x, after: duration)
                    harness.now = 100 + Double(second)
                    tracking.gate.receive(.poll)
                    XCTAssertEqual(tracking.received.last, x, "First position \(String(describing: initial)), duration \(duration)")
                    XCTAssertEqual(harness.started.count, second + 1, "A label supplied the new position")
                }
            }
        }
    }

    func testSkippedPollClearsTheDotWhenAShortcutConfirmsTheCaretIsMissing() {
        for duration in [0.035, 0.35] {
            for focusReadFails in [false, true] {
                let tracking = TrackingHarness()
                let harness = tracking.harness
                defer { tracking.gate.cancel() }
                tracking.gate.receive(.resumed)
                harness.finish(x: 1, after: 0.35)
                XCTAssertEqual(tracking.received, [1])

                // A modifier-only shortcut can discover a missing caret without any key-down or selection event.
                harness.now = 100.5
                let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") {
                    if focusReadFails { throw UIElement.CursorLookupError.missingFocus }
                    return nil
                }.sink { XCTAssertNil($0) }
                defer { label.cancel() }
                harness.finish(after: duration)
                harness.now = 101
                tracking.gate.receive(.poll)
                XCTAssertEqual(tracking.received.last == 1, focusReadFails, "A failed focus lookup cannot clear a valid dot")
                XCTAssertEqual(harness.started.count, 2, "A skipped poll must not ask the app again")
            }
        }
    }

    func testSkippedPollReusesAShortcutAfterTypingInANewFieldDuringBackoff() {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        harness.finish(x: 1, after: 0.35)

        harness.now = 100.5
        harness.lookups.focusChanged(in: 42)
        tracking.gate.receive(.focus)
        harness.type()
        tracking.gate.receive(.text)
        harness.now += CaretLookups.typingPause + 0.01
        tracking.quiet.send(Date())
        XCTAssertEqual(tracking.received, [1, nil, 0, nil, 0])
        XCTAssertEqual(harness.started.count, 1, "The app is still paused after the edit")

        harness.now = 101
        let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
            .sink { XCTAssertEqual($0?.point.x, 2) }
        defer { label.cancel() }
        harness.finish(x: 2, after: 0.35)
        harness.now = 102
        tracking.gate.receive(.poll)
        XCTAssertEqual(tracking.received.last, 2, "The shortcut read the new field after the edit")
        XCTAssertEqual(harness.started.count, 2, "The skipped poll should reuse the shortcut")
    }

    func testSkippedPollReusesAShortcutAfterFailedInitialTrackingOnlyInTheSameField() {
        for duration in [0.035, 0.35] {
            for changedField in [false, true] {
                let tracking = TrackingHarness()
                let harness = tracking.harness
                defer { tracking.gate.cancel() }
                tracking.lookup = { throw UIElement.CursorLookupError.missingFocus }
                tracking.gate.receive(.refresh)
                harness.finish(after: 0.005)
                XCTAssertEqual(tracking.received, [0])

                harness.now = 100.1
                if changedField { harness.lookups.focusChanged(in: 42) }
                harness.now = 100.2
                var shortcut: CGFloat?
                let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                    .sink { shortcut = $0?.point.x }
                defer { label.cancel() }
                harness.finish(x: 2, after: duration)
                XCTAssertEqual(shortcut, 2)

                harness.now = 101
                tracking.gate.receive(.poll)
                XCTAssertEqual(tracking.received, changedField ? [0, nil] : [0, 2])
                XCTAssertEqual(harness.started.count, 2, "A skipped poll must not ask the app again")
            }
        }
    }

    func testSkippedPollUsesALaterShortcutOnlyAfterTrackingTheNewField() {
        for trackedNewField in [false, true] {
            let tracking = TrackingHarness()
            let harness = tracking.harness
            defer { tracking.gate.cancel() }
            tracking.gate.receive(.resumed)
            harness.finish(x: 1, after: 0.35)

            harness.now = 100.5
            harness.lookups.focusChanged(in: 42)
            if trackedNewField {
                tracking.gate.receive(.focus)
                XCTAssertEqual(tracking.received.last, 0, "The app pause prevents reading the new field")
            }
            XCTAssertEqual(harness.started.count, 1)

            // The label starts after the focus attempt has finished, so the tracker cannot join its read.
            harness.now = 100.6
            let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                .sink { XCTAssertEqual($0?.point.x, 2) }
            defer { label.cancel() }
            harness.finish(x: 2, after: 0.35)
            harness.now = 101
            tracking.gate.receive(.poll)
            XCTAssertEqual(tracking.received.last ?? nil, trackedNewField ? 2 : nil)
            XCTAssertEqual(harness.started.count, 2)
        }
    }

    func testShortcutRestoresAHiddenCaretOnlyInTheSameField() {
        for moved in [false, true] {
            let tracking = TrackingHarness()
            let harness = tracking.harness
            defer { tracking.gate.cancel() }
            tracking.gate.receive(.resumed)
            harness.finish(x: 1, after: 0.35)
            harness.type()
            tracking.gate.receive(.text)
            harness.now += CaretLookups.typingPause + 0.01
            tracking.quiet.send(Date())
            XCTAssertEqual(tracking.received, [1, nil, 0])

            if moved { harness.lookups.focusChanged(in: 42) }
            harness.type()
            let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                .sink { XCTAssertEqual($0?.point.x, 2) }
            defer { label.cancel() }
            harness.finish(x: 2, after: 0.35)
            harness.now = 102
            tracking.gate.receive(.poll)
            XCTAssertEqual(tracking.received.last ?? nil, moved ? nil : 2)
            XCTAssertEqual(harness.started.count, 2)
        }
    }

    func testPlacementInAnotherPaneCannotRevalidateTheDotOnASkippedPoll() {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        harness.finish(x: 1, after: 0.35)

        // A second tmux client switches panes without any local input.
        harness.now = 101
        harness.lookups.focusChanged(in: 42)
        let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "pane") { nil }
            .sink { XCTAssertEqual($0?.point.x, 2) }
        defer { label.cancel() }
        harness.finish(x: 2, after: 0.35)
        harness.now = 102
        tracking.gate.receive(.poll)
        XCTAssertEqual(tracking.received, [1, nil])
        XCTAssertEqual(harness.started.count, 2, "The poll must respect the app pause")
    }

    func testPaneFocusHidesThePreviousDotAndSharesTheNewLabelsRead() {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        harness.finish(x: 1, after: 0.35)

        harness.now = 101
        harness.lookups.focusChanged(in: 42)
        let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "pane") { nil }
            .sink { XCTAssertEqual($0?.point.x, 2) }
        defer { label.cancel() }
        tracking.gate.receive(.focus)
        XCTAssertEqual(tracking.received, [1, nil])
        harness.finish(x: 2, after: 0.35)
        XCTAssertEqual(tracking.received, [1, nil, 2])
        harness.now = 102
        tracking.gate.receive(.poll)
        XCTAssertEqual(tracking.received.last, 2)
        XCTAssertEqual(harness.started.count, 2)
    }

    func testPaneFocusCancelsTheOldWaitAndSharesTheNewLabelImmediately() throws {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.triggerDelay()
        let pause = try XCTUnwrap(harness.delays.last)
        XCTAssertGreaterThan(pause.seconds, 1)

        harness.lookups.focusChanged(in: 42)
        let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "pane") { nil }
            .sink { XCTAssertEqual($0?.point.x, 2) }
        defer { label.cancel() }
        tracking.gate.receive(.focus)
        harness.finish(x: 2, after: 0.002)
        XCTAssertEqual(tracking.received, [1, nil, nil, 2])

        harness.now += pause.seconds + 0.01
        pause.end.send(())
        XCTAssertEqual(harness.started.count, 2, "The old timer must not start another lookup")
    }

    func testPlacementDoesNotEraseAnEarlierSelectionChangeOnASkippedPoll() {
        for moved in [false, true] {
            let tracking = TrackingHarness()
            let harness = tracking.harness
            defer { tracking.gate.cancel() }
            tracking.gate.receive(.resumed)
            harness.finish(x: 1, after: 0.35)

            harness.now = 101
            if moved { harness.lookups.selectionChanged(in: 42) }
            let label = harness.request(repeated: false) { XCTAssertEqual($0, moved ? 2 : 1) }
            defer { label.cancel() }
            harness.finish(x: moved ? 2 : 1, after: 0.35)
            harness.now = 102
            tracking.gate.receive(.poll)
            XCTAssertEqual(tracking.received, moved ? [1, nil] : [1])
            XCTAssertEqual(harness.started.count, 2)
        }
    }

    func testGateDoesNotCountAnAppPauseAsPartOfTheNextAccessibilityReply() throws {
        let tracking = TrackingHarness()
        let harness = tracking.harness
        defer { tracking.gate.cancel() }
        tracking.triggerDelay()
        XCTAssertEqual(harness.started.count, 1)

        // The typing pause has ended, but the PID still needs more than a second of rest.
        let pause = try XCTUnwrap(harness.delays.last)
        XCTAssertGreaterThan(pause.seconds, 1)
        harness.now += pause.seconds + 0.01
        pause.end.send(())
        harness.finish(x: 2, after: 0.002)
        XCTAssertEqual(tracking.received.last, 2)

        // The app answered in 2 ms. The next keystroke should be tracked immediately.
        harness.type()
        tracking.gate.receive(.text)
        XCTAssertEqual(harness.started.count, 3)
    }

    func testQuickLabelReadRestoresTrackingDuringTypingAndAppPauses() throws {
        for waitingOnApp in [false, true] {
            let tracking = TrackingHarness()
            defer { tracking.gate.cancel() }
            let harness = tracking.harness
            if waitingOnApp {
                tracking.triggerDelay()
                XCTAssertEqual(harness.delays.count, 1)
            } else {
                tracking.gate.receive(.resumed)
                harness.finish(x: 1, after: 0.35)
                harness.type()
                tracking.gate.receive(.text)
            }

            let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                .sink { XCTAssertEqual($0?.point.x, 2) }
            defer { label.cancel() }
            harness.finish(x: 2, after: 0.002)
            harness.type()
            tracking.gate.receive(.text)
            XCTAssertEqual(harness.started.count, 3, "The label already established that this app is fast")
            harness.finish(x: 3, after: 0.002)
            XCTAssertEqual(tracking.received.last, 3)

            harness.now += 3
            tracking.quiet.send(Date())
            if waitingOnApp { try XCTUnwrap(harness.delays.first).end.send(()) }
            XCTAssertEqual(harness.started.count, 3, "The obsolete timer must not fire again")
        }
    }

    func testSkippedPollLetsQueuedTrackerReuseASlowLabelWithoutAnotherLookup() throws {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        let harness = tracking.harness
        tracking.triggerDelay()
        let pause = try XCTUnwrap(harness.delays.last)
        let deadline = harness.now + pause.seconds

        harness.now += 0.02
        let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
            .sink { XCTAssertEqual($0?.point.x, 2) }
        defer { label.cancel() }
        harness.finish(x: 2, after: 0.35)
        harness.now = 101
        tracking.gate.receive(.poll)

        harness.now = deadline + 0.01
        pause.end.send(())
        XCTAssertEqual(tracking.received.last, 2)
        XCTAssertEqual(harness.started.count, 2)
    }

    func testSkippedPollDoesNotKeepAnObsoleteAppPauseAfterAModerateReply() throws {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        let harness = tracking.harness
        tracking.triggerDelay()
        let pause = try XCTUnwrap(harness.delays.last)
        let deadline = harness.now + pause.seconds

        // 35 ms ends the per-app pause but still warrants a typing debounce.
        let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
            .sink { XCTAssertEqual($0?.point.x, 2) }
        defer { label.cancel() }
        harness.finish(x: 2, after: 0.035)
        harness.now = 101
        tracking.gate.receive(.poll)
        harness.type()
        tracking.gate.receive(.text)
        XCTAssertEqual(harness.started.count, 2)
        harness.now += CaretLookups.typingPause + 0.01
        tracking.quiet.send(Date())
        XCTAssertEqual(harness.started.count, 3)
        harness.finish(x: 3, after: 0.035)
        XCTAssertEqual(tracking.received.last, 3)

        harness.now = deadline - 0.05
        tracking.gate.receive(.text)
        harness.now = deadline
        pause.end.send(())
        XCTAssertEqual(harness.started.count, 3, "The previous timer must not interrupt renewed typing")
    }

    func testDelayedLookupCoversOnlyChangesFromBeforeTheReadStarted() throws {
        for changedDuringRead in [false, true] {
            let tracking = TrackingHarness()
            defer { tracking.gate.cancel() }
            tracking.triggerDelay()
            let harness = tracking.harness
            let pause = try XCTUnwrap(harness.delays.last)
            harness.type()
            tracking.gate.receive(.text)
            harness.now += pause.seconds + 0.01
            pause.end.send(())
            XCTAssertEqual(harness.started.count, 2)
            if changedDuringRead {
                harness.now += 0.001
                tracking.gate.receive(.text)
            }
            harness.finish(x: 2, after: 0.002)
            XCTAssertEqual(harness.started.count, changedDuringRead ? 3 : 2)
            if changedDuringRead {
                XCTAssertNil(tracking.received.last ?? nil)
                harness.finish(x: 3, after: 0.002)
            }
            XCTAssertEqual(tracking.received.last, changedDuringRead ? 3 : 2)
        }
    }

    func testFailedDeferredFocusReadCoversOnlyEarlierChanges() throws {
        for changedDuringRead in [false, true] {
            let tracking = TrackingHarness()
            defer { tracking.gate.cancel() }
            tracking.lookup = { throw UIElement.CursorLookupError.missingFocus }
            tracking.triggerDelay()
            let harness = tracking.harness
            let pause = try XCTUnwrap(harness.delays.last)
            let deadline = harness.now + pause.seconds

            harness.type()
            tracking.gate.receive(.text)
            harness.now = deadline + 0.01
            pause.end.send(())
            XCTAssertEqual(harness.started.count, 2)
            if changedDuringRead {
                harness.now += 0.001
                tracking.gate.receive(.text)
            }
            harness.finish(after: 0.005)
            XCTAssertEqual(harness.started.count, 2, "The failed read already checked focus after the queued change")

            // A focus failure leaves the previous slow reply's typing delay in effect.
            harness.now += CaretLookups.typingPause + 0.01
            tracking.quiet.send(Date())
            XCTAssertEqual(harness.started.count, changedDuringRead ? 3 : 2)
            if changedDuringRead {
                harness.finish(x: 3, after: 0.002)
            }
            XCTAssertEqual(tracking.received.last, changedDuringRead ? 3 : 0)
        }
    }

    func testHelperAndScrollingCancelLookupsStillWaitingForTheAppPause() throws {
        for scrolling in [false, true] {
            let tracking = TrackingHarness()
            defer { tracking.gate.cancel() }
            tracking.triggerDelay()
            let harness = tracking.harness
            let pause = try XCTUnwrap(harness.delays.last)
            if scrolling {
                tracking.gate.receive(.scrolling)
            } else {
                tracking.helper = 9
                tracking.gate.receive(.helper)
            }
            harness.now += pause.seconds + 0.01
            pause.end.send(())
            XCTAssertEqual(harness.started.count, 1)
            XCTAssertEqual(tracking.received.last ?? nil, scrolling ? nil : 9)
        }
    }

    func testScrollingCancelsTrackingQueuedBehindAPlacement() {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        let oneTime = tracking.harness.request(repeated: false) { XCTAssertEqual($0, 5) }
        defer { oneTime.cancel() }
        tracking.gate.receive(.resumed)
        tracking.gate.receive(.scrolling)
        tracking.harness.finish(x: 5, after: 0.01)
        XCTAssertEqual(tracking.harness.started.count, 1)
        tracking.gate.receive(.resumed)
        XCTAssertEqual(tracking.harness.started.count, 2)
    }

    func testTrackerSharesTheLabelReadStartedAsHelperSuppressionEnds() {
        for duration: TimeInterval in [0.002, 0.2] {
            let tracking = TrackingHarness()
            defer { tracking.gate.cancel() }
            let harness = tracking.harness
            tracking.helper = 0 // No AX fallback while waiting for helper confirmation.
            tracking.gate.receive(.refresh)
            XCTAssertTrue(harness.started.isEmpty)

            // The waiting label sees the pause report synchronously, before
            // the tracker receives the same update on the main queue.
            harness.now += 0.35
            tracking.helper = nil
            let label = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                .sink { XCTAssertEqual($0?.point.x, 2) }
            defer { label.cancel() }
            tracking.gate.receive(.helper)
            harness.finish(x: 2, after: duration)
            XCTAssertEqual(tracking.received, [0, nil, 2])
            XCTAssertEqual(harness.started.count, 1)
        }
    }

    func testHelperExpiryWaitsForRunningAccessibilityWorkBeforeStartingAnotherQuery() {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        tracking.helper = 9
        tracking.gate.receive(.helper)
        tracking.helper = nil
        tracking.gate.receive(.helper)
        XCTAssertEqual(tracking.harness.started.count, 1, "The superseded AX call is still in flight")
        tracking.harness.finish(x: 1, after: 0.01)
        XCTAssertEqual(tracking.received, [9, nil])
        XCTAssertEqual(tracking.harness.started.count, 2)
        tracking.harness.finish(x: 3, after: 0.01)
        XCTAssertEqual(tracking.received, [9, nil, 3])
    }

    func testExpiredHelperCannotBringBackSupersededAccessibilityGeometry() {
        let tracking = TrackingHarness()
        defer { tracking.gate.cancel() }
        tracking.gate.receive(.resumed)
        tracking.harness.finish(x: 1, after: 0.35)
        tracking.helper = 9
        tracking.gate.receive(.helper)
        tracking.helper = nil
        tracking.gate.receive(.helper)
        XCTAssertEqual(tracking.received, [1, 9, nil, 0])
        XCTAssertEqual(tracking.harness.started.count, 1, "Losing the helper must preserve the app pause")
        tracking.harness.now += 7.1
        tracking.gate.receive(.poll)
        tracking.harness.finish(x: 3, after: 0.01)
        XCTAssertEqual(tracking.received.last, 3)
    }

    func testAccessibilityLookupsInOneAppNeverOverlap() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        // Typing replaces each request with the next one while the first lookup still runs.
        var request = harness.request { results.append($0) }
        for _ in 0..<5 { request = harness.request { results.append($0) } }
        let oneTime = harness.request(repeated: false) { results.append($0) }
        XCTAssertEqual(harness.started.count, 1)
        let other = harness.request(pid: 43) { _ in }
        XCTAssertEqual(harness.started.count, 2)
        // The app is quick, so the waiting requests get a position from after their change.
        harness.finish(x: 1, after: 0.01)
        XCTAssertEqual(results, [])
        XCTAssertEqual(harness.started.count, 3)
        harness.finish(x: 9, after: 0.01)
        harness.finish(x: 2, after: 0.01)
        harness.finish(x: 3, after: 0.01)
        XCTAssertEqual(results, [2, 3])
        [request, oneTime, other].forEach { $0.cancel() }
    }

    private final class FocusNode: UIElement {
        var focusedElement: UIElement?
        var focusedApp: UIElement?
        var focusReadFails = false
        var reads: [String] = []

        override func attribute<T>(_ attribute: String) throws -> T? {
            reads.append(attribute)
            if attribute == "AXFocusedUIElement", focusReadFails { throw AXError.cannotComplete }
            if attribute == "AXFocusedApplication" { return focusedApp as? T }
            return attribute == "AXFocusedUIElement" ? focusedElement as? T : nil
        }
    }

    func testRemoteFieldRequiresTheFocusedHostToConfirmTheSameElement() throws {
        let system = FocusNode(AXUIElementCreateSystemWide())
        let host = FocusNode(AXUIElementCreateApplication(1_000_001))
        let remote = FocusNode(AXUIElementCreateApplication(1_000_002))
        let other = FocusNode(AXUIElementCreateApplication(1_000_003))
        system.focusedElement = remote
        system.focusedApp = host
        host.focusedElement = remote
        _ = try system.getCursorRectInfo(expectedPID: 1_000_001)
        XCTAssertTrue(remote.reads.contains("AXRole"), "A hosted web field should reach the normal caret lookup")

        remote.reads.removeAll()
        host.focusedElement = other
        XCTAssertThrowsError(try system.getCursorRectInfo(expectedPID: 1_000_001))
        system.focusedApp = other
        other.focusedElement = remote
        XCTAssertThrowsError(try system.getCursorRectInfo(expectedPID: 1_000_001))
        XCTAssertTrue(other.reads.isEmpty, "Never ask an unrelated app for its focused field")
        XCTAssertTrue(remote.reads.isEmpty)

        let ownField = FocusNode(AXUIElementCreateApplication(getpid()))
        system.focusedElement = ownField
        system.focusedApp = host
        host.focusedElement = ownField
        XCTAssertThrowsError(try system.getCursorRectInfo(expectedPID: 1_000_001))
        XCTAssertTrue(ownField.reads.isEmpty)
    }

    func testQueuedLookupSkipsOtherProcessesWithoutPausingTheRequestedApp() {
        let harness = LookupHarness()
        let system = FocusNode(AXUIElementCreateSystemWide())
        let original = FocusNode(AXUIElementCreateApplication(1_000_001))
        let other = FocusNode(AXUIElementCreateApplication(1_000_002))
        system.focusedElement = original
        var results: [CGFloat?] = []
        let lookup = harness.lookups.position(in: 1_000_001, purpose: .tracking) {
            _ = try system.getCursorRectInfo(expectedPID: 1_000_001)
            return nil
        }
        var request = lookup.sink { results.append($0?.point.x) }
        system.focusedElement = other
        harness.finish(after: 0.1)
        XCTAssertEqual(results, [nil])
        XCTAssertTrue(other.reads.isEmpty, "Do not query a different process's field")

        // A matching field, including a floating panel, needs no workspace-frontmost check.
        system.focusedElement = original
        request = lookup.sink { results.append($0?.point.x) }
        XCTAssertEqual(harness.started.count, 2)
        harness.finish(after: 0.01)
        XCTAssertTrue(original.reads.contains("AXRole"))
        request.cancel()
    }

    func testMissingOrFailedFocusReadCannotStartOrClearAnAppsPause() {
        for fails in [false, true] {
            let harness = LookupHarness()
            let system = FocusNode(AXUIElementCreateSystemWide())
            system.focusReadFails = fails
            let lookup = harness.lookups.position(in: 42, purpose: .placement) {
                _ = try system.getCursorRectInfo(expectedPID: 42)
                return nil
            }
            var results: [CGFloat?] = []
            var request = lookup.sink { results.append($0?.point.x) }
            harness.finish(after: 0.1)
            request = harness.request { results.append($0) }
            XCTAssertEqual(harness.started.count, 2, "The slow system-wide read had no verified owner")
            harness.finish(x: 7, after: 0.1)
            request = lookup.sink { results.append($0?.point.x) }
            harness.finish(after: 0.01)
            request = harness.request { results.append($0) }
            XCTAssertEqual(harness.started.count, 3, "The app's own pause should still apply")
            XCTAssertEqual(results, [nil, 7, nil, 7])
            request.cancel()
        }
    }

    func testAnswerAfterAnAppSwitchIsNotCountedForTheAppThatAsked() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { results.append($0) }
        harness.frontmostPID = 43
        harness.finish(x: 1, after: 1.5)
        XCTAssertEqual(results, [nil], "It may be the other app's caret")
        harness.frontmostPID = 42
        request = harness.request { results.append($0) }
        XCTAssertEqual(harness.started.count, 2, "The slow answer may have been the other app's too")
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(results, [nil, 2])
        request.cancel()
    }

    func testAnotherFieldDoesNotReuseTheLastPositionButStaysPaused() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { _ in }
        harness.finish(x: 1, after: 1.5)
        // Another app's lookup in between does not replace this one's position.
        request = harness.request(pid: 43) { _ in }
        harness.finish(x: 9, after: 0.01)
        request = harness.request { results.append($0) }
        XCTAssertEqual(results, [1])
        // The app moved the focus itself, without any key press or click.
        harness.lookups.focusChanged(in: 42)
        request = harness.request { results.append($0) }
        XCTAssertEqual(results, [1, nil])
        XCTAssertEqual(harness.started.count, 2)
        request.cancel()
    }

    func testProgrammaticFocusChangeDiscardsAStandaloneShortcutAnswer() {
        for notification in [AXNotification.focusedUIElementChanged, .focusedWindowChanged] {
            let harness = LookupHarness()
            var results: [CGFloat?] = []
            let request = harness.lookups.position(
                in: 42, purpose: .placement(for: .showCurrentInputSource), activationID: "shortcut"
            ) { nil }.sink { results.append($0?.point.x) }
            harness.now += 0.03
            _ = IndicatorWindowController.AlwaysNearMouse.trigger(
                for: notification, pid: 42, lookups: harness.lookups
            )
            harness.finish(x: 1, after: 0.1)
            XCTAssertEqual(results, [nil], "Use the fallback instead of the previous field")
            XCTAssertNil(harness.lookups.lastQueryTiming(in: 42))
            request.cancel()
        }
    }

    func testFieldActivationSurvivesEitherOrderOfTheTwoFocusObservers() {
        for activationFirst in [false, true] {
            let harness = LookupHarness()
            var activation: [CGFloat?] = []
            var tracking: [CGFloat?] = []
            let show = { harness.request(repeated: false) { activation.append($0) } }
            var label = activationFirst ? show() : nil
            harness.lookups.focusChanged()
            let dot = harness.request { tracking.append($0) }
            if !activationFirst { label = show() }
            harness.finish(x: 7, after: 0.1)
            if !activationFirst { harness.finish(x: 7, after: 0.1) }
            XCTAssertEqual(activation, [7])
            XCTAssertEqual(tracking, activationFirst ? [nil] : [7])
            label?.cancel()
            dot.cancel()
        }
    }

    func testTrackingRestartLeavesAnActivationInTheSameFieldIntact() {
        let harness = LookupHarness()
        var activation: [CGFloat?] = []
        var tracking: [CGFloat?] = []
        let show = harness.request(repeated: false) { activation.append($0) }
        harness.lookups.trackingStarted()
        let track = harness.request { tracking.append($0) }
        harness.finish(x: 7, after: 0.1)
        XCTAssertEqual(activation, [7])
        XCTAssertEqual(tracking, [nil], "A new tracking session cannot reuse an earlier session's position")
        XCTAssertEqual(harness.started.count, 1)
        show.cancel()
        track.cancel()
    }

    func testNewFieldRechecksAfterRunningLookupUnlessTheAppNeedsAPause() {
        for duration: TimeInterval in [0.01, 0.1] {
            let harness = LookupHarness()
            var results: [CGFloat?] = []
            var request = harness.request { results.append($0) }
            harness.lookups.focusChanged()
            request = harness.request { results.append($0) }
            XCTAssertTrue(results.isEmpty)
            XCTAssertEqual(harness.started.count, 1)
            harness.finish(x: 1, after: duration)
            if duration < CaretQueryBackoff.slowAnswer {
                XCTAssertEqual(harness.started.count, 2, "A fast app should not have to wait for another poll")
                harness.finish(x: 2, after: 0.01)
                XCTAssertEqual(results, [2])
            } else {
                XCTAssertEqual(harness.started.count, 1)
                XCTAssertEqual(results, [nil])
            }
            request.cancel()
        }
    }

    func testSlowAppIsAskedAgainOnlyAfterItsPauseAndAPauseInTyping() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { results.append($0) }
        harness.finish(x: 1, after: 0.1)
        // Nothing was typed since, so the caret is still there and the app is left alone.
        harness.now += 0.25
        request = harness.request { results.append($0) }
        XCTAssertEqual(results, [1, 1])
        // While typing, the indicator stays where it is.
        for _ in 0..<20 {
            harness.type()
            request = harness.request { results.append($0) }
        }
        XCTAssertEqual(results, [1, 1])
        XCTAssertEqual(harness.started.count, 1)
        // The pause of 2 s is over, so only the typing pause is left.
        XCTAssertEqual(harness.delays.last!.seconds, CaretLookups.typingPause, accuracy: 0.001)
        harness.now += CaretLookups.typingPause + 0.01
        harness.delays.last!.end.send(())
        XCTAssertEqual(harness.started.count, 2)
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(results, [1, 1, 2])
        // A quick answer ends the limit, even while typing.
        harness.type()
        request = harness.request { results.append($0) }
        XCTAssertEqual(harness.started.count, 3)
        request.cancel()
    }

    func testTrackingGateRechecksAfterTheAppsPauseEvenWhenTypingContinues() {
        for duration in [0.125, 0.5, 1.5] {
            let tracking = TrackingHarness()
            let harness = tracking.harness
            tracking.gate.receive(.resumed)
            harness.finish(x: 1, after: duration)
            let deadline = harness.now + duration * CaretQueryBackoff.pauseFactor + CaretLookups.longestLag
            while harness.now < deadline - 0.125 {
                harness.now += 0.125
                harness.lastInputAt = harness.now
                tracking.gate.receive(.text)
                tracking.gate.receive(.poll)
                XCTAssertEqual(harness.started.count, 1)
            }

            harness.now = deadline
            harness.lastInputAt = deadline
            tracking.gate.receive(.text)
            guard harness.started == [100, deadline] else {
                XCTFail("Expected a tracking lookup at \(deadline), got \(harness.started)")
                continue
            }
            harness.finish(x: 2, after: 0.005)
            XCTAssertEqual(harness.started, [100, deadline])
            harness.type()
            tracking.gate.receive(.text)
            XCTAssertEqual(harness.started, [100, deadline, harness.now], "The next keystroke should start a fresh lookup")
            tracking.gate.cancel()
        }
    }

    func testSlowAppIsStillAskedNowAndThenWhenTypingNeverPauses() {
        let harness = LookupHarness()
        var request = harness.request { _ in }
        harness.finish(x: 1, after: 0.1)
        for _ in 0..<100 {
            harness.type()
            request = harness.request { _ in }
            if harness.started.count == 2 { break }
        }
        XCTAssertEqual(harness.now - 100.1, 0.1 * CaretQueryBackoff.pauseFactor + CaretLookups.longestLag, accuracy: 0.13)
        request.cancel()
    }

    func testCancelledProbesCannotKeepAnOldPositionVisibleThroughContinuousTyping() {
        let harness = LookupHarness()
        var visible: CGFloat?
        let receive: (CGFloat?) -> Void = { visible = $0 }
        var request = harness.request(receive)
        harness.finish(x: 1, after: 0.1)
        let displayedAt = harness.now
        XCTAssertEqual(visible, 1)

        // Every forced probe gets another keystroke before the slow reply arrives.
        for tick in 1...80 {
            harness.now = displayedAt + Double(tick) * 0.15
            harness.lastInputAt = harness.now
            let previousCount = harness.started.count
            request = harness.request(receive)
            if harness.started.count > previousCount {
                harness.now += 0.05
                harness.lastInputAt = harness.now
                request = harness.request(receive)
                harness.finish(x: 2, after: 0.1)
            }
            if harness.now - displayedAt >= CaretLookups.longestLag {
                XCTAssertNil(visible, "An undelivered answer cannot refresh the old position")
            }
        }
        XCTAssertEqual(harness.started.count, 3)
        harness.now += 2.1
        request = harness.request(receive)
        harness.finish(x: 3, after: 0.01)
        XCTAssertEqual(visible, 3)
        request.cancel()
    }

    func testProgrammaticSelectionChangeInvalidatesCachedAndQueuedPositions() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { results.append($0) }
        harness.finish(x: 1, after: 0.35)
        harness.lookups.selectionChanged(in: 42)
        harness.now += 0.31
        request = harness.request { results.append($0) }
        XCTAssertEqual(results, [1, nil], "No keyboard or mouse event accompanied the selection change")
        XCTAssertEqual(harness.started.count, 1, "Keep respecting the slow app's pause")

        harness.now += 7
        let activation = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
            .sink { _ in }
        harness.now += 0.005
        harness.lookups.selectionChanged(in: 42)
        request = harness.request { results.append($0) }
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(results, [1, nil], "A queued tracker cannot reuse a pre-change activation")
        XCTAssertEqual(harness.started.count, 3)
        harness.finish(x: 3, after: 0.01)
        XCTAssertEqual(results, [1, nil, 3])
        activation.cancel()
        request.cancel()
    }

    func testFrontmostAppCannotRestoreOrClearTheFloatingPanelsCaret() {
        for pending in [false, true] {
            let harness = LookupHarness()
            var positions: [CGFloat?] = []
            var request = harness.request { positions.append($0) }
            if !pending { harness.finish(x: 1, after: 0.35) }
            // The panel owns the caret. The helper follows a different, still-frontmost process.
            harness.now += 0.05
            harness.lookups.focusChanged(in: 43, confirmedAt: harness.now)
            if pending { harness.finish(x: 1, after: 0.35) }
            request = harness.request { positions.append($0) }
            XCTAssertEqual(positions, [1, 1], "A field change in another app must leave the panel alone")

            harness.now += 0.01
            harness.lookups.selectionChanged(in: 42)
            request = harness.request { positions.append($0) }
            harness.now += 0.01
            harness.lookups.selectionChanged(in: 43)
            request = harness.request { positions.append($0) }
            XCTAssertEqual(positions, [1, 1, nil, nil], "The panel's old position must stay invalid")
            XCTAssertEqual(harness.started.count, 1)
            request.cancel()
        }
    }

    func testWindowFocusAloneInvalidatesThePreviousWindowsCaretDuringBackoff() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { results.append($0) }
        harness.finish(x: 1, after: 0.35)
        XCTAssertTrue(CaretFocusObserver.focusNotifications.contains(.focusedWindowChanged))
        let trigger = IndicatorWindowController.AlwaysNearMouse.trigger(
            for: .focusedWindowChanged, pid: 42, lookups: harness.lookups
        )
        XCTAssertEqual(trigger, .focus)
        request = harness.request { results.append($0) }
        XCTAssertEqual(results, [1, nil])
        XCTAssertEqual(harness.started.count, 1, "Changing documents should not bypass the per-app pause")
        request.cancel()
    }

    func testNewFieldCannotReuseAnEarlierFieldsAnswerDuringTheAppPause() {
        for changesBeforeAnswer in [false, true] {
            let harness = LookupHarness()
            var results: [CGFloat?] = []
            var request = harness.request { results.append($0) }
            if changesBeforeAnswer { harness.lookups.focusChanged() }
            harness.finish(x: 1, after: 0.1)
            XCTAssertEqual(results, changesBeforeAnswer ? [nil] : [1])
            if !changesBeforeAnswer { harness.lookups.focusChanged() }

            // Programmatic focus changes do not necessarily have a matching key or mouse event.
            request = harness.request { results.append($0) }
            XCTAssertEqual(results.count, 2)
            XCTAssertNil(results.last ?? nil)
            XCTAssertEqual(harness.started.count, 1)
            harness.now += 2.1
            request = harness.request { results.append($0) }
            harness.finish(x: 2, after: 0.01)
            XCTAssertEqual(results.last, 2)
            request.cancel()
        }
    }

    func testReturningToAPausedAppClearsTheOtherAppsPinnedCaret() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { results.append($0) }
        harness.finish(x: 1, after: 0.1)
        harness.lookups.trackingStarted()
        request = harness.request(pid: 43) { results.append($0) }
        harness.finish(x: 2, after: 0.01)
        harness.lookups.trackingStarted()
        request = harness.request { results.append($0) }
        XCTAssertEqual(results, [1, 2, nil])
        XCTAssertEqual(harness.started.count, 2)
        request.cancel()
    }

    func testQueuedActivationRechecksTheHelperBeforeStartingAnotherLookup() {
        for helperAvailable in [true, false] {
            let harness = LookupHarness()
            let tracking = harness.request { _ in }
            defer { tracking.cancel() }
            var helper: CGPoint?
            var suppressed = false
            var received: [CGPoint?] = []
            let activation = PreferencesVM.preferredCaretPositionPublisher(
                palette: { helper },
                accessibility: {
                    harness.lookups.position(
                        in: 42, purpose: .placement, activationID: "switch",
                        stillNeedsAccessibility: { helper == nil && !suppressed }
                    ) { nil }
                },
                awaitingConfirmation: { suppressed }
            ).sink { received.append($0?.point) }
            defer { activation.cancel() }
            XCTAssertTrue(received.isEmpty)
            if helperAvailable {
                helper = CGPoint(x: 30, y: 40)
                harness.lookups.helperProvidedPosition(in: 42)
            } else {
                suppressed = true
            }
            harness.finish(x: 1, after: 0.3)
            XCTAssertEqual(harness.started.count, 1)
            XCTAssertEqual(received, [helper])
        }
    }

    func testLosingTheHelperCannotRestoreAnOlderAXPositionWithoutInput() {
        for hasRunningLookup in [false, true] {
            let harness = LookupHarness()
            var helper: CGPoint?
            var positions: [CGFloat?] = []
            let track = {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { helper },
                    accessibility: { harness.lookups.position(in: 42, purpose: .tracking) { nil } }
                ).sink { positions.append($0?.point.x) }
            }
            var request = track()
            harness.finish(x: 1, after: 0.3)
            if hasRunningLookup {
                harness.now += 6.1
                request = track()
            }

            // The helper observes a programmatic move. The new subscription cancels any pending AX read.
            helper = CGPoint(x: 2, y: 0)
            harness.lookups.helperProvidedPosition(in: 42)
            request = track()
            if hasRunningLookup { harness.finish(x: 1, after: 0.3) }
            helper = nil
            request = track()
            XCTAssertEqual(positions, [1, 2, nil])
            XCTAssertEqual(harness.started.count, hasRunningLookup ? 2 : 1, "Keep the slow app's pause")

            harness.now += 6.1
            request = track()
            harness.finish(x: 3, after: 0.01)
            XCTAssertEqual(positions, [1, 2, nil, 3])
            request.cancel()
        }
    }

    func testPositionIsUnknownWhenAFreezingAppWillNotBeAskedSoon() {
        let harness = LookupHarness()
        var results: [CGFloat?] = []
        var request = harness.request { _ in }
        harness.now += 0.5
        harness.lastInputAt = harness.now
        request = harness.request { results.append($0) }
        harness.finish(x: 1, after: 1.5)
        XCTAssertEqual(results, [nil])
        XCTAssertEqual(harness.started.count, 1)
        XCTAssertTrue(harness.delays.isEmpty)
        // A one-time indicator asks once, as it does in any app.
        request = harness.request(repeated: false) { results.append($0) }
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(results, [nil, 2])
        request.cancel()
    }

    func testTrackingUsesTheQuickActivationAnswerOnlyIfTheFieldHasNotChanged() async {
        for moved in [false, true] {
            let harness = LookupHarness()
            var dot: CGFloat?
            let decided = expectation(description: "Checked visibility after the queued tracker ran")
            let check = PreferencesVM.visibleCaretPublisher(
                harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil },
                isVisible: { dot != nil }
            ).sink {
                XCTAssertEqual($0?.point.x, moved ? nil : 7)
                decided.fulfill()
            }
            if moved { harness.lookups.focusChanged() }
            let tracker = harness.request { dot = $0 }
            harness.finish(x: 7, after: 0.01)
            await fulfillment(of: [decided], timeout: 2)
            XCTAssertEqual(harness.started.count, moved ? 2 : 1)
            XCTAssertEqual(dot, moved ? nil : 7)
            if moved {
                harness.finish(x: 8, after: 0.01)
                XCTAssertEqual(dot, 8)
            }
            tracker.cancel()
            check.cancel()
        }
    }

    func testDefaultLabelAppearsWhenInputDuringASlowLookupLeavesTheDotHidden() async {
        enum InputTiming: CaseIterable {
            case none, duringLookup, beforeNextPoll, beforeNextPollAfterRecovery, typingAfterPause
        }
        for input in InputTiming.allCases {
            let recovered = input == .beforeNextPollAfterRecovery || input == .typingAfterPause
            let betweenPolls = input == .beforeNextPoll || recovered
            let harness = LookupHarness()
            var dots: [CGFloat?] = []
            var labels: [CGPoint?] = []
            var dot = harness.request { dots.append($0) }
            harness.finish(x: 1, after: 0.3)
            harness.type()
            dot = harness.request { dots.append($0) }
            XCTAssertEqual(dots, [1, nil], "The first input hides the dot during the six-second pause")

            if input == .typingAfterPause {
                harness.now = 106.3
                harness.type()
                dot = harness.request { dots.append($0) }
                XCTAssertNil(dots.last ?? nil, "Typing still hides the dot after the app pause ends")
            }
            harness.now += 0.05
            let fallback = CGPoint(x: 200, y: 300)
            let decided = expectation(description: "Decided whether to show the label")
            let show = PreferencesVM.positionUnlessCaretAvailablePublisher(
                caret: PreferencesVM.visibleCaretPublisher(
                    harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil },
                    isVisible: { (dots.last ?? nil) != nil }
                ),
                fallback: { Just((.nearMouse, fallback)).eraseToAnyPublisher() }
            ).sink {
                labels.append($0?.point)
                decided.fulfill()
            }
            if input == .duringLookup { harness.type() }
            if !betweenPolls { dot = harness.request { dots.append($0) } }
            harness.finish(x: 2, after: recovered ? 0.01 : 0.3)
            await fulfillment(of: [decided], timeout: 2)
            XCTAssertEqual(harness.started.count, 2)
            XCTAssertEqual(labels, input == .none ? [nil] : [fallback])
            if betweenPolls {
                harness.type()
                dot = harness.request { dots.append($0) }
            }
            if recovered {
                XCTAssertEqual(dots, input == .typingAfterPause ? [1, nil, nil] : [1, nil],
                               "A quick availability check does not place the dot")
                harness.finish(x: 3, after: 0.01)
                XCTAssertEqual(dots.last, 3)
            } else {
                XCTAssertEqual(harness.started.count, 2)
                XCTAssertEqual(dots, input == .none ? [1, nil, 2] : [1, nil, nil])
            }
            show.cancel()
            dot.cancel()
        }
    }

    func testCancelledSlowAvailabilityCheckCannotShowALateFallback() async {
        let harness = LookupHarness()
        let check = PreferencesVM.visibleCaretPublisher(
            harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil },
            isVisible: { false }
        ).sink { _ in XCTFail("The activation was cancelled before the visibility check") }
        harness.finish(x: 1, after: 0.3)
        check.cancel()
        let drained = expectation(description: "Pending main-queue work finished")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 2)
    }

    func testDefaultLabelNeverGetsPlacedWhenPendingCaretBecomesAvailable() {
        for isContainer in [false, true] {
            let updates = PassthroughSubject<Void, Never>()
            var position: PreferencesVM.CursorPosition?
            var results: [PreferencesVM.IndicatorPositionInfo?] = []
            let caret = PreferencesVM.caretPositionWhenReadyPublisher(
                query: { Just(position).eraseToAnyPublisher() },
                changes: updates.eraseToAnyPublisher(),
                awaitingConfirmation: { position == nil },
                deadline: { Empty(completeImmediately: false).eraseToAnyPublisher() }
            )
            let subscription = PreferencesVM.positionUnlessCaretAvailablePublisher(
                caret: caret,
                fallback: {
                    XCTFail("The default label must never be placed, even before the always-on window updates")
                    return Just((.nearMouse, CGPoint(x: 400, y: 400))).eraseToAnyPublisher()
                }
            ).sink { results.append($0) }

            XCTAssertTrue(results.isEmpty)
            updates.send(())
            XCTAssertTrue(results.isEmpty, "A pending sample must not permit a temporary label")
            position = (CGPoint(x: 100, y: 200), isContainer)
            updates.send(())
            XCTAssertEqual(results.count, 1)
            XCTAssertNil(results[0])
            subscription.cancel()
        }
    }

    func testDefaultLabelWaitsForMissingCaretBeforeUsingFallback() {
        let caret = PassthroughSubject<PreferencesVM.CursorPosition?, Never>()
        var fallbackQueries = 0
        var results: [PreferencesVM.IndicatorPositionInfo?] = []
        let point = CGPoint(x: 400, y: 400)
        let subscription = PreferencesVM.positionUnlessCaretAvailablePublisher(
            caret: caret.eraseToAnyPublisher(),
            fallback: {
                fallbackQueries += 1
                return Just((.nearMouse, point)).eraseToAnyPublisher()
            }
        ).sink { results.append($0) }

        XCTAssertEqual(fallbackQueries, 0)
        XCTAssertTrue(results.isEmpty)
        caret.send(nil)
        XCTAssertEqual(fallbackQueries, 1)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]?.point, point)
        subscription.cancel()
    }

    func testCancelledCaretCheckCannotPlaceDefaultLabel() {
        let caret = PassthroughSubject<PreferencesVM.CursorPosition?, Never>()
        var cancelled = false
        let subscription = PreferencesVM.positionUnlessCaretAvailablePublisher(
            caret: caret.handleEvents(receiveCancel: { cancelled = true }).eraseToAnyPublisher(),
            fallback: {
                XCTFail("A superseded activation must not query a fallback position")
                return Just(nil).eraseToAnyPublisher()
            }
        ).sink { _ in XCTFail("A superseded activation must not place an indicator") }
        subscription.cancel()
        caret.send(nil)
        XCTAssertTrue(cancelled)
    }

    func testDefaultIndicatorWaitsForInitialCaretConfirmation() {
        let updates = PassthroughSubject<Void, Never>()
        let timeout = PassthroughSubject<Void, Never>()
        var point: CGPoint?
        var results: [PreferencesVM.CursorPosition?] = []
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { point },
                    accessibility: { XCTFail("Pending helper must not use AX"); return Just(nil).eraseToAnyPublisher() },
                    awaitingConfirmation: { point == nil }
                )
            },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: { point == nil },
            deadline: { timeout.eraseToAnyPublisher() }
        ).sink { results.append($0) }

        updates.send(())
        XCTAssertTrue(results.isEmpty, "No relative fallback while focus is being confirmed")
        point = CGPoint(x: 585, y: 114)
        updates.send(())
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first??.point, point)
        XCTAssertEqual(results.first??.isContainer, false)
        timeout.send(())
        updates.send(())
        XCTAssertEqual(results.count, 1)
        subscription.cancel()
    }

    func testAppSwitchWaitsForBackgroundFocusQueryBeforeChoosingIndicatorPosition() {
        let updates = PassthroughSubject<Void, Never>()
        let deadline = PassthroughSubject<Void, Never>()
        var focus = CaretPalette.FocusReadiness()
        var now = 10.0
        var point: CGPoint?
        var placements: [PreferencesVM.IndicatorPositionInfo] = []
        focus.begin(pid: 42, at: now)
        let awaiting = { focus.isAwaitingConfirmation(for: 42, now: now, focusedAt: 10) }
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { point },
                    accessibility: {
                        XCTFail("A pending focus query must not start another accessibility query")
                        return Just(nil).eraseToAnyPublisher()
                    },
                    awaitingConfirmation: { !focus.state.permitsCaret || awaiting() }
                )
            },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: awaiting,
            deadline: { deadline.eraseToAnyPublisher() }
        ).sink { position in
            placements.append(position.map { (.inputCursor, $0.point) }
                              ?? (.windowCorner, CGPoint(x: 900, y: 50)))
        }

        XCTAssertTrue(placements.isEmpty, "Still querying focus must not mean no cursor")
        now = 10.016
        focus.resolve(.input, pid: 42, at: now)
        updates.send(())
        XCTAssertTrue(placements.isEmpty, "An input field still needs its first cursor sample")
        now = 10.04
        point = CGPoint(x: 585, y: 114)
        updates.send(())
        XCTAssertEqual(placements.count, 1)
        XCTAssertEqual(placements.first?.kind, .inputCursor)
        XCTAssertEqual(placements.first?.point, point)
        deadline.send(())
        XCTAssertEqual(placements.count, 1)
        subscription.cancel()
    }

    func testPendingFocusWaitEndsWhenQueryFindsNoInputOrFails() {
        for state: CaretPalette.TextFocus in [.nonInput, .unavailable] {
            let updates = PassthroughSubject<Void, Never>()
            var focus = CaretPalette.FocusReadiness()
            var results: [PreferencesVM.CursorPosition?] = []
            focus.begin(pid: 42, at: 10)
            let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
                query: { Just(nil).eraseToAnyPublisher() },
                changes: updates.eraseToAnyPublisher(),
                awaitingConfirmation: { focus.isAwaitingConfirmation(for: 42, now: 10.1, focusedAt: 10) },
                deadline: { Empty(completeImmediately: false).eraseToAnyPublisher() }
            ).sink { results.append($0) }
            XCTAssertTrue(results.isEmpty)
            focus.resolve(state, pid: 42, at: 10.1)
            updates.send(())
            XCTAssertEqual(results.count, 1)
            XCTAssertNil(results.first ?? nil)
            subscription.cancel()
        }
    }

    func testPendingFocusQueryExpiresAndRejectsOtherAppsOrFields() {
        var focus = CaretPalette.FocusReadiness()
        focus.begin(pid: 42, at: 10)
        XCTAssertTrue(focus.isAwaitingConfirmation(for: 42, now: 10.74, focusedAt: 10))
        XCTAssertFalse(focus.isAwaitingConfirmation(for: 42, now: 10.75, focusedAt: 10))
        XCTAssertFalse(focus.isAwaitingConfirmation(for: 43, now: 10.1, focusedAt: 10))
        XCTAssertFalse(focus.isAwaitingConfirmation(for: 42, now: 10.2, focusedAt: 10.1))
    }

    func testCustomEditorWaitsForFirstHelperSampleAfterFocusQuery() {
        var focus = CaretPalette.FocusReadiness()
        focus.begin(pid: 42, at: 10)
        focus.resolve(.unknown, pid: 42, at: 10.02)
        XCTAssertTrue(focus.state.permitsCaret)
        XCTAssertTrue(focus.isAwaitingConfirmation(for: 42, now: 10.03, focusedAt: 10.02))
        focus.confirmation = nil
        XCTAssertFalse(focus.isAwaitingConfirmation(for: 42, now: 10.04, focusedAt: 10.02))
    }

    func testMissingCaretAfterFloatingPanelWaitsForNextHelperSample() {
        // The session is not an input: the report from the helper session the refocused app starts counts.
        for state in [CaretPalette.TextFocus.input, .unknown] {
            var focus = CaretPalette.FocusReadiness()
            focus.begin(pid: 42, at: 10)
            focus.resolve(state, pid: 42, at: 10.02)

            XCTAssertTrue(focus.receiveMissingCaret(
                at: 12, after: 11, focusedAt: 10.02, isTemporaryInputWindowInProgress: false, pid: 42
            ))
            XCTAssertEqual(focus.confirmation?.pid, 42)
            XCTAssertEqual(focus.confirmation?.uptime, 12)
            XCTAssertTrue(focus.isAwaitingConfirmation(for: 42, now: 12.7, focusedAt: 10.02))
            XCTAssertFalse(focus.isAwaitingConfirmation(for: 42, now: 12.75, focusedAt: 10.02))
        }
    }

    func testPausedHelperEndsTheWaitSoAccessibilityIsUsedAtOnce() {
        let updates = PassthroughSubject<Void, Never>()
        var focus = CaretPalette.FocusReadiness()
        var results: [PreferencesVM.CursorPosition?] = []
        focus.begin(pid: 42, at: 10)
        focus.resolve(.input, pid: 42, at: 10.02)
        let awaiting = { focus.isAwaitingConfirmation(for: 42, now: 10.05, focusedAt: 10.02) }
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { nil },
                    accessibility: { Just((CGPoint(x: 20, y: 30), false)).eraseToAnyPublisher() },
                    awaitingConfirmation: awaiting
                )
            },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: awaiting,
            deadline: { Empty(completeImmediately: false).eraseToAnyPublisher() }
        ).sink { results.append($0) }
        updates.send(())
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(focus.receivePause(from: 42, at: 10.04, focusedAt: 10.02, pid: 42))
        updates.send(())
        XCTAssertEqual(results.first??.point, CGPoint(x: 20, y: 30))
        subscription.cancel()
    }

    func testVisibilityCheckPrefersAHelperPointThatArrivesAfterTheAXReply() async {
        let reply = PassthroughSubject<PreferencesVM.CursorPosition?, Never>()
        var helper: CGPoint?
        let decided = expectation(description: "Used the helper point from the next main queue turn")
        let subscription = PreferencesVM.visibleCaretPublisher(
            reply.eraseToAnyPublisher(), palette: { helper }, isVisible: { false }
        ).sink {
            XCTAssertEqual($0?.point.x, 9)
            decided.fulfill()
        }
        defer { subscription.cancel() }
        reply.send((CGPoint(x: 7, y: 0), false))
        helper = CGPoint(x: 9, y: 0)
        await fulfillment(of: [decided], timeout: 2)
    }

    func testHeartbeatBetweenAXCompletionAndVisibilityCheckCannotStartAnotherLookup() async {
        let harness = LookupHarness()
        let updates = PassthroughSubject<Void, Never>()
        var awaiting = true
        let ready = PreferencesVM.caretPositionWhenReadyPublisher(
            query: {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { nil },
                    accessibility: { harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil } },
                    awaitingConfirmation: { awaiting }
                )
            },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: { awaiting },
            deadline: { Empty(completeImmediately: false).eraseToAnyPublisher() }
        )
        let decided = expectation(description: "Delivered the original lookup after the visibility check")
        let subscription = PreferencesVM.visibleCaretPublisher(ready, isVisible: { true }).sink {
            XCTAssertEqual($0?.point.x, 7)
            decided.fulfill()
        }
        defer { subscription.cancel() }
        awaiting = false
        updates.send(())
        harness.finish(x: 7, after: 0.35)
        updates.send(())
        XCTAssertEqual(harness.started.count, 1)
        await fulfillment(of: [decided], timeout: 2)
    }

    func testHelperObserverInvalidatesAPendingLabelWithoutAlwaysOnTracking() async {
        let harness = LookupHarness()
        harness.now = ProcessInfo.processInfo.systemUptime - 0.1
        var results: [CGFloat?] = []
        let lookup = harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
        var activation = lookup.sink { results.append($0?.point.x) }
        let moved = expectation(description: "Selection reached the pending placement")
        let stopped = expectation(description: "Stopped without rereading the focused element")
        var observer: CaretFocusObserver? = CaretFocusObserver(connect: { _, changed in
            var reads = 0
            return CaretFocusObserver.Connection(read: {
                reads += 1
                if reads == 1 { changed(.selectedTextChanged) }
                return CaretFocusObserver.Focus(element: nil, state: .input)
            }, stop: {
                XCTAssertEqual(reads, 1)
                stopped.fulfill()
            })
        }, onSelectionChange: { pid, observedAt in
            harness.lookups.selectionChanged(in: pid, at: observedAt)
            moved.fulfill()
        }, onChange: { _ in })
        observer?.watch(pid: 42, generation: 1)
        await fulfillment(of: [moved], timeout: 3)
        activation.cancel()
        activation = lookup.sink { results.append($0?.point.x) } // Helper heartbeat.
        harness.finish(x: 7, after: 0.35)
        XCTAssertEqual(results, [nil])
        XCTAssertEqual(harness.started.count, 1)
        activation.cancel()
        observer = nil
        await fulfillment(of: [stopped], timeout: 3)
    }

    func testPausedHelperHeartbeatsDoNotRestartTheActivationFallback() {
        checkPausedHelperHeartbeats(moveCaret: { _ in }, expected: 7)
        checkPausedHelperHeartbeats(moveCaret: { $0.lookups.selectionChanged(in: 43) }, expected: 7)
        checkPausedHelperHeartbeats(moveCaret: { $0.lookups.focusChanged(in: 43, confirmedAt: $0.now) }, expected: 7)
        checkPausedHelperHeartbeats(moveCaret: { $0.lookups.selectionChanged(in: 42, at: 99) }, expected: 7)
    }

    func testPausedHelperHeartbeatsCannotReuseGeometryAfterTheCaretMoves() {
        checkPausedHelperHeartbeats(moveCaret: { $0.lookups.selectionChanged(in: 42) }, expected: nil)
        checkPausedHelperHeartbeats(moveCaret: { harness in
            harness.lookups.selectionChanged(in: 42)
            harness.now += 0.01
            harness.lookups.selectionChanged(in: 43)
        }, expected: nil)
        checkPausedHelperHeartbeats(moveCaret: { $0.type() }, expected: nil)
    }

    private func checkPausedHelperHeartbeats(moveCaret: (LookupHarness) -> Void, expected: CGFloat?) {
        let harness = LookupHarness()
        let updates = PassthroughSubject<Void, Never>()
        let deadline = PassthroughSubject<Void, Never>()
        var awaiting = true
        var results: [CGFloat?] = []
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { nil },
                    accessibility: { harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil } },
                    awaitingConfirmation: { awaiting }
                )
            },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: { awaiting },
            deadline: { deadline.eraseToAnyPublisher() }
        ).sink { results.append($0?.point.x) }
        awaiting = false
        updates.send(())
        harness.lookups.trackingStarted() // The AX observer attaches without a focus change.
        for tick in 0..<2 {
            harness.now += 0.25
            if tick == 0 { moveCaret(harness) }
            updates.send(()) // Helper paused.
            updates.send(()) // Main app heartbeat.
        }
        harness.finish(x: 7, after: 0.6)
        XCTAssertEqual(results, [expected])
        XCTAssertEqual(harness.started.count, 1)
        deadline.send(())
        XCTAssertEqual(results, [expected])
        subscription.cancel()
    }

    func testConfirmedFocusChangeDiscardsAnInitialReadBeforeTheHelperPausesAgain() {
        for movedAfterStart in [false, true] {
            let harness = LookupHarness()
            let updates = PassthroughSubject<Void, Never>()
            var awaiting = false
            var results: [CGFloat?] = []
            let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
                query: {
                    PreferencesVM.preferredCaretPositionPublisher(
                        palette: { nil },
                        accessibility: {
                            harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil }
                        },
                        awaitingConfirmation: { awaiting }
                    )
                },
                changes: updates.eraseToAnyPublisher(),
                awaitingConfirmation: { awaiting }
            ).sink { results.append($0?.point.x) }
            defer { subscription.cancel() }
            // A late notification of the same field must not discard a newer lookup.
            harness.lookups.focusChanged(confirmedAt: harness.now + (movedAfterStart ? 0.05 : -0.05))
            awaiting = true
            updates.send(())
            awaiting = false
            updates.send(())
            harness.finish(x: 1, after: 0.35)
            XCTAssertEqual(results, movedAfterStart ? [nil] : [1])
            XCTAssertEqual(harness.started.count, 1)
        }
    }

    func testNewFocusSupersedesThePreviousActivationFallback() {
        let harness = LookupHarness()
        let updates = PassthroughSubject<Void, Never>()
        var awaiting = true
        var results: [CGFloat?] = []
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: {
                PreferencesVM.preferredCaretPositionPublisher(
                    palette: { nil },
                    accessibility: { harness.lookups.position(in: 42, purpose: .placement, activationID: "show") { nil } },
                    awaitingConfirmation: { awaiting }
                )
            },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: { awaiting },
            deadline: { Empty(completeImmediately: false).eraseToAnyPublisher() }
        ).sink { results.append($0?.point.x) }
        awaiting = false
        updates.send(())
        harness.lookups.focusChanged()
        awaiting = true
        updates.send(())
        awaiting = false
        updates.send(())
        harness.finish(x: 1, after: 0.1)
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(harness.started.count, 2)
        harness.finish(x: 2, after: 0.01)
        XCTAssertEqual(results, [2])
        subscription.cancel()
    }

    func testPauseReportForAnotherAppOrEarlierFocusKeepsWaiting() {
        var focus = CaretPalette.FocusReadiness()
        focus.begin(pid: 42, at: 10)
        // The field is not known yet, so Accessibility could not be used either.
        XCTAssertFalse(focus.receivePause(from: 42, at: 10.01, focusedAt: 10, pid: 42))
        focus.resolve(.input, pid: 42, at: 10.02)
        XCTAssertFalse(focus.receivePause(from: 43, at: 10.03, focusedAt: 10.02, pid: 42))
        XCTAssertFalse(focus.receivePause(from: 42, at: 10.01, focusedAt: 10.02, pid: 42))
        XCTAssertTrue(focus.isAwaitingConfirmation(for: 42, now: 10.05, focusedAt: 10.02))
    }

    func testMissingCaretOutsideInputDoesNotWait() {
        var nonInput = CaretPalette.FocusReadiness()
        nonInput.begin(pid: 42, at: 10)
        nonInput.resolve(.nonInput, pid: 42, at: 10.02)
        XCTAssertTrue(nonInput.receiveMissingCaret(
            at: 12, after: 11, focusedAt: 10.02, isTemporaryInputWindowInProgress: false, pid: 42
        ))
        XCTAssertNil(nonInput.confirmation)

        var pending = CaretPalette.FocusReadiness()
        pending.begin(pid: 42, at: 10)
        XCTAssertTrue(pending.receiveMissingCaret(
            at: 10.1, after: 10, focusedAt: 10, isTemporaryInputWindowInProgress: false, pid: 42
        ))
        // The focus query's own wait is left as it was.
        XCTAssertEqual(pending.confirmation?.uptime, 10)
    }

    func testStaleOrTemporaryWindowMissingCaretIsIgnored() {
        for (uptime, inProgress) in [(10.9, false), (12, true)] {
            var focus = CaretPalette.FocusReadiness()
            focus.begin(pid: 42, at: 10)
            focus.resolve(.input, pid: 42, at: 10.02)

            XCTAssertFalse(focus.receiveMissingCaret(
                at: uptime, after: 11, focusedAt: 10.02, isTemporaryInputWindowInProgress: inProgress, pid: 42
            ))
            XCTAssertEqual(focus.confirmation?.uptime, 10.02)
        }
    }

    func testMissingCaretFromBeforeCurrentFocusKeepsTheWait() {
        // A report the app being left sent before this focus, delivered after it resolved.
        var focus = CaretPalette.FocusReadiness()
        focus.begin(pid: 42, at: 10)
        focus.resolve(.unknown, pid: 42, at: 10.02)

        XCTAssertFalse(focus.receiveMissingCaret(
            at: 10.01, after: 0, focusedAt: 10.02, isTemporaryInputWindowInProgress: false, pid: 42
        ))
        XCTAssertEqual(focus.confirmation?.uptime, 10.02)
        XCTAssertTrue(focus.isAwaitingConfirmation(for: 42, now: 10.1, focusedAt: 10.02))
    }

    func testDefaultIndicatorFallsBackOnceIfHelperNeverConfirms() {
        let updates = PassthroughSubject<Void, Never>()
        let timeout = PassthroughSubject<Void, Never>()
        var point: PreferencesVM.CursorPosition?
        var results: [PreferencesVM.CursorPosition?] = []
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: { Just(point).eraseToAnyPublisher() },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: { true },
            deadline: { timeout.eraseToAnyPublisher() }
        ).sink { results.append($0) }

        XCTAssertTrue(results.isEmpty)
        timeout.send(())
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results[0])
        point = (CGPoint(x: 100, y: 200), false)
        updates.send(())
        XCTAssertEqual(results.count, 1, "Do not jump to a late caret after choosing the fallback")
        subscription.cancel()
    }

    func testReadyCaretAndKnownMissingCaretDoNotWait() {
        for position: PreferencesVM.CursorPosition? in [nil, (CGPoint(x: 20, y: 30), false)] {
            var results: [PreferencesVM.CursorPosition?] = []
            let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
                query: { Just(position).eraseToAnyPublisher() },
                changes: Empty().eraseToAnyPublisher(),
                awaitingConfirmation: { false },
                deadline: { XCTFail("No confirmation delay needed"); return Empty().eraseToAnyPublisher() }
            ).sink { results.append($0) }
            XCTAssertEqual(results.count, 1)
            XCTAssertEqual(results[0]?.point, position?.point)
            subscription.cancel()
        }
    }

    func testLeavingInputFieldEndsPendingCaretWait() {
        let updates = PassthroughSubject<Void, Never>()
        var pending = true
        var results: [PreferencesVM.CursorPosition?] = []
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: { Just(nil).eraseToAnyPublisher() },
            changes: updates.eraseToAnyPublisher(),
            awaitingConfirmation: { pending },
            deadline: { Empty(completeImmediately: false).eraseToAnyPublisher() }
        ).sink { results.append($0) }
        XCTAssertTrue(results.isEmpty)
        pending = false
        updates.send(())
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results[0])
        subscription.cancel()
    }

    func testCancelledActivationCannotDisplayLateCaretOrFallback() {
        let updates = PassthroughSubject<Void, Never>()
        let timeout = PassthroughSubject<Void, Never>()
        var position: PreferencesVM.CursorPosition?
        var results: [PreferencesVM.CursorPosition?] = []
        var stoppedUpdates = false
        var stoppedTimeout = false
        let subscription = PreferencesVM.caretPositionWhenReadyPublisher(
            query: { Just(position).eraseToAnyPublisher() },
            changes: updates.handleEvents(receiveCancel: { stoppedUpdates = true }).eraseToAnyPublisher(),
            awaitingConfirmation: { true },
            deadline: { timeout.handleEvents(receiveCancel: { stoppedTimeout = true }).eraseToAnyPublisher() }
        ).sink { results.append($0) }
        subscription.cancel()
        position = (CGPoint(x: 50, y: 60), false)
        updates.send(())
        timeout.send(())
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(stoppedUpdates)
        XCTAssertTrue(stoppedTimeout)
    }

    func testHelperPositionWinsWithoutReadingAccessibility() {
        var queriedAccessibility = false
        var result: PreferencesVM.CursorPosition?
        let subscription = PreferencesVM.preferredCaretPositionPublisher(
            palette: { CGPoint(x: 30, y: 40) },
            accessibility: {
                queriedAccessibility = true
                return Just(nil).eraseToAnyPublisher()
            }
        ).sink { result = $0 }
        XCTAssertEqual(result?.point, CGPoint(x: 30, y: 40))
        XCTAssertEqual(result?.isContainer, false)
        XCTAssertFalse(queriedAccessibility)
        subscription.cancel()
    }

    func testAccessibilityRemainsAvailableWhenHelperHasNoPosition() {
        var result: PreferencesVM.CursorPosition?
        let subscription = PreferencesVM.preferredCaretPositionPublisher(
            palette: { nil },
            accessibility: { Just((CGPoint(x: 10, y: 20), true)).eraseToAnyPublisher() }
        ).sink { result = $0 }
        XCTAssertEqual(result?.point, CGPoint(x: 10, y: 20))
        XCTAssertEqual(result?.isContainer, true)
        subscription.cancel()
    }

    func testHelperConnectingDuringAccessibilityQueryTakesPriority() {
        let accessibility = PassthroughSubject<PreferencesVM.CursorPosition?, Never>()
        var palettePoint: CGPoint?
        var result: PreferencesVM.CursorPosition?
        let subscription = PreferencesVM.preferredCaretPositionPublisher(
            palette: { palettePoint },
            accessibility: { accessibility.eraseToAnyPublisher() }
        ).sink { result = $0 }
        palettePoint = CGPoint(x: 30, y: 40)
        accessibility.send((CGPoint(x: 10, y: 20), true))
        XCTAssertEqual(result?.point, palettePoint)
        XCTAssertEqual(result?.isContainer, false)
        subscription.cancel()
    }

    func testWakeWaitsForDisplayAndSessionToResume() {
        var suspension = CaretPalette.Suspension()
        suspension.set(.systemSleep, suspended: true)
        suspension.set(.displaySleep, suspended: true)
        suspension.set(.inactiveSession, suspended: true)
        suspension.set(.systemSleep, suspended: false)
        XCTAssertTrue(suspension.isSuspended)
        suspension.set(.displaySleep, suspended: false)
        XCTAssertTrue(suspension.isSuspended)
        suspension.set(.inactiveSession, suspended: false)
        XCTAssertFalse(suspension.isSuspended)
    }

    func testRepeatedLifecycleNotificationsDoNotLeaveTrackerSuspended() {
        var suspension = CaretPalette.Suspension()
        suspension.set(.displaySleep, suspended: true)
        suspension.set(.displaySleep, suspended: true)
        suspension.set(.displaySleep, suspended: false)
        XCTAssertFalse(suspension.isSuspended)
    }

    func testAppKitCoordinatesOnDisplayLeftOfMainScreen() {
        let sample = CaretPalette.Sample(rect: CGRect(x: -500, y: -100, width: 1, height: 24), pid: 42, uptime: 10)
        XCTAssertEqual(sample.point(for: 42, now: 10.1, focusedAt: 9, screens: [screen]), CGPoint(x: -499.5, y: -70))
    }

    func testHelperCentersOnReportedCaretWidthsIncludingZeroWidthInsertionPoints() {
        for width: CGFloat in [0, 1, 2, 4, 10] {
            let rect = CGRect(x: -500, y: 100, width: width, height: 24)
            let sample = CaretPalette.Sample(rect: rect, pid: 42, uptime: 10)
            let point = sample.point(for: 42, now: 10.1, focusedAt: 9, screens: [screen])
            XCTAssertEqual(point?.x, -500 + width / 2)
            XCTAssertEqual(point?.y, 130, "Caret width must not change the vertical gap")
        }
    }

    func testSafariInsertionPointCentersItsTwoPointTextMarkerRectangle() {
        let caret = CursorRectInfo.textMarker(
            rect: CGRect(x: 522, y: 642, width: 2, height: 26), length: 0
        )
        XCTAssertEqual(caret.indicatorPoint, CGPoint(x: 523, y: 674))
        XCTAssertFalse(caret.isContainer)
    }

    func testIndicatorPointOfARectWhoseTopIsOffEveryScreenIsDropped() {
        let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 1920, height: 1080)]
        // Ghostty's quick terminal read 35ms into its slide-in: only its bottom 77pt are on screen.
        let sliding = CursorRectInfo(rect: CGRect(x: 0, y: 905, width: 1512, height: 400), kind: .container)
        XCTAssertNil(sliding.indicatorPoint(on: screens))
        let settled = CursorRectInfo(rect: CGRect(x: 0, y: 545, width: 1512, height: 400), kind: .container)
        XCTAssertEqual(settled.indicatorPoint(on: screens), CGPoint(x: 0, y: 951))
        let secondScreen = CursorRectInfo(rect: CGRect(x: 2000, y: 1000, width: 2, height: 20), kind: .caret)
        XCTAssertEqual(secondScreen.indicatorPoint(on: screens), CGPoint(x: 2001, y: 1026))
        XCTAssertNil(secondScreen.indicatorPoint(on: []))
        // The first row of a full-screen window: the caret is on screen, the point 6pt above it is not.
        let firstRow = CursorRectInfo(rect: CGRect(x: 30, y: 960, width: 2, height: 20), kind: .caret)
        XCTAssertEqual(firstRow.indicatorPoint(on: screens), CGPoint(x: 31, y: 986))
        let flush = CursorRectInfo(rect: CGRect(x: 30, y: 962, width: 2, height: 20), kind: .caret)
        XCTAssertEqual(flush.indicatorPoint(on: screens), CGPoint(x: 31, y: 988))
    }

    func testTextMarkerSelectionsAreNotMistakenForNarrowCarets() {
        for length: Int? in [nil, -1, 1, 12] {
            let selection = CursorRectInfo.textMarker(
                rect: CGRect(x: 522, y: 642, width: 2, height: 26), length: length
            )
            XCTAssertEqual(selection.indicatorPoint, CGPoint(x: 522, y: 674))
            XCTAssertFalse(selection.isContainer)
        }
    }

    func testEmptyEditorLineBoundsDoNotBecomeACaretAtTheMiddleOfTheField() {
        let emptyLine = CGRect(x: 585, y: 66, width: 712, height: 44)
        let typedCaret = CGRect(x: 596, y: 66, width: 2, height: 44)
        for (rect, expectedX) in [(emptyLine, CGFloat(585)), (typedCaret, 597), (emptyLine, 585)] {
            let info = CursorRectInfo.textMarker(rect: rect, length: 0)
            XCTAssertEqual(info.indicatorPoint, CGPoint(x: expectedX, y: 116))
            XCTAssertEqual(info.kind, rect == emptyLine ? .text : .caret)
        }
    }

    func testEmptySelectionRequiresPlausibleCaretDimensionsBeforeCentering() {
        for rect in [CGRect.zero,
                     CGRect(x: 50, y: 100, width: 11, height: 24),
                     CGRect(x: 50, y: 100, width: 2, height: 500)] {
            XCTAssertEqual(CursorRectInfo.textMarker(rect: rect, length: 0).kind, .text)
        }
        for width: CGFloat in [0, 1, 2, 4, 10] {
            let rect = CGRect(x: 50, y: 100, width: width, height: 24)
            XCTAssertEqual(CursorRectInfo.textMarker(rect: rect, length: 0).indicatorPoint.x, 50 + width / 2)
        }
    }

    func testEmptyInputFallbackCentersOnTwoPhysicalPixels() {
        let emptyLine = CGRect(x: 585, y: 66, width: 712, height: 44)
        let typedCaret = CGRect(x: 596, y: 66, width: 2, height: 44)
        for scale: CGFloat in [1, 2] {
            for rect in [emptyLine, typedCaret, emptyLine] {
                let info = CursorRectInfo.textMarker(rect: rect, length: 0, emptyInputCaretWidth: 2 / scale)
                XCTAssertEqual(info.rect.width, rect == emptyLine ? 2 / scale : typedCaret.width)
                XCTAssertEqual(info.indicatorPoint, CGPoint(x: rect == emptyLine ? 585 + 1 / scale : 597, y: 116))
                XCTAssertEqual(info.kind, .caret)
            }
        }
    }

    func testEmptyInputFallbackDoesNotChangeSelectionsOrInvalidBounds() {
        let line = CGRect(x: 585, y: 66, width: 712, height: 44)
        for length: Int? in [nil, -1, 1, 12] {
            let info = CursorRectInfo.textMarker(rect: line, length: length, emptyInputCaretWidth: 1)
            XCTAssertEqual(info.rect, line)
            XCTAssertEqual(info.indicatorPoint, CGPoint(x: 585, y: 116))
            XCTAssertEqual(info.kind, .text)
        }
        let tallBounds = CGRect(x: 585, y: 66, width: 712, height: 500)
        let info = CursorRectInfo.textMarker(rect: tallBounds, length: 0, emptyInputCaretWidth: 1)
        XCTAssertEqual(info.rect, tallBounds)
        XCTAssertEqual(info.kind, .text)
    }

    func testMessagesInsertionPointsUseCaretPositionForTypedAndEmptyInputs() throws {
        // Messages reports a zero-width insertion point in both cases. The typed
        // input's last character begins at x=423, and the empty field begins at x=396.
        for x: CGFloat in [431, 401] {
            let bounds = CGRect(x: x, y: 310.5, width: 0, height: 16)
            for scale: CGFloat in [1, 2] {
                let info = try XCTUnwrap(CursorRectInfo.insertionPoint(rect: bounds, zeroWidthCaretWidth: 2 / scale))
                XCTAssertEqual(info.indicatorPoint, CGPoint(x: x + 1 / scale, y: 332.5))
                XCTAssertEqual(info.kind, .caret)
                XCTAssertFalse(info.isContainer)
            }
        }
    }

    func testNativeInsertionPointsPreserveReportedWidthsAndLegacyZeroWidth() throws {
        for width: CGFloat in [0, 1, 2, 4, 10] {
            let bounds = CGRect(x: -500, y: 100, width: width, height: 24)
            let legacy = try XCTUnwrap(CursorRectInfo.insertionPoint(rect: bounds))
            XCTAssertEqual(legacy.indicatorPoint, CGPoint(x: -500 + width / 2, y: 130))

            let modern = try XCTUnwrap(CursorRectInfo.insertionPoint(rect: bounds, zeroWidthCaretWidth: 1))
            XCTAssertEqual(modern.rect.width, width == 0 ? 1 : width)
        }
    }

    func testNativeInsertionPointRejectsWholeFieldAndInvalidBounds() {
        for bounds in [CGRect.zero,
                       CGRect(x: 396, y: 303, width: 424.5, height: 31),
                       CGRect(x: 401, y: 310.5, width: 0, height: 500),
                       CGRect(x: CGFloat.nan, y: 310.5, width: 0, height: 16)] {
            XCTAssertNil(CursorRectInfo.insertionPoint(rect: bounds, zeroWidthCaretWidth: 1))
        }
    }

    func testActivityMonitorSearchCaretUsesCharacterBaselineAndKeepsInsertionX() {
        let field = CGRect(x: 985, y: 859, width: 242, height: 38)
        let lastCharacter = CGRect(x: 1044.0126953125, y: 870, width: 4.646484375, height: 16)
        for x: CGFloat in [1018, 1021.1357421875, 1048.6591796875] {
            let caret = CursorRectInfo(rect: CGRect(x: x, y: 886, width: 1, height: 16), kind: .caret)
            XCTAssertFalse(field.contains(caret.rect))
            let aligned = caret.alignedToSearchField(field, characterBounds: lastCharacter, isEmpty: false)
            XCTAssertTrue(field.contains(aligned.rect))
            XCTAssertEqual(aligned.indicatorPoint, CGPoint(x: x + 0.5, y: 892))
        }
    }

    func testEmptySearchCaretUsesFieldVerticalCenterWithoutChangingTextInset() {
        let field = CGRect(x: 985, y: 859, width: 242, height: 38)
        let caret = CursorRectInfo(rect: CGRect(x: 1018, y: 886, width: 1, height: 16), kind: .caret)
        let aligned = caret.alignedToSearchField(field, characterBounds: nil, isEmpty: true)
        XCTAssertEqual(aligned.rect, CGRect(x: 1018, y: 870, width: 1, height: 16))
        XCTAssertTrue(field.contains(aligned.rect))
        XCTAssertEqual(aligned.alignedToSearchField(field, characterBounds: nil, isEmpty: true).rect, aligned.rect)
    }

    func testSearchCaretDoesNotTrustMissingOrOutsideCharacterGeometry() {
        let field = CGRect(x: 985, y: 859, width: 242, height: 38)
        let caret = CursorRectInfo(rect: CGRect(x: 1018, y: 886, width: 1, height: 16), kind: .caret)
        for character: CGRect? in [nil, .zero, CGRect(x: 1000, y: 950, width: 8, height: 16)] {
            XCTAssertEqual(caret.alignedToSearchField(field, characterBounds: character, isEmpty: false).rect, caret.rect)
        }
        let outside = CursorRectInfo(rect: CGRect(x: 900, y: 886, width: 1, height: 16), kind: .caret)
        XCTAssertFalse(field.contains(outside.alignedToSearchField(field, characterBounds: nil, isEmpty: true).rect))
    }

    func testJavaCursorUsesCurrentCharacterInsteadOfZeroLengthUnion() {
        let point = JavaCursorGeometry.insertionPoint(at: 2735, characterCount: 2753) { range in
            XCTAssertEqual(range.location, 2735)
            XCTAssertEqual(range.length, 1)
            return CGRect(x: 651, y: 461, width: 8, height: 18)
        }
        XCTAssertEqual(point, CGRect(x: 651, y: 461, width: 0, height: 18))
    }

    func testJavaCursorAtLineStartDoesNotIncludePreviousLine() {
        let point = JavaCursorGeometry.insertionPoint(at: 2706, characterCount: 2753) { range in
            XCTAssertEqual(range.location, 2706)
            XCTAssertEqual(range.length, 1)
            return CGRect(x: 605, y: 483, width: 8, height: 18)
        }
        XCTAssertEqual(point, CGRect(x: 605, y: 483, width: 0, height: 18))
    }

    func testJavaCursorRecoversNewlineAndBlankLineFromEndpointUnions() {
        // Captured PyCharm geometry: text, newline, blank line, then another line.
        let characters = [
            CGRect(x: 1221, y: 527, width: 8, height: 18),
            CGRect(x: 1229, y: 527, width: 0, height: 18),
            CGRect(x: 605, y: 505, width: 0, height: 18),
            CGRect(x: 605, y: 483, width: 8, height: 18),
            CGRect(x: 613, y: 483, width: 8, height: 18),
        ]
        for location in [1, 2] {
            let point = JavaCursorGeometry.insertionPoint(at: location, characterCount: characters.count) { range in
                XCTAssertGreaterThan(range.length, 0)
                let first = characters[range.location]
                let last = characters[range.location + range.length - 1]
                let union = CGRect(x: min(first.minX, last.minX), y: min(first.minY, last.minY),
                                   width: max(first.maxX, last.maxX) - min(first.minX, last.minX),
                                   height: max(first.maxY, last.maxY) - min(first.minY, last.minY))
                // Java discards empty rectangles, even though a newline has a position.
                return union.isEmpty ? .zero : union
            }
            XCTAssertEqual(point, characters[location])
        }
    }

    func testJavaCursorAtDocumentEndUsesLastCharacterTrailingEdge() {
        let point = JavaCursorGeometry.insertionPoint(at: 2753, characterCount: 2753) { range in
            XCTAssertEqual(range.location, 2752)
            XCTAssertEqual(range.length, 1)
            return CGRect(x: 784, y: 461, width: 8, height: 18)
        }
        XCTAssertEqual(point, CGRect(x: 792, y: 461, width: 0, height: 18))
    }

    func testJavaCursorDoesNotCenterOnWideCharacterOrTab() {
        let point = JavaCursorGeometry.insertionPoint(at: 1, characterCount: 4) { _ in
            CGRect(x: -500, y: 100, width: 48, height: 18)
        }
        XCTAssertEqual(point, CGRect(x: -500, y: 100, width: 0, height: 18))
    }

    func testJavaCursorRejectsMissingGeometryAndInvalidOffsets() {
        for (location, count) in [(-1, 5), (6, 5), (0, 0)] {
            XCTAssertNil(JavaCursorGeometry.insertionPoint(at: location, characterCount: count) { _ in
                XCTFail("Invalid offsets must not query accessibility")
                return nil
            })
        }
        var queries = 0
        XCTAssertNil(JavaCursorGeometry.insertionPoint(at: 50, characterCount: 100) { range in
            queries += 1
            XCTAssertGreaterThan(range.length, 0)
            return .zero
        })
        XCTAssertLessThanOrEqual(queries, 13)
        XCTAssertNil(JavaCursorGeometry.insertionPoint(at: 100, characterCount: 100) { _ in nil })
    }

    func testCharacterLineAndContainerWidthsKeepTheirLeadingEdge() {
        for width: CGFloat in [2, 12, 500] {
            let bounds = CGRect(x: -500, y: 100, width: width, height: 24)
            for kind: CursorRectInfo.Kind in [.text, .container] {
                let info = CursorRectInfo(rect: bounds, kind: kind)
                XCTAssertEqual(info.indicatorPoint, CGPoint(x: -500, y: 130))
                XCTAssertEqual(info.isContainer, kind == .container)
            }
        }
    }

    func testPaneChangeAllowsFallbackAfterGraceWithoutRestoringThePreviousPane() {
        let change = CaretPalette.PaneChange(pid: 42, uptime: 10)
        func point(_ sampled: TimeInterval, at now: TimeInterval, pid: pid_t = 42) -> CGPoint? {
            let rect = CGRect(x: -500, y: 100, width: 1, height: 24)
            let sample = CaretPalette.Sample(rect: rect, pid: pid, uptime: sampled)
            return sample.point(for: pid, now: now, focusedAt: 9, screens: [screen], paneChange: change)
        }
        XCTAssertTrue(change.isWaiting(for: 42, now: 10.05))
        XCTAssertNil(point(9.98, at: 10.05))
        // The idle helper can take 250 ms to get the new pane. AX may try first.
        XCTAssertFalse(change.isWaiting(for: 42, now: 10.15))
        XCTAssertNil(point(9.98, at: 10.15))
        XCTAssertTrue(change.rejects(42, at: 9.99), "A late reply must not clear the pane change")
        XCTAssertNotNil(point(10.25, at: 10.26))
        XCTAssertFalse(change.isWaiting(for: 43, now: 10.05))
        XCTAssertNotNil(point(9.98, at: 10.05, pid: 43))
    }

    func testRejectsStaleFutureAndPreviousFocusSamples() {
        let sample = CaretPalette.Sample(rect: CGRect(x: -500, y: 100, width: 1, height: 24), pid: 42, uptime: 10)
        XCTAssertNil(sample.point(for: 42, now: 11, focusedAt: 9, screens: [screen]))
        XCTAssertNil(sample.point(for: 42, now: 9, focusedAt: 9, screens: [screen]))
        XCTAssertNil(sample.point(for: 42, now: 10.1, focusedAt: 10.05, screens: [screen]))
        XCTAssertNil(sample.point(for: 99, now: 10.1, focusedAt: 9, screens: [screen]))
    }

    func testHelperAndAccessibilityUseTheSameVisibleHeightAtBothScreenEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        func check(
            y: CGFloat, side: IndicatorPosition.CaretPosition, height: CGFloat, expectedY: CGFloat,
            line: UInt = #line
        ) {
            let rect = CGRect(x: 300, y: y, width: 2, height: 20)
            let sample = CaretPalette.Sample(rect: rect, pid: 42, uptime: 10)
            let expected = CGPoint(x: 301, y: expectedY)
            XCTAssertEqual(sample.point(
                for: 42, now: 10.1, focusedAt: 9, screens: [screen], caretPosition: side, indicatorHeight: height
            ), expected, line: line)
            XCTAssertEqual(CursorRectInfo(rect: rect, kind: .caret).indicatorPoint(
                on: [screen], caretPosition: side, indicatorHeight: height
            ), expected, line: line)
        }

        check(y: 866, side: .above, height: 8, expectedY: 892)
        check(y: 866, side: .above, height: 24, expectedY: 836)
        check(y: 14, side: .below, height: 8, expectedY: 0)
        check(y: 14, side: .below, height: 24, expectedY: 40)
        check(y: 300, side: .below, height: 24, expectedY: 270)
    }

    func testTallEditorRejectsLabelWhenOnlyTheDotFits() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let left = main.offsetBy(dx: -1440, dy: -300)
        let editor = CursorRectInfo(
            rect: CGRect(x: left.minX + 300, y: left.minY, width: 600, height: 870), kind: .container
        )
        for side in IndicatorPosition.CaretPosition.allCases {
            XCTAssertNil(editor.indicatorPoint(on: [main, left], caretPosition: side, indicatorHeight: 36))
            XCTAssertEqual(
                editor.indicatorPoint(on: [main, left], caretPosition: side, indicatorHeight: 8),
                CGPoint(x: editor.rect.minX, y: editor.rect.maxY + 6)
            )
        }
    }

    func testFieldSpanningStackedDisplaysFitsEachSideOnItsOwnScreen() {
        let lower = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let upper = lower.offsetBy(dx: 0, dy: 900)
        func check(bottom: CGFloat, top: CGFloat, above: CGFloat, below: CGFloat, line: UInt = #line) {
            let field = CursorRectInfo(
                rect: CGRect(x: 200, y: bottom, width: 500, height: top - bottom), kind: .container
            )
            for screens in [[lower, upper], [upper, lower]] {
                XCTAssertEqual(field.indicatorPoint(
                    on: screens, caretPosition: .above, indicatorHeight: 24
                ), CGPoint(x: 200, y: above), line: line)
                XCTAssertEqual(field.indicatorPoint(
                    on: screens, caretPosition: .below, indicatorHeight: 24
                ), CGPoint(x: 200, y: below), line: line)
            }
        }

        check(bottom: 10, top: 1010, above: 1016, below: 1016)
        check(bottom: 790, top: 1790, above: 760, below: 760)
        check(bottom: 300, top: 900.25, above: 906.25, below: 270)
        check(bottom: 899.75, top: 1500, above: 1506, below: 869.75)
        check(bottom: 900, top: 1500, above: 1506, below: 1506)
        check(bottom: -10, top: 1010, above: 1016, below: 1016)
    }

    func testPlacementAtSharedDisplayEdgesIsIndependentOfScreenOrder() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = main.offsetBy(dx: 1440, dy: 300)
        let upper = main.offsetBy(dx: 0, dy: 900)
        let firstColumn = CursorRectInfo(rect: CGRect(x: 1440, y: 305, width: 1, height: 20), kind: .caret)
        let firstRow = CursorRectInfo(rect: CGRect(x: 300, y: 880, width: 1, height: 20), kind: .caret)

        for screens in [[main, right, upper], [upper, right, main]] {
            XCTAssertEqual(firstColumn.indicatorPoint(
                on: screens, caretPosition: .below, indicatorHeight: 24
            ), CGPoint(x: 1440.5, y: 331))
            XCTAssertEqual(firstRow.indicatorPoint(
                on: screens, caretPosition: .above, indicatorHeight: 24
            ), CGPoint(x: 300.5, y: 850))
        }
    }

    func testCaretNearAnOffsetDisplayKeepsTheIndicatorOnTheScreenUsedForFit() throws {
        let tall = CGRect(x: 0, y: 0, width: 1440, height: 1024)
        func check(x: CGFloat, neighborX: CGFloat, line: UInt = #line) throws {
            let neighbor = CGRect(x: neighborX, y: 0, width: 1440, height: 900)
            let upperNeighbor = neighbor.offsetBy(dx: 0, dy: 124)
            let high = CursorRectInfo(rect: CGRect(x: x, y: 916, width: 2, height: 20), kind: .caret)
            let low = CursorRectInfo(rect: CGRect(x: x, y: 99, width: 2, height: 20), kind: .caret)
            for screens in [[tall, neighbor], [neighbor, tall]] {
                let below = try XCTUnwrap(high.indicatorPoint(on: screens, caretPosition: .below, indicatorHeight: 24))
                XCTAssertEqual(below.y, 886, line: line)
                XCTAssertTrue(tall.contains(below), line: line)
            }
            for screens in [[tall, upperNeighbor], [upperNeighbor, tall]] {
                let above = try XCTUnwrap(low.indicatorPoint(on: screens, caretPosition: .above, indicatorHeight: 24))
                XCTAssertEqual(above.y, 125, line: line)
                XCTAssertTrue(tall.contains(above), line: line)
            }
        }

        try check(x: 1439, neighborX: 1440)
        try check(x: 1439.5, neighborX: 1440)
        try check(x: -1.5, neighborX: -1440)
    }

    func testRejectsASampleWhoseTopIsAboveTheScreen() {
        // Ghostty's quick terminal sliding in from above: the caret's foot is on screen, its top is not yet.
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let sliding = CaretPalette.Sample(rect: CGRect(x: 30, y: 970, width: 1, height: 20), pid: 42, uptime: 10)
        XCTAssertNil(sliding.point(for: 42, now: 10.1, focusedAt: 9, screens: [screen]))
        // The first row of a full-screen window: the point 6pt above the caret is off screen, the caret is not.
        let firstRow = CaretPalette.Sample(rect: CGRect(x: 30, y: 960, width: 1, height: 20), pid: 42, uptime: 10)
        XCTAssertEqual(firstRow.point(for: 42, now: 10.1, focusedAt: 9, screens: [screen]), CGPoint(x: 30.5, y: 954))
        XCTAssertEqual(firstRow.point(
            for: 42, now: 10.1, focusedAt: 9, screens: [screen], caretPosition: .above, indicatorHeight: 8
        ), CGPoint(x: 30.5, y: 946))
        let settled = CaretPalette.Sample(rect: CGRect(x: 30, y: 843, width: 1, height: 20), pid: 42, uptime: 10)
        XCTAssertEqual(settled.point(for: 42, now: 10.1, focusedAt: 9, screens: [screen]), CGPoint(x: 30.5, y: 869))
    }

    func testRejectsInvalidAndOffscreenGeometry() {
        let rects = [
            CGRect.zero,
            CGRect(x: -500, y: 100, width: 1000, height: 24),
            CGRect(x: -500, y: 100, width: 1, height: 500),
            CGRect(x: 500, y: 100, width: 1, height: 24),
            CGRect(x: CGFloat.nan, y: 100, width: 1, height: 24),
        ]
        for rect in rects {
            let sample = CaretPalette.Sample(rect: rect, pid: 42, uptime: 10)
            XCTAssertNil(sample.point(for: 42, now: 10.1, focusedAt: 9, screens: [screen]))
        }
    }
}
#endif
