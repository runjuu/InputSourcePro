import AppKit
import AXSwift
import Combine
import CombineExt
import XCTest
@testable import Input_Source_Pro

extension IndicatorWindowController {
    /// Drive the real pinned content renderer with controllable per-layout replies.
    func pinnedCaretPlacementPublisher(
        refresh: AnyPublisher<Void, Never>, isScrolling: AnyPublisher<Bool, Never>,
        getPosition: @escaping AlwaysNearMouse.Position
    ) -> AnyPublisher<AlwaysNearMouse.Placement, Never> {
        pinnedCaretPlacementPublisher(
            refresh: refresh, states: isScrolling.map { $0 ? .scrolling : .ready(getPosition) }.eraseToAnyPublisher()
        )
    }
}

/// Verifies how the always-near-mouse mode decides where the indicator goes:
/// hidden while a caret scrolls, pinned to the text caret when one is found, and
/// following the mouse otherwise.
@MainActor
final class AlwaysNearMousePlacementTests: XCTestCase {
    private typealias Tracker = IndicatorWindowController.AlwaysNearMouse
    private typealias Placement = Tracker.Placement

    private let point = CGPoint(x: 10, y: 20)
    private let dotLayout = IndicatorPosition.CaretLayout(position: .below, height: 8)
    private let labelLayout = IndicatorPosition.CaretLayout(position: .below, height: 36)

    private func trackedPlacement(
        isScrolling: AnyPublisher<Bool, Never>,
        changes: AnyPublisher<Tracker.Trigger, Never> = Empty().eraseToAnyPublisher(),
        badgeVisible: AnyPublisher<Bool, Never> = Just(false).eraseToAnyPublisher(),
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        helper: @escaping () -> Placement? = { nil },
        getPosition: @escaping () -> AnyPublisher<PreferencesVM.IndicatorPositionInfo?, Never>
    ) -> AnyPublisher<Placement, Never> {
        let states = Tracker.trackingPublisher(
            isScrolling: isScrolling, changes: changes, now: now,
            helper: {
                helper().map { placement in
                    .resolved { _ in
                        guard case let .caret(point) = placement else { return nil }
                        return (.inputCursor, point)
                    }
                }
            },
            query: { _ in
                getPosition()
                    .map { position in .resolved { _ in position } }
                    .eraseToAnyPublisher()
            }
        )
        var badge = false
        let layouts = badgeVisible.map { [dotLayout, labelLayout] visible in
            badge = visible
            return visible ? labelLayout : dotLayout
        }
        return IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher(), badgeVisible: { badge }
        )
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    func testManualShortcutUsesScreenAlignmentWithoutAWindow() throws {
        let frame = try XCTUnwrap((NSScreen.getScreenWithMouse() ?? NSScreen.main)?.visibleFrame)
        let size = CGSize(width: 80, height: 30)
        let center = CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
        for mode in [IndicatorPosition.screenCorner, .windowCorner] {
            let result = try windowlessPosition(for: .showCurrentInputSource, mode: mode, size: size)
            XCTAssertEqual(result?.kind, .screenCorner, "\(mode)")
            XCTAssertEqual(result?.point, center, "\(mode)")
        }
    }

    func testWindowLabelStaysOnScreenWhenWindowCenterMovesOffscreen() throws {
        let display = try XCTUnwrap(NSScreen.screens.max { $0.frame.maxX < $1.frame.maxX })
        let size = CGSize(width: 80, height: 30)
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let key = "indicatorPositionAlignment"
        let defaults = UserDefaults.standard
        let saved = defaults.persistentDomain(forName: try XCTUnwrap(Bundle.main.bundleIdentifier))?[key]
        defer { defaults.set(saved, forKey: key) }
        vm.preferences.indicatorPositionAlignment = .center

        let frame = CGRect(x: display.frame.maxX - 300, y: display.frame.midY - 100, width: 400, height: 200)
        let initial = try XCTUnwrap(vm.windowCornerPosition(size: size, windowBounds: frame))
        XCTAssertEqual(initial.kind, .windowCorner)
        XCTAssertEqual(initial.point, CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))

        for dx: CGFloat in [80, 200] {
            let moved = try XCTUnwrap(vm.windowCornerPosition(size: size, windowBounds: frame.offsetBy(dx: dx, dy: 0)))
            XCTAssertTrue(display.visibleFrame.contains(CGRect(origin: moved.point, size: size)))
            XCTAssertEqual(moved.point.x, display.visibleFrame.maxX - size.width, accuracy: 1)
        }
    }

    func testAutomaticIndicatorStaysHiddenWithoutAWindow() throws {
        let event = IndicatorVM.ActivateEvent.appChanges(current: nil, prev: nil, inputSourceDidChange: true)
        for mode in [IndicatorPosition.screenCorner, .windowCorner] {
            XCTAssertNil(try windowlessPosition(for: event, mode: mode, size: CGSize(width: 80, height: 30)), "\(mode)")
        }
    }

    private func windowlessPosition(
        for event: IndicatorVM.ActivateEvent, mode: IndicatorPosition, size: CGSize
    ) throws -> PreferencesVM.IndicatorPositionInfo? {
        let keys = ["isDetectSpotlightLikeApp", "indicatorPosition", "indicatorPositionAlignment"]
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer { for key in keys { defaults.set(domain[key], forKey: key) } }

        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        preferences.preferences.isEnhancedModeEnabled = false
        preferences.preferences.indicatorPosition = mode
        preferences.preferences.indicatorPositionAlignment = .center
        let app = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.windowless", pid: 999_987)
        let positioned = expectation(description: "Windowless app placement")
        var result: PreferencesVM.IndicatorPositionInfo?
        let subscription = preferences.getIndicatorPositionPublisher(appSize: size, app: app, event: event)
            .sink {
                result = $0
                positioned.fulfill()
            }
        defer { subscription.cancel() }
        wait(for: [positioned], timeout: 2)
        return result
    }

    func testScrollingHidesInitialHelperCaretBeforeObserverAttachment() {
        let observer = PassthroughSubject<IndicatorWindowController.AlwaysNearMouse.Trigger, Never>()
        let scrolling = PassthroughSubject<Bool, Never>()
        var helper: Placement? = .caret(point)
        var placements: [Placement] = []
        var queries = 0
        let subscription = trackedPlacement(
            isScrolling: scrolling.eraseToAnyPublisher(),
            changes: observer.eraseToAnyPublisher(),
            helper: { helper }
        ) {
            queries += 1
            return Just((.inputCursor, self.point)).eraseToAnyPublisher()
        }.sink { placements.append($0) }
        defer { subscription.cancel() }

        XCTAssertEqual(queries, 0)
        XCTAssertEqual(placements, [.caret(point)])
        scrolling.send(true)
        XCTAssertEqual(placements, [.caret(point), .hidden])
        helper = nil
        observer.send(.refresh)
        XCTAssertEqual(queries, 0)
        scrolling.send(false)
        XCTAssertEqual(placements, [.caret(point), .hidden, .caret(point)])
        XCTAssertEqual(queries, 1)
    }

    func testFieldChangeHidesTheCaretBeforeTheNewLookupCompletes() {
        let events = PassthroughSubject<IndicatorWindowController.AlwaysNearMouse.Trigger, Never>()
        let position = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        let subscription = trackedPlacement(
            isScrolling: Empty().eraseToAnyPublisher(),
            changes: events.eraseToAnyPublisher(),
            getPosition: { position.eraseToAnyPublisher() }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }
        events.send(.refresh)
        position.send((.inputCursor, point))
        events.send(.poll)
        XCTAssertEqual(placements, [.mouse, .caret(point)])
        events.send(.focus)
        XCTAssertEqual(placements, [.mouse, .caret(point), .hidden])
        position.send((.inputCursor, point)) // The previous poll's answer is stale.
        XCTAssertEqual(placements.last, .hidden)
        let other = CGPoint(x: 55, y: 20)
        position.send((.inputCursor, other))
        XCTAssertEqual(placements, [.mouse, .caret(point), .hidden, .caret(other)])
    }

    func testWindowFocusAloneInvalidatesTheDisplayedCaret() {
        let lookups = CaretLookups()
        XCTAssertTrue(CaretFocusObserver.focusNotifications.contains(.focusedWindowChanged))
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let reply = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        let subscription = trackedPlacement(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
            getPosition: { reply.eraseToAnyPublisher() }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }
        changes.send(Tracker.trigger(for: nil, pid: 42, lookups: lookups))
        reply.send((.inputCursor, point))
        XCTAssertEqual(placements.last, .caret(point))
        changes.send(Tracker.trigger(for: .focusedWindowChanged, pid: 42, lookups: lookups))
        XCTAssertEqual(placements.last, .hidden)
        reply.send(nil)
        XCTAssertEqual(placements.last, .mouse)
    }

    func testScrollingHidesCaret() {
        XCTAssertEqual(
            IndicatorWindowController.AlwaysNearMouse.placement(isScrolling: true, position: (.inputCursor, point)),
            Placement.hidden
        )
    }

    func testNoPositionFollowsMouse() {
        XCTAssertEqual(
            IndicatorWindowController.AlwaysNearMouse.placement(isScrolling: false, position: nil),
            Placement.mouse
        )
    }

    func testInputCursorPinsToCaret() {
        XCTAssertEqual(
            IndicatorWindowController.AlwaysNearMouse.placement(isScrolling: false, position: (.inputCursor, point)),
            Placement.caret(point)
        )
    }

    func testInputRectPinsToCaret() {
        XCTAssertEqual(
            IndicatorWindowController.AlwaysNearMouse.placement(isScrolling: false, position: (.inputRect, point)),
            Placement.caret(point)
        )
    }

    func testNonInputPositionsFollowMouse() {
        let kinds: [IndicatorActuallyPositionKind] = [.nearMouse, .windowCorner, .screenCorner, .floatingApp]

        for kind in kinds {
            XCTAssertEqual(
                IndicatorWindowController.AlwaysNearMouse.placement(isScrolling: false, position: (kind, point)),
                Placement.mouse,
                "\(kind) should follow the mouse"
            )
        }
    }

    func testScrollingWithoutCaretKeepsFollowingMouse() {
        let positions: [PreferencesVM.IndicatorPositionInfo?] = [
            nil, (.nearMouse, point), (.windowCorner, point),
            (.screenCorner, point), (.floatingApp, point),
        ]

        for position in positions {
            let scrolling = PassthroughSubject<Bool, Never>()
            var placements: [Placement] = []
            var queryCount = 0
            let subscription = trackedPlacement(isScrolling: scrolling.eraseToAnyPublisher()) {
                queryCount += 1
                return Just(position).eraseToAnyPublisher()
            }
            .sink { placements.append($0) }

            scrolling.send(false)
            scrolling.send(true)
            scrolling.send(true)
            XCTAssertEqual(placements, [.mouse])
            XCTAssertEqual(queryCount, 1, "Scrolling must not add Accessibility queries")

            scrolling.send(false)
            XCTAssertEqual(placements, [.mouse])
            XCTAssertEqual(queryCount, 2)
            subscription.cancel()
        }
    }

    func testCaretHidesImmediatelyWhileScrollingAndResolvesAgainAfterward() {
        for kind in [IndicatorActuallyPositionKind.inputCursor, .inputRect] {
            let scrolling = PassthroughSubject<Bool, Never>()
            let position = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
            var placements: [Placement] = []
            var queryCount = 0
            let subscription = trackedPlacement(isScrolling: scrolling.eraseToAnyPublisher()) {
                queryCount += 1
                return position.eraseToAnyPublisher()
            }
            .sink { placements.append($0) }

            scrolling.send(false)
            position.send((kind, point))
            scrolling.send(true)
            XCTAssertEqual(placements, [.mouse, .caret(point), .hidden])
            XCTAssertEqual(queryCount, 1)

            // A query cancelled by scrolling cannot restore a stale caret.
            position.send((kind, CGPoint(x: 30, y: 40)))
            scrolling.send(true)
            XCTAssertEqual(placements, [.mouse, .caret(point), .hidden])

            scrolling.send(false)
            XCTAssertEqual(queryCount, 2)
            let movedPoint = CGPoint(x: 50, y: 60)
            position.send((kind, movedPoint))
            XCTAssertEqual(placements, [.mouse, .caret(point), .hidden, .caret(movedPoint)])

            // Losing text focus must also clear the remembered caret placement.
            scrolling.send(false)
            position.send(nil)
            scrolling.send(true)
            XCTAssertEqual(placements, [.mouse, .caret(point), .hidden, .caret(movedPoint), .mouse])
            subscription.cancel()
        }
    }

    func testScrollingBeforeFirstCaretResultKeepsMouseFallback() {
        let scrolling = PassthroughSubject<Bool, Never>()
        let position = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        let subscription = trackedPlacement(
            isScrolling: scrolling.eraseToAnyPublisher(), getPosition: { position.eraseToAnyPublisher() }
        )
        .sink { placements.append($0) }

        scrolling.send(false)
        scrolling.send(true)
        position.send((.inputCursor, point))
        XCTAssertEqual(placements, [.mouse])

        scrolling.send(false)
        position.send((.inputCursor, point))
        XCTAssertEqual(placements, [.mouse, .caret(point)])
        subscription.cancel()
    }

    func testStandaloneCaretKeepsTrackingAcrossCapsLockAndAppearanceChanges() {
        let keys = [
            "isDetectSpotlightLikeApp", "isEnableAlwaysOnIndicator", "isAlwaysDisplayIndicatorNearMouse",
            "isShowCapsLockStatus", "isKeepCapsLockIndicatorVisible", "indicatorOpacity",
        ]
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer { for key in keys { defaults.set(domain[key], forKey: key) } }

        func flushContext() {
            let flushed = expectation(description: "Standalone tracking context")
            DispatchQueue.main.async { flushed.fulfill() }
            wait(for: [flushed], timeout: 1)
        }

        let preferences = Preferences()
        preferences.isEnhancedModeEnabled = true
        preferences.isAlwaysDisplayIndicatorNearMouse = false
        preferences.isEnableAlwaysOnIndicator = true
        preferences.isKeepCapsLockIndicatorVisible = true
        preferences.isShowCapsLockStatus = false
        let settings = CurrentValueSubject<Preferences, Never>(preferences)
        let capsLock = CurrentValueSubject<Bool, Never>(false)
        let app = AppKind.normal(app: .current, info: (focusedElement: nil, isFocusOnInputContainer: true))
        let apps = CurrentValueSubject<AppKind?, Never>(app)
        let caret = PassthroughSubject<Placement, Never>()
        var starts = 0
        var positions: [CGPoint?] = []
        let subscription = IndicatorWindowController.alwaysOnPositionPublisher(
            apps: apps.eraseToAnyPublisher(),
            context: Publishers.CombineLatest3(settings, Just(false), capsLock).eraseToAnyPublisher(),
            isAppAllowed: { _ in true },
            getPosition: { _ in
                caret.handleEvents(receiveSubscription: { _ in starts += 1 }).eraseToAnyPublisher()
            }
        ).sink { positions.append($0) }
        defer { subscription.cancel() }
        flushContext()
        caret.send(.caret(point))

        for showStatus in [false, true] {
            if showStatus {
                preferences.isShowCapsLockStatus = true
                settings.send(preferences)
            }
            capsLock.send(true)
            capsLock.send(false)
            flushContext()
            XCTAssertEqual(starts, 1, "Show Caps Lock status = \(showStatus)")
            XCTAssertEqual(positions, [nil, point], "A stationary caret may not get another AX reply")
        }

        preferences.indicatorOpacity = 0.75
        settings.send(preferences)
        flushContext()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(positions, [nil, point])

        apps.send(app)
        flushContext()
        XCTAssertEqual(starts, 2, "An explicit app context change still invalidates the caret")
        XCTAssertEqual(positions.last, .some(nil))
        caret.send(.caret(point))

        preferences.isEnableAlwaysOnIndicator = false
        settings.send(preferences)
        flushContext()
        XCTAssertEqual(positions.last, .some(nil))
        capsLock.send(true)
        flushContext()
        XCTAssertEqual(starts, 3, "Caps Lock alone should now start tracking")
        caret.send(.caret(point))
        XCTAssertEqual(positions.last, point)
        capsLock.send(false)
        flushContext()
        XCTAssertEqual(positions.last, .some(nil))
    }

    func testLayoutChangesReuseOneCaretReadAndRespectScrolling() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        let geometry = CursorRectInfo(rect: rect, kind: .caret)
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let scrolling = PassthroughSubject<Bool, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        var queries = 0
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: scrolling.eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher()
        ) { _ in
            queries += 1
            return Just(.accessibility(geometry)).eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher()
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        layouts.send(labelLayout)
        layouts.send(.init(position: .above, height: 36))
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(placements, [
            .mouse,
            .caret(CGPoint(x: rect.midX, y: rect.minY - 14)),
            .caret(CGPoint(x: rect.midX, y: rect.minY - 42)),
            .caret(CGPoint(x: rect.midX, y: rect.maxY + 6)),
        ])

        scrolling.send(true)
        layouts.send(dotLayout)
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(placements.last, .hidden)
        scrolling.send(false)
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(placements.last, .caret(CGPoint(x: rect.midX, y: rect.minY - 14)))
    }

    func testPinnedLabelWaitsForNewGeometryAfterSelectionChanges() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let reply = PassthroughSubject<Tracker.TrackingState, Never>()
        var queries = 0
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(), now: { 0 }
        ) { _ in
            queries += 1
            return reply.eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher(), badgeVisible: { true }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        reply.send(.accessibility(CursorRectInfo(rect: rect, kind: .caret)))
        let dot = Placement.caret(CGPoint(x: rect.midX, y: rect.minY - 14))
        changes.send(.text)
        XCTAssertEqual(placements, [.mouse, dot], "Fast typing should leave the dot visible")
        layouts.send(labelLayout)
        XCTAssertEqual(placements, [.mouse, dot], "Do not start a badge at the previous selection")
        XCTAssertEqual(queries, 2, "The pending selection lookup should also place the label")

        reply.send(.accessibility(CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)))
        XCTAssertEqual(placements, [.mouse, dot, .caret(CGPoint(x: rect.midX + 50, y: rect.minY - 42))])
    }

    func testStandaloneDotHidesIfItGrowsWhileTheNewSelectionIsPending() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let reply = PassthroughSubject<Tracker.TrackingState, Never>()
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(), now: { 0 }
        ) { _ in reply.eraseToAnyPublisher() }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher()
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        reply.send(.accessibility(CursorRectInfo(rect: rect, kind: .caret)))
        changes.send(.text)
        layouts.send(dotLayout)
        XCTAssertEqual(placements, [.mouse, .caret(CGPoint(x: rect.midX, y: rect.minY - 14))])
        layouts.send(.init(position: .below, height: 24))
        XCTAssertEqual(placements.last, .hidden, "The Caps Lock marker would cover text at the dot's old origin")
        reply.send(.accessibility(CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)))
        XCTAssertEqual(placements.last, .caret(CGPoint(x: rect.midX + 50, y: rect.minY - 30)))
    }

    func testPinnedLabelRechecksInputWhenTheAppOmitsSelectionNotifications() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        enum InFlight { case none, poll, label }
        for (slow, inFlight) in [(true, InFlight.none), (false, .none), (false, .poll), (false, .label)] {
            var now: TimeInterval = 100
            var lastInput: TimeInterval = 0
            var reads: [CaretLookups.Completion] = []
            let lookups = CaretLookups(
                now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
                run: { _, complete in reads.append(complete) }
            )
            let changes = PassthroughSubject<Tracker.Trigger, Never>()
            let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
            var badge = false
            var request: IndicatorWindowController.PinnedPlacementRequest?
            var placements: [Placement] = []
            let states = Tracker.trackingPublisher(
                isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
                tracking: (lookups, 42), now: { now }
            ) { purpose in
                lookups.geometry(in: 42, purpose: purpose) { nil }
                    .map { Tracker.TrackingState.accessibility($0) }
                    .eraseToAnyPublisher()
            }
            let subscription = IndicatorWindowController.caretPlacementPublisher(
                states: states, layouts: layouts.eraseToAnyPublisher(),
                badgeRequested: { request?.takeLookup() == true }, badgeVisible: { badge }
            ).sink { placements.append($0) }
            defer { subscription.cancel() }

            changes.send(.refresh)
            now += slow ? 0.35 : 0.005
            try XCTUnwrap(reads.first)(.success(CursorRectInfo(rect: rect, kind: .caret)), 100, now)
            badge = true
            request = .init(placed: { _ in })
            layouts.send(labelLayout)
            let oldLabel = Placement.caret(CGPoint(x: rect.midX, y: rect.minY - 42))
            XCTAssertEqual(placements.last, oldLabel)
            XCTAssertEqual(reads.count, 1, "A layout change alone can reuse the dot's geometry")
            badge = false
            layouts.send(dotLayout)
            placements.removeAll()

            // A click or arrow moved the caret before the next poll. No .text arrived.
            now += 0.12
            lastInput = now
            let started = now
            var label: AnyCancellable?
            defer { label?.cancel() }
            switch inFlight {
            case .none: break
            case .poll: changes.send(.poll)
            case .label:
                label = lookups.geometry(in: 42, purpose: .placement, activationID: "shortcut") { nil }
                    .sink { _ in }
                now += 0.001
            }
            badge = true
            request = .init(placed: { _ in })
            layouts.send(labelLayout)
            XCTAssertTrue(placements.isEmpty, "Never start feedback at the previous caret")
            layouts.send(labelLayout)
            changes.send(.helper)
            XCTAssertFalse(placements.contains(oldLabel))
            XCTAssertEqual(reads.count, 2, "The shortcut may bypass a slow app's pause once")
            let moved = CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)
            now += 0.005
            try XCTUnwrap(reads.dropFirst().first)(.success(moved), started, now)
            XCTAssertEqual(placements, [.caret(CGPoint(x: rect.midX + 50, y: rect.minY - 42))])
            XCTAssertEqual(reads.count, 2)
        }
    }

    func testPinnedShortcutFallsBackWithoutRetryingAFailedFreshLookup() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        for error in [UIElement.CursorLookupError.missingFocus, .unexpectedProcess] {
            var now: TimeInterval = 100
            var lastInput: TimeInterval = 0
            var reads: [CaretLookups.Completion] = []
            let lookups = CaretLookups(
                now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
                run: { _, finish in reads.append(finish) }
            )
            let changes = PassthroughSubject<Tracker.Trigger, Never>()
            let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
            var placements: [Placement] = []
            let states = Tracker.trackingPublisher(
                isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
                tracking: (lookups, 42), now: { now }
            ) { purpose in
                lookups.geometry(in: 42, purpose: purpose) { nil }
                    .map { Tracker.TrackingState.accessibility($0) }
                    .eraseToAnyPublisher()
            }
            let subscription = IndicatorWindowController.caretPlacementPublisher(
                states: states, layouts: layouts.eraseToAnyPublisher(),
                badgeRequested: { true }, badgeVisible: { layouts.value.height > 8 }
            ).sink { placements.append($0) }
            defer { subscription.cancel() }

            changes.send(.refresh)
            now = 100.005
            try XCTUnwrap(reads.first)(.success(CursorRectInfo(rect: rect, kind: .caret)), 100, now)
            XCTAssertEqual(placements.last, .caret(CGPoint(x: rect.midX, y: rect.minY - 14)))
            placements.removeAll()

            // A click without an AX notification leaves no read in progress.
            lastInput = 100.1
            now = 100.12
            layouts.send(labelLayout)
            XCTAssertEqual(reads.count, 2)
            XCTAssertTrue(placements.isEmpty)
            now = 100.126
            try XCTUnwrap(reads.dropFirst().first)(.failure(error), 100.121, now)
            XCTAssertEqual(placements, [.mouse], "Use the pointer immediately after \(error)")
            XCTAssertEqual(reads.count, 2, "The shortcut already started its own lookup")
        }
    }

    func testPinnedShortcutChecksTheNewFieldAfterASlowPreviousFieldReply() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        var now: TimeInterval = 100
        var reads: [(start: TimeInterval, finish: CaretLookups.Completion)] = []
        let lookups = CaretLookups(
            now: { now }, secondsSinceInput: { .infinity }, frontmostPID: { 42 },
            run: { _, finish in reads.append((now, finish)) }
        )
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        var request: IndicatorWindowController.PinnedPlacementRequest?
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
            tracking: (lookups, 42), now: { now }
        ) { purpose in
            lookups.geometry(in: 42, purpose: purpose) { nil }
                .map { Tracker.TrackingState.accessibility($0) }
                .eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher(),
            badgeRequested: { request?.takeLookup() == true }, badgeVisible: { request != nil }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        let previous = try XCTUnwrap(reads.first)
        now += 0.05
        changes.send(Tracker.trigger(for: .focusedUIElementChanged, pid: 42, lookups: lookups))
        now += 0.05
        placements.removeAll()
        request = .init(placed: { _ in })
        layouts.send(labelLayout)
        XCTAssertEqual(reads.count, 1, "The two fields must never be queried concurrently")

        now += 0.25
        previous.finish(.success(CursorRectInfo(rect: rect, kind: .caret)), previous.start, now)
        XCTAssertEqual(placements, [.mouse], "Never pin the badge to the previous field")
        let fresh = try XCTUnwrap(reads.dropFirst().first, "The shortcut must bypass the previous field's pause")
        XCTAssertEqual(fresh.start, now)
        now += 0.1
        let moved = CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)
        fresh.finish(.success(moved), fresh.start, now)
        XCTAssertEqual(placements.last, .caret(CGPoint(x: moved.rect.midX, y: moved.rect.minY - 42)))

        layouts.send(labelLayout)
        changes.send(.poll)
        XCTAssertEqual(reads.count, 2, "A badge refresh and ordinary poll must respect the new pause")
    }

    func testPinnedShortcutReplacesADeferredPollAndFallsBackAfterAFreshFocusFailure() throws {
        try checkPinnedShortcutDuringDeferredPoll(shortcutBeforeRead: true)
    }

    func testPinnedShortcutRetriesAnOvertakenDeferredFocusFailure() throws {
        try checkPinnedShortcutDuringDeferredPoll(shortcutBeforeRead: false)
    }

    private func checkPinnedShortcutDuringDeferredPoll(shortcutBeforeRead: Bool) throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        var now: TimeInterval = 100.45
        var lastInput: TimeInterval = 0
        var reads: [(start: TimeInterval, finish: CaretLookups.Completion)] = []
        let resume = PassthroughSubject<Void, Never>()
        var deadline: TimeInterval?
        let lookups = CaretLookups(
            now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
            delay: { seconds in
                deadline = now + seconds
                return resume.first().eraseToAnyPublisher()
            },
            run: { _, finish in reads.append((now, finish)) }
        )
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
            tracking: (lookups, 42), now: { now }
        ) { purpose in
            lookups.geometry(in: 42, purpose: purpose) { nil }
                .map { Tracker.TrackingState.accessibility($0) }
                .eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher(),
            badgeRequested: { true }, badgeVisible: { layouts.value.height > 8 }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        let initial = try XCTUnwrap(reads.first)
        now += 0.075
        initial.finish(.success(CursorRectInfo(rect: rect, kind: .caret)), initial.start, now)
        XCTAssertEqual(placements.last, .caret(CGPoint(x: rect.midX, y: rect.minY - 14)))
        placements.removeAll()

        // A click without a selection notification leaves the poll due while the app is still paused.
        lastInput = 101.97
        now = 102
        changes.send(.poll)
        XCTAssertEqual(reads.count, 1)
        let due = try XCTUnwrap(deadline)
        XCTAssertGreaterThan(due, now)

        // A modifier-only shortcut can arrive on either side of the actual AX read.
        now = (now + due) / 2
        if shortcutBeforeRead { layouts.send(labelLayout) }
        XCTAssertEqual(reads.count, shortcutBeforeRead ? 2 : 1, "A shortcut replaces a deferred poll immediately")
        now = due + 0.001
        resume.send(())
        let poll = try XCTUnwrap(reads.dropFirst().first)
        now += 0.002
        if !shortcutBeforeRead { layouts.send(labelLayout) }
        XCTAssertEqual(reads.count, 2, "The original timer must not start a second lookup")
        XCTAssertTrue(placements.isEmpty)
        now += 0.003
        poll.finish(.failure(UIElement.CursorLookupError.missingFocus), poll.start, now)

        if shortcutBeforeRead {
            XCTAssertEqual(placements, [.mouse], "The shortcut already checked focus")
            XCTAssertEqual(reads.count, 2)
        } else {
            XCTAssertTrue(placements.isEmpty)
            let retry = try XCTUnwrap(reads.dropFirst(2).first)
            now += 0.005
            let moved = CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)
            retry.finish(.success(moved), retry.start, now)
            XCTAssertEqual(placements, [.caret(CGPoint(x: rect.midX + 50, y: rect.minY - 42))])
            XCTAssertEqual(reads.count, 3, "Allow one fresh lookup after the shortcut overtook the poll")
        }
    }

    func testPinnedLabelWaitsForItsOwnBelowCaretPosition() {
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let dot = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        let label = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        let state = Tracker.TrackingState.ready { layout in
            (layout.height == 8 ? dot : label).eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: Just(state).eraseToAnyPublisher(), layouts: layouts.eraseToAnyPublisher()
        )
        .sink { placements.append($0) }
        defer { subscription.cancel() }

        let dotPoint = CGPoint(x: 401, y: 286)
        let labelPoint = CGPoint(x: 401, y: 258)
        dot.send((.inputCursor, dotPoint))
        XCTAssertEqual(placements, [.caret(dotPoint)])
        layouts.send(labelLayout)
        XCTAssertEqual(placements, [.caret(dotPoint)], "The label must not be drawn at the dot's point")
        label.send((.inputCursor, labelPoint))
        XCTAssertEqual(placements, [.caret(dotPoint), .caret(labelPoint)])
    }

    func testPinnedLabelDiscardsPollStartedBeforeUnreportedInput() throws {
        try checkPinnedLabelDuringRead(.poll)
    }

    func testPinnedLabelRejectsInitialFocusAndTextReadsOvertakenByInput() throws {
        for trigger in [Tracker.Trigger.refresh, .focus, .text] {
            try checkPinnedLabelDuringRead(trigger)
        }
    }

    func testPinnedLabelRejectsOvertakenPollAfterNoCaretWasFound() throws {
        try checkPinnedLabelDuringRead(.poll, missingCaret: true)
    }

    func testPinnedShortcutRechecksAnOvertakenPollThatFoundNoCaret() throws {
        try checkPinnedLabelDuringRead(.poll, missingCaret: true, pendingReply: .missing)
        try checkPinnedLabelDuringRead(.poll, missingCaret: true, pendingReply: .slowMissing)
    }

    func testPinnedShortcutRechecksAMissingCaretBeforeTheNextPoll() throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        for (slow, recovered) in [(false, true), (false, false), (true, false), (true, true)] {
            var now: TimeInterval = 100
            var lastInput: TimeInterval = 0
            var reads: [CaretLookups.Completion] = []
            let lookups = CaretLookups(
                now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
                run: { _, finish in reads.append(finish) }
            )
            let changes = PassthroughSubject<Tracker.Trigger, Never>()
            let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
            var badge = false
            var request: IndicatorWindowController.PinnedPlacementRequest?
            var placements: [Placement] = []
            let states = Tracker.trackingPublisher(
                isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
                tracking: (lookups, 42), now: { now }
            ) { purpose in
                lookups.geometry(in: 42, purpose: purpose) { nil }
                    .map { Tracker.TrackingState.accessibility($0) }
                    .eraseToAnyPublisher()
            }
            let subscription = IndicatorWindowController.caretPlacementPublisher(
                states: states, layouts: layouts.eraseToAnyPublisher(),
                badgeRequested: { request?.takeLookup() == true }, badgeVisible: { badge }
            ).sink { placements.append($0) }
            defer { subscription.cancel() }

            changes.send(.refresh)
            now += slow ? 0.35 : 0.005
            try XCTUnwrap(reads.first)(.success(nil), 100, now)
            now += 0.1
            lastInput = now
            layouts.send(dotLayout)
            layouts.send(.init(position: .above, height: 8))
            XCTAssertEqual(reads.count, 1, "Restyling a pointer must not query the app")

            placements.removeAll()
            badge = true
            layouts.send(labelLayout)
            XCTAssertEqual(reads.count, 1, "Showing a badge without a shortcut is only a restyle")
            request = .init(placed: { _ in })
            layouts.send(labelLayout)
            XCTAssertEqual(reads.count, 2, "An explicit request should recheck even a slow app immediately")
            let started = now
            now += slow ? 0.35 : 0.005
            let result = recovered ? CursorRectInfo(rect: rect, kind: .caret) : nil
            try XCTUnwrap(reads.dropFirst().first)(.success(result), started, now)
            XCTAssertEqual(placements.last, recovered ? .caret(CGPoint(x: rect.midX, y: rect.minY - 42)) : .mouse)

            layouts.send(labelLayout)
            layouts.send(.init(position: .below, height: 38))
            changes.send(.helper)
            XCTAssertEqual(reads.count, 2, "Refreshing a visible badge must not start another lookup")

            now += 0.1
            lastInput = now
            request = .init(placed: { _ in })
            layouts.send(layouts.value)
            XCTAssertEqual(reads.count, 3, "A repeated shortcut can request a new position at the same size")
            let repeated = now
            now += 0.001
            lastInput = now
            layouts.send(layouts.value)
            changes.send(.helper)
            now += 0.005
            try XCTUnwrap(reads.dropFirst(2).first)(.success(result), repeated, now)
            XCTAssertEqual(placements.last, .mouse)
            XCTAssertEqual(reads.count, 3, "A refresh during the read cannot renew the shortcut's one lookup")
        }
    }

    func testPinnedLabelRecheckSharesThePollQueuedDuringATextRead() throws {
        // Expect three AX reads for the initial caret, interrupted text and shared post-click position.
        try checkPinnedLabelDuringRead(.text, pollDuringRead: true)
    }

    private enum PendingReply { case caret, missing, slowMissing }

    private func checkPinnedLabelDuringRead(
        _ trigger: Tracker.Trigger, missingCaret: Bool = false, pollDuringRead: Bool = false,
        pendingReply: PendingReply = .caret
    ) throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        for keepsTyping in [false, true] {
            var now: TimeInterval = 100
            var lastInput: TimeInterval = 0
            var reads: [(start: TimeInterval, finish: CaretLookups.Completion)] = []
            let lookups = CaretLookups(
                now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
                run: { _, finish in reads.append((now, finish)) }
            )
            let changes = PassthroughSubject<Tracker.Trigger, Never>()
            let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
            var placements: [Placement] = []
            let states = Tracker.trackingPublisher(
                isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
                tracking: (lookups, 42), now: { now }
            ) { purpose in
                lookups.geometry(in: 42, purpose: purpose) { nil }
                    .map { Tracker.TrackingState.accessibility($0) }
                    .eraseToAnyPublisher()
            }
            let subscription = IndicatorWindowController.caretPlacementPublisher(
                states: states, layouts: layouts.eraseToAnyPublisher(),
                badgeRequested: { true }, badgeVisible: { layouts.value.height > 8 }
            ).sink { placements.append($0) }
            defer { subscription.cancel() }

            func finish(_ index: Int, at position: CGRect?, after duration: TimeInterval = 0.005) throws {
                let read = try XCTUnwrap(reads.dropFirst(index).first)
                now = read.start + duration
                read.finish(.success(position.map { CursorRectInfo(rect: $0, kind: .caret) }), read.start, now)
            }

            if trigger != .refresh {
                changes.send(.refresh)
                try finish(0, at: missingCaret ? nil : rect)
                now += 1
            }
            let pending = reads.count
            if trigger == .focus { lookups.focusChanged(in: 42) }
            changes.send(trigger)
            placements.removeAll()
            now += 0.002
            lastInput = now
            layouts.send(labelLayout)
            let fallback: [Placement] = trigger == .focus || trigger == .refresh || missingCaret ? [.mouse] : []
            XCTAssertEqual(placements, fallback, "\(trigger)")
            XCTAssertEqual(reads.count, pending + 1)
            if pollDuringRead {
                now += 0.001
                changes.send(.poll)
            }
            try finish(
                pending, at: pendingReply == .caret ? rect : nil,
                after: pendingReply == .slowMissing ? 0.35 : 0.005
            )
            XCTAssertEqual(placements, fallback, "The \(trigger) read began before the click moved the caret")
            XCTAssertEqual(reads.count, pending + 2, "Allow one shortcut lookup after a stale \(trigger) reply")
            guard reads.count == pending + 2 else { continue }

            if keepsTyping {
                now += 0.002
                lastInput = now
            }
            let stillMissing = pendingReply == .missing && keepsTyping
            try finish(pending + 1, at: stillMissing ? nil : rect.offsetBy(dx: 50, dy: 0))
            let fresh = Placement.caret(CGPoint(x: rect.midX + 50, y: rect.minY - 42))
            XCTAssertEqual(placements, keepsTyping ? [.mouse] : fallback + [fresh], "\(trigger)")
            XCTAssertEqual(reads.count, pending + 2, "Allow only one retry, even if input continues or the caret is still missing")
        }
    }

    func testSkippedPollRejectsAPreClickFocusReplyWithoutAnotherLayout() throws {
        try checkSkippedPollDuringFocusRead(.dot)
        try checkSkippedPollDuringFocusRead(.badge)
    }

    func testSkippedPollAllowsOnlyAnExplicitShortcutToBypassPollSpacing() throws {
        try checkSkippedPollDuringFocusRead(.restyle)
        try checkSkippedPollDuringFocusRead(.shortcut)
    }

    private enum FocusLayout { case dot, badge, restyle, shortcut }

    private func checkSkippedPollDuringFocusRead(_ layout: FocusLayout) throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        var now: TimeInterval = 100.10
        var lastInput: TimeInterval = 0
        var reads: [CaretLookups.Completion] = []
        let lookups = CaretLookups(
            now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
            run: { _, finish in reads.append(finish) }
        )
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(layout == .badge ? labelLayout : dotLayout)
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
            tracking: (lookups, 42), now: { now }
        ) { purpose in
            lookups.geometry(in: 42, purpose: purpose) { nil }
                .map { Tracker.TrackingState.accessibility($0) }
                .eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher(),
            badgeRequested: { layout == .shortcut }, badgeVisible: { layouts.value.height > 8 }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        // A 35 ms read spaces polls a second apart but permits a new focus lookup.
        changes.send(.refresh)
        now = 100.135
        let initial = CursorRectInfo(rect: rect, kind: .caret)
        try XCTUnwrap(reads.first)(.success(initial), 100.10, now)
        now = 100.98
        placements.removeAll()
        changes.send(Tracker.trigger(for: .focusedWindowChanged, pid: 42, lookups: lookups))
        var expected: [Placement] = layout == .badge ? [.mouse] : [.hidden]
        now = 100.985
        lastInput = now
        if layout == .restyle || layout == .shortcut {
            layouts.send(labelLayout)
            expected.append(.mouse)
        }
        now = 101
        changes.send(.poll)
        XCTAssertEqual(placements, expected)
        XCTAssertEqual(reads.count, 2)

        now = 101.015
        try XCTUnwrap(reads.dropFirst().first)(.success(initial), 100.98, now)
        if layout == .dot { expected.append(.mouse) }
        XCTAssertEqual(placements, expected, "The skipped poll must not make a pre-click reply current")
        XCTAssertEqual(reads.count, layout == .shortcut ? 3 : 2, "Only the shortcut warrants an immediate read")

        if layout != .shortcut {
            now = 102
            changes.send(.poll)
        }
        let start = now
        now += 0.005
        let moved = CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)
        try XCTUnwrap(reads.dropFirst(2).first)(.success(moved), start, now)
        let point = CGPoint(x: rect.midX + 50, y: rect.minY - layouts.value.height - 6)
        XCTAssertEqual(placements, expected + [.caret(point)])
        XCTAssertEqual(reads.count, 3)
    }

    func testSkippedPollReplacesAStaleCaretWithMouseTrackingUntilTheAppRecovers() throws {
        try checkPlacementDuringAppPause(duration: 0.35, typing: false, expected: .mouse)
    }

    func testContinuousSelectionChangesFollowTheMouseDuringALongAppPause() throws {
        try checkPlacementDuringAppPause(duration: 0.35, typing: true, expected: .mouse)
    }

    func testShortAppPauseKeepsTheDotHiddenDuringTyping() throws {
        try checkPlacementDuringAppPause(duration: 0.1, typing: true, expected: .hidden)
    }

    private func checkPlacementDuringAppPause(duration: TimeInterval, typing: Bool, expected: Placement) throws {
        let screen = try XCTUnwrap(NSScreen.main).frame
        let rect = CGRect(x: screen.midX, y: screen.midY, width: 2, height: 20)
        var now: TimeInterval = 100
        var lastInput: TimeInterval = 0
        var reads: [CaretLookups.Completion] = []
        let lookups = CaretLookups(
            now: { now }, secondsSinceInput: { now - lastInput }, frontmostPID: { 42 },
            run: { _, finish in reads.append(finish) }
        )
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let scrolling = PassthroughSubject<Bool, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: scrolling.eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
            tracking: (lookups, 42), now: { now }
        ) { purpose in
            lookups.geometry(in: 42, purpose: purpose) { nil }
                .map { Tracker.TrackingState.accessibility($0) }
                .eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher()
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        now += duration
        try XCTUnwrap(reads.first)(.success(CursorRectInfo(rect: rect, kind: .caret)), 100, now)
        XCTAssertEqual(placements.last, .caret(CGPoint(x: rect.midX, y: rect.minY - 14)))
        if typing {
            // Holding an arrow key never gives the gate its 300 ms typing pause.
            let deadline = now + duration * CaretQueryBackoff.pauseFactor + CaretLookups.longestLag
            placements.removeAll()
            for (index, time) in stride(from: now + 0.2, to: deadline - 0.1, by: 0.2).enumerated() {
                now = time
                lastInput = now
                changes.send(.text)
                if index % 5 == 4 { changes.send(.poll) }
            }
            XCTAssertEqual(placements, [expected])
            XCTAssertEqual(reads.count, 1)
            now = deadline + 0.001
            lastInput = now
            changes.send(.text)
        } else {
            lastInput = now + 0.12
            for second in 1...6 {
                now = 100 + Double(second)
                changes.send(.poll)
                XCTAssertEqual(placements.last, expected, "Keep following the mouse throughout the app pause")
                XCTAssertEqual(reads.count, 1)
            }
            now = 108
            changes.send(.poll)
        }
        let start = now
        now += 0.005
        let moved = CursorRectInfo(rect: rect.offsetBy(dx: 50, dy: 0), kind: .caret)
        try XCTUnwrap(reads.dropFirst().first)(.success(moved), start, now)
        XCTAssertEqual(placements.last, .caret(CGPoint(x: rect.midX + 50, y: rect.minY - 14)))
        scrolling.send(true)
        XCTAssertEqual(placements.last, .hidden, "An active scroll still hides a pinned caret")
    }

    func testScrollingCancelsPendingExpansionAndResumesWithLatestLayout() {
        let scrolling = CurrentValueSubject<Bool, Never>(false)
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let label = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var queries: [IndicatorPosition.CaretLayout] = []
        var placements: [Placement] = []
        let state = Tracker.TrackingState.ready { [point] layout in
            queries.append(layout)
            if layout.height == 8 { return Just((.inputCursor, point)).eraseToAnyPublisher() }
            return label.eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: scrolling.map { $0 ? .scrolling : state }.eraseToAnyPublisher(),
            layouts: layouts.eraseToAnyPublisher()
        )
        .sink { placements.append($0) }
        defer { subscription.cancel() }

        layouts.send(labelLayout)
        layouts.send(labelLayout)
        XCTAssertEqual(queries, [dotLayout, labelLayout])
        XCTAssertEqual(placements, [.caret(point)])
        scrolling.send(true)
        label.send((.inputCursor, .zero))
        layouts.send(dotLayout)
        XCTAssertEqual(queries, [dotLayout, labelLayout])
        XCTAssertEqual(placements.last, .hidden)
        scrolling.send(false)
        XCTAssertEqual(queries, [dotLayout, labelLayout, dotLayout])
        XCTAssertEqual(placements.last, .caret(point))
    }

    func testPointerMovementIsFollowedBeforeTheObserverAttaches() {
        let changes = PassthroughSubject<IndicatorWindowController.AlwaysNearMouse.Trigger, Never>()
        let pointer = PassthroughSubject<Void, Never>()
        var followed: [Placement] = []
        let placement = trackedPlacement(
            isScrolling: Empty().eraseToAnyPublisher(),
            changes: changes.eraseToAnyPublisher(),
            getPosition: { Just((.inputCursor, self.point)).eraseToAnyPublisher() }
        )
        let subscription = pointer.withLatestFrom(placement).sink { followed.append($0) }
        pointer.send(())
        XCTAssertEqual(followed, [.mouse])
        changes.send(.refresh)
        pointer.send(())
        XCTAssertEqual(followed, [.mouse, .caret(point)])
        subscription.cancel()
    }

    func testHelperExpiryHidesOnlyPinnedCaretUntilFreshAccessibilityReply() {
        for placement in [Placement.caret(point), .mouse] {
            let changes = PassthroughSubject<IndicatorWindowController.AlwaysNearMouse.Trigger, Never>()
            let first = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
            let next = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
            var firstCancelled = false
            var helper: Placement?
            var placements: [Placement] = []
            var queries = 0
            let subscription = trackedPlacement(
                isScrolling: Empty().eraseToAnyPublisher(),
                changes: changes.eraseToAnyPublisher(),
                helper: { helper }
            ) {
                queries += 1
                if queries == 1 {
                    return first.handleEvents(receiveCancel: { firstCancelled = true }).eraseToAnyPublisher()
                }
                return next.eraseToAnyPublisher()
            }
            .sink { placements.append($0) }

            XCTAssertEqual(queries, 0)
            changes.send(.refresh)
            helper = placement
            changes.send(.helper)
            XCTAssertTrue(firstCancelled)
            XCTAssertEqual(queries, 1)
            XCTAssertEqual(placements, placement == .mouse ? [.mouse] : [.mouse, placement])
            helper = nil
            changes.send(.helper)
            let expected: [Placement] = placement == .mouse ? [.mouse] : [.mouse, placement, .hidden]
            XCTAssertEqual(placements, expected)
            XCTAssertEqual(queries, 2, "Subscribe to a fresh position immediately on expiry")

            first.send((.inputCursor, CGPoint(x: 30, y: 40)))
            XCTAssertEqual(placements, expected)
            XCTAssertEqual(queries, 2)
            let freshPoint = CGPoint(x: 50, y: 60)
            next.send((.inputCursor, freshPoint))
            XCTAssertEqual(placements, expected + [.caret(freshPoint)])
            subscription.cancel()
        }
    }

    func testBadgeFollowsMouseDuringATypingPauseButNotDuringScrolling() {
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let scrolling = PassthroughSubject<Bool, Never>()
        let badge = CurrentValueSubject<Bool, Never>(false)
        let reply = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        var time: TimeInterval = 0
        var queries = 0
        let subscription = trackedPlacement(
            isScrolling: scrolling.eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(),
            badgeVisible: badge.eraseToAnyPublisher(), now: { time }
        ) {
            queries += 1
            return reply.eraseToAnyPublisher()
        }.sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        time += 0.05
        reply.send((.inputCursor, point))
        changes.send(.text)
        XCTAssertEqual(placements, [.mouse, .caret(point), .hidden])
        badge.send(true)
        for _ in 0..<6 {
            time += 0.18
            changes.send(.text)
            XCTAssertEqual(placements.last, .mouse)
        }
        badge.send(false)
        XCTAssertEqual(placements.last, .hidden)
        XCTAssertEqual(queries, 1, "The badge must not interrupt the typing pause")

        badge.send(true)
        scrolling.send(true)
        XCTAssertEqual(placements.last, .hidden)
        scrolling.send(false)
        XCTAssertEqual(placements.last, .mouse)
        reply.send((.inputCursor, point))
        XCTAssertEqual(placements.last, .caret(point))
        badge.send(false)
        XCTAssertEqual(placements.last, .caret(point))
        XCTAssertEqual(queries, 2)
    }

    func testExplicitShortcutDuringTypingChecksOnceAndKeepsFeedbackVisible() {
        let changes = PassthroughSubject<Tracker.Trigger, Never>()
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let reply = PassthroughSubject<Tracker.TrackingState, Never>()
        var time: TimeInterval = 0
        var request: IndicatorWindowController.PinnedPlacementRequest?
        var purposes: [CaretLookups.Purpose] = []
        var placements: [Placement] = []
        let states = Tracker.trackingPublisher(
            isScrolling: Empty().eraseToAnyPublisher(), changes: changes.eraseToAnyPublisher(), now: { time }
        ) { purpose in
            purposes.append(purpose)
            return reply.eraseToAnyPublisher()
        }
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            states: states, layouts: layouts.eraseToAnyPublisher(),
            badgeRequested: { request?.takeLookup() == true }, badgeVisible: { request != nil }
        ).sink { placements.append($0) }
        defer { subscription.cancel() }

        changes.send(.refresh)
        time += 0.1
        reply.send(.resolved { [point] _ in (.inputCursor, point) })
        changes.send(.text)
        XCTAssertEqual(placements.last, .hidden)
        request = .init(placed: { _ in })
        layouts.send(labelLayout)
        XCTAssertEqual(placements.last, .mouse)
        XCTAssertEqual(purposes, [.tracking, .pinnedShortcut])

        layouts.send(labelLayout)
        changes.send(.helper)
        time += 0.1
        reply.send(.resolved { [point] _ in (.inputCursor, point) })
        XCTAssertEqual(placements.last, .caret(point))
        changes.send(.text)
        XCTAssertEqual(placements.last, .mouse)
        XCTAssertEqual(purposes, [.tracking, .pinnedShortcut], "Typing should use the normal pause again")
    }

    func testFunctionKeyBadgesRemainReadableAtCaretUntilExpiry() {
        let controller = IndicatorViewController()
        let inputSource = InputSource.getCurrentInputSource()

        for mode in [FKeyMode.functionKeys, .mediaKeys] {
            let config = IndicatorViewConfig(
                inputSource: inputSource,
                kind: .iconAndTitle,
                size: .medium,
                bgColor: .black,
                textColor: .white
            )

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0

                controller.prepare(config: config)
                controller.refresh()
                controller.showAlwaysOnView()
                XCTAssertEqual(controller.normalView?.alphaValue, 0)
                XCTAssertEqual(controller.alwaysOnView?.alphaValue, 1)

                var badgeConfig = config
                badgeConfig.badge = .init(glyph: mode.badgeGlyph, title: mode.displayName)
                controller.prepare(config: badgeConfig)
                controller.refresh()
                controller.showAlwaysOnView()
                XCTAssertEqual(controller.normalView?.alphaValue, 1)
                XCTAssertEqual(controller.alwaysOnView?.alphaValue, 0)

                // Caret updates during the one-second badge lifetime must not
                // turn the function/media key feedback into an unlabelled dot.
                controller.refresh()
                controller.showAlwaysOnView()
                XCTAssertEqual(controller.normalView?.alphaValue, 1)
                XCTAssertEqual(controller.alwaysOnView?.alphaValue, 0)

                // The badge timer restores the input-source config on expiry.
                controller.prepare(config: config)
                controller.refresh()
                controller.showAlwaysOnView()
                XCTAssertEqual(controller.normalView?.alphaValue, 0)
                XCTAssertEqual(controller.alwaysOnView?.alphaValue, 1)
            }
        }
    }

    func testPinnedCaretUsesThePendingDotOrBadgeHeightBeforeTheViewChanges() throws {
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        let caret = CursorRectInfo(rect: CGRect(x: 400, y: 200, width: 2, height: 20), kind: .caret)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(), kind: .iconAndTitle, size: .large,
            bgColor: .black, textColor: .white
        )
        for showBadge in [false, true, false] {
            config.badge = showBadge ? .init(glyph: .symbol("globe"), title: "Function Keys") : nil
            controller.prepare(config: config)
            let height = try XCTUnwrap(controller.alwaysOnIndicatorHeight)
            let point = try XCTUnwrap(caret.indicatorPoint(on: [screen], caretPosition: .below, indicatorHeight: height))
            controller.refresh(at: point, displayMode: .alwaysOn)

            let view = try XCTUnwrap(showBadge ? controller.normalView : controller.alwaysOnView)
            let visible = window.convertToScreen(view.convert(view.bounds, to: nil))
            XCTAssertEqual(visible.maxY, 194, accuracy: 1)
            if !showBadge {
                XCTAssertEqual(visible.height, 8)
                XCTAssertEqual(visible.midX, 401)
            }
        }
    }

    func testWiderLabelAppearsInsideScreenBeforeMouseFollowingResumes() throws {
        var smoother = IndicatorWindowController.AlwaysNearMouse.MouseFollowSmoother()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let mouse = CGPoint(x: screen.maxX - 1, y: screen.midY)
        let narrow = CGSize(width: 62, height: 24)
        let wide = CGSize(width: 220, height: 24)
        let initial = IndicatorPosition.pointNearMouse(mouseLocation: mouse, size: narrow, visibleFrame: screen)
        let replacement = IndicatorPosition.pointNearMouse(mouseLocation: mouse, size: wide, visibleFrame: screen)

        XCTAssertEqual(smoother.updateTarget(CGRect(origin: initial, size: narrow), within: screen, immediate: false), initial)
        XCTAssertFalse(screen.contains(CGRect(origin: initial, size: wide)))
        let firstFrame = try XCTUnwrap(smoother.updateTarget(
            CGRect(origin: replacement, size: wide), within: screen, immediate: false, contentChanged: true
        ))
        XCTAssertEqual(firstFrame, replacement)
        XCTAssertTrue(screen.contains(CGRect(origin: firstFrame, size: wide)))

        let next = CGPoint(x: replacement.x - 100, y: replacement.y)
        XCTAssertNil(smoother.updateTarget(CGRect(origin: next, size: wide), within: screen, immediate: false))
        let following = try XCTUnwrap(smoother.step(dt: 1.0 / 120))
        XCTAssertLessThan(following.point.x, replacement.x)
        XCTAssertGreaterThan(following.point.x, next.x)
    }

    func testMouseFollowCrossesOffsetDisplaysWithoutClipping() throws {
        var smoother = IndicatorWindowController.AlwaysNearMouse.MouseFollowSmoother()
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = left.offsetBy(dx: left.width, dy: 300)
        let size = CGSize(width: 220, height: 24)
        let start = IndicatorPosition.pointNearMouse(
            mouseLocation: CGPoint(x: left.maxX - 1, y: right.minY + 1), size: size, visibleFrame: left
        )
        let end = IndicatorPosition.pointNearMouse(
            mouseLocation: CGPoint(x: right.minX + 1, y: right.minY + 1), size: size, visibleFrame: right
        )

        XCTAssertEqual(smoother.updateTarget(CGRect(origin: start, size: size), within: left, immediate: false), start)
        let snapped = smoother.updateTarget(CGRect(origin: end, size: size), within: right, immediate: false)
        let firstFrame = try XCTUnwrap(snapped ?? smoother.step(dt: 1.0 / 120)?.point)
        XCTAssertTrue(right.contains(CGRect(origin: firstFrame, size: size)))
        XCTAssertEqual(firstFrame, end)
    }

    func testMouseFollowSmootherSnapsAndInterpolatesMonotonically() {
        var smoother = IndicatorWindowController.AlwaysNearMouse.MouseFollowSmoother()

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        func frame(_ point: CGPoint) -> CGRect {
            CGRect(origin: point, size: CGSize(width: 62, height: 24))
        }

        let initial = CGPoint(x: 100, y: 100)
        XCTAssertEqual(smoother.updateTarget(frame(initial), within: screen, immediate: false), initial)
        XCTAssertEqual(smoother.current, initial)

        let target = CGPoint(x: 200, y: 150)
        XCTAssertNil(smoother.updateTarget(frame(target), within: screen, immediate: false))

        var previousX = initial.x
        var finished = false
        for _ in 0 ..< 60 {
            guard let step = smoother.step(dt: 1.0 / 120.0) else { break }
            XCTAssertGreaterThanOrEqual(step.point.x, previousX)
            XCTAssertLessThanOrEqual(step.point.x, target.x)
            previousX = step.point.x
            if step.finished {
                finished = true
                XCTAssertEqual(step.point, target)
                break
            }
        }
        XCTAssertTrue(finished)

        let farTarget = CGPoint(x: 1200, y: 150)
        XCTAssertEqual(smoother.updateTarget(frame(farTarget), within: screen, immediate: false), farTarget)

        let nearby = CGPoint(x: 1210, y: 155)
        XCTAssertEqual(smoother.updateTarget(frame(nearby), within: screen, immediate: true), nearby)

        smoother.reset()
        XCTAssertNil(smoother.current)
        let afterReset = CGPoint(x: 40, y: 40)
        XCTAssertEqual(smoother.updateTarget(frame(afterReset), within: screen, immediate: false), afterReset)
    }
}
