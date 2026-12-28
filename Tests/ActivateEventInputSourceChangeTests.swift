import AppKit
import Carbon
import Combine
import XCTest
@testable import Input_Source_Pro

@MainActor
final class ActivateEventInputSourceChangeTests: XCTestCase {
    private let app = NSRunningApplication.current

    private func appKind() -> AppKind {
        .normal(app: app, info: (focusedElement: nil, isFocusOnInputContainer: true))
    }

    func testAppChangesWithUnchangedInputSourceIsFlagged() {
        let event = IndicatorVM.ActivateEvent.appChanges(
            current: appKind(),
            prev: appKind(),
            inputSourceDidChange: false
        )

        XCTAssertTrue(event.isAppChangesWithUnchangedInputSource)
        XCTAssertTrue(event.isAppChangesWithSameAppOrWebsite())
        XCTAssertFalse(event.isJustHide)
    }

    func testAppChangesWithChangedInputSourceIsNotFlagged() {
        let event = IndicatorVM.ActivateEvent.appChanges(
            current: appKind(),
            prev: appKind(),
            inputSourceDidChange: true
        )

        XCTAssertFalse(event.isAppChangesWithUnchangedInputSource)
        XCTAssertTrue(event.isAppChangesWithSameAppOrWebsite())
        XCTAssertFalse(event.isJustHide)
    }

    func testNonAppChangeEventsAreNotFlagged() {
        XCTAssertFalse(IndicatorVM.ActivateEvent.justHide.isAppChangesWithUnchangedInputSource)
        XCTAssertFalse(IndicatorVM.ActivateEvent.longMouseDown.isAppChangesWithUnchangedInputSource)
        XCTAssertFalse(IndicatorVM.ActivateEvent.showCurrentInputSource.isAppChangesWithUnchangedInputSource)
        XCTAssertFalse(IndicatorVM.ActivateEvent.showCurrentInputSource.isAppChangesWithSameAppOrWebsite())
        XCTAssertFalse(IndicatorVM.ActivateEvent.showCurrentInputSource.isJustHide)
        XCTAssertEqual(IndicatorVM.ActivateEvent.showCurrentInputSource.description, "showCurrentInputSource")
    }

    func testJustHideIsFlaggedAndNotAppChange() {
        let event = IndicatorVM.ActivateEvent.justHide
        XCTAssertTrue(event.isJustHide)
        XCTAssertFalse(event.isAppChangesWithUnchangedInputSource)
        XCTAssertFalse(event.isAppChangesWithSameAppOrWebsite())
    }

    func testTimerToleranceCanBeSpecified() {
        let delayPublisher = Timer.delay(seconds: 0.1, tolerance: 0.05)
        let intervalPublisher = Timer.interval(seconds: 0.5, tolerance: 0.05)
        XCTAssertNotNil(delayPublisher)
        XCTAssertNotNil(intervalPublisher)
    }

    func testUnchangedInputSourcePreservesFocusedFieldTracking() {
        XCTAssertEqual(activationMode(inputSourceDidChange: false, focusedField: true), .autoShow)
    }

    func testUnchangedInputSourceSuppressesOnlyTransientAppSwitchActivation() {
        XCTAssertEqual(activationMode(inputSourceDidChange: false), .hide)
        XCTAssertEqual(activationMode(inputSourceDidChange: true), .autoHide)
    }

    func testExplicitHideOverridesFocusedFieldTracking() {
        for focusedField in [false, true] {
            XCTAssertEqual(IndicatorWindowController.activationMode(
                event: .justHide,
                focusedField: focusedField
            ), .hide)
        }
    }

    func testFunctionKeyFeedbackPreservesFocusedFieldTracking() {
        for mode in [FKeyMode.functionKeys, .mediaKeys] {
            XCTAssertEqual(IndicatorWindowController.activationMode(
                event: .functionKeyModeChanges(mode),
                focusedField: true
            ), .autoShow)
        }
    }

    func testShowCurrentInputSourceActivationModeAndBadge() {
        XCTAssertEqual(
            IndicatorWindowController.activationMode(event: .showCurrentInputSource, focusedField: false),
            .autoHide
        )
        XCTAssertEqual(
            IndicatorWindowController.activationMode(event: .showCurrentInputSource, focusedField: true),
            .autoShow
        )
        XCTAssertNil(IndicatorWindowController.statusBadge(for: .showCurrentInputSource))
    }

    func testBothIndicatorsAppearAbovePopUpMenus() throws {
        try withIndicatorController { controller in
            let menuLevel = NSWindow.Level.popUpMenu.rawValue
            XCTAssertGreaterThan(try XCTUnwrap(controller.window).level.rawValue, menuLevel)
            XCTAssertGreaterThan(try XCTUnwrap(controller.alwaysOnIndicator.window).level.rawValue, menuLevel)
        }
    }

    func testSourceChangeWithoutAWindowDismissesManualLabel() throws {
        try withIndicatorController { controller in
            controller.preferencesVM.preferences.isEnhancedModeEnabled = false
            controller.preferencesVM.preferences.indicatorPosition = .screenCorner
            let app = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.windowless", pid: 999_987)
            let kind = AppKind.normal(app: app, info: (focusedElement: nil, isFocusOnInputContainer: false))
            let window = try XCTUnwrap(controller.window)
            let shown = expectation(description: "Manual label shown on screen")
            let manual = controller.autoHidePublisher(
                event: .showCurrentInputSource, inputSource: TestInputSource("first"), appKind: kind
            ).sink { _ in shown.fulfill() }
            wait(for: [shown], timeout: 2)
            XCTAssertTrue(window.isVisible)
            manual.cancel()

            let changed = TestInputSource("second")
            let finished = expectation(description: "Automatic placement finished")
            let automatic = controller.autoHidePublisher(
                event: .inputSourceChanges(changed, .system), inputSource: changed, appKind: kind
            ).sink(receiveCompletion: { _ in finished.fulfill() }, receiveValue: { _ in })
            defer { automatic.cancel() }
            XCTAssertTrue(window.isVisible)
            wait(for: [finished], timeout: 2)
            XCTAssertFalse(window.isVisible)
        }
    }

    func testManualLabelSurvivesLateCaretAndCapsOnlyMarkerAllowsAutomaticLabels() throws {
        try withIndicatorController { controller in
            let preferences = controller.preferencesVM
            let point = CGPoint(x: 100, y: 200)
            let source = controller.indicatorVM.state.inputSource
            let manual = controller.autoHidePublisher(
                event: .showCurrentInputSource, inputSource: source, appKind: appKind()
            ).sink { _ in }
            XCTAssertEqual(controller.window?.isVisible, true)
            controller.updateDefaultIndicatorSuppression(alwaysOnPosition: point)
            controller.alwaysOnIndicator.position = point
            XCTAssertEqual(controller.window?.isVisible, true)
            manual.cancel()
            controller.isActive = false

            preferences.preferences.isEnableAlwaysOnIndicator = false
            controller.updateDefaultIndicatorSuppression(alwaysOnPosition: point)
            let automatic = controller.autoHidePublisher(
                event: .inputSourceChanges(source, .system), inputSource: source, appKind: appKind()
            ).sink { _ in }
            XCTAssertEqual(controller.window?.isVisible, true)
            preferences.preferences.isEnableAlwaysOnIndicator = true
            controller.updateDefaultIndicatorSuppression(alwaysOnPosition: point)
            XCTAssertEqual(controller.window?.isVisible, false)
            automatic.cancel()
        }
    }

    func testAutomaticLabelFallsBackOnlyWhenTheStandaloneMarkerDoesNotFit() throws {
        try withIndicatorController { controller in
            controller.preferencesVM.preferences.indicatorCaretPosition = .above
            let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
            let field = CursorRectInfo(rect: CGRect(x: 200, y: 0, width: 600, height: 860), kind: .container)
            let source = TestInputSource("A")
            let changed = IndicatorVM.ActivateEvent.inputSourceChanges(source, .system)

            @MainActor func placements(for event: IndicatorVM.ActivateEvent) -> [IndicatorActuallyPositionKind?] {
                var results: [IndicatorActuallyPositionKind?] = []
                controller.preferencesVM.getIndicatorPositionPublisher(
                    appSize: CGSize(width: 67, height: 30), app: app, event: event,
                    alwaysOnHeight: { controller.standaloneCaretHeight },
                    query: { layout in
                        let point = field.indicatorPoint(
                            on: [screen], caretPosition: layout.position, indicatorHeight: layout.height
                        )
                        return Just(point.map { ($0, true) }).eraseToAnyPublisher()
                    }
                ).sink { results.append($0?.kind) }.cancel()
                return results
            }

            XCTAssertEqual(placements(for: changed), [.nearMouse])
            var config = IndicatorViewConfig(
                inputSource: source, kind: .icon, size: .large,
                bgColor: .black, textColor: .white, customSize: 36
            )
            controller.alwaysOnIndicator.update(config: config)
            controller.indicatorVC.prepare(config: config)
            XCTAssertEqual(placements(for: changed), [nil])

            if #available(macOS 26.0, *) {
                config.showsCapsLock = true
                controller.indicatorVC.prepare(config: config)
                XCTAssertEqual(placements(for: .capsLockChanges(true)), [.nearMouse])
                XCTAssertEqual(placements(for: changed), [.nearMouse])

                let badge = IndicatorVM.ActivateEvent.functionKeyModeChanges(.functionKeys)
                config.showsCapsLock = false
                config.badge = IndicatorWindowController.statusBadge(for: badge)
                controller.indicatorVC.prepare(config: config)
                XCTAssertEqual(placements(for: badge), [nil])
            }
        }
    }

    func testPinnedManualLabelAndFunctionBadgeFitAtRightScreenEdge() throws {
        try withIndicatorController { controller in
            controller.preferencesVM.preferences.isAlwaysDisplayIndicatorNearMouse = true
            controller.preferencesVM.preferences.isShowCapsLockStatus = false
            let screen = try XCTUnwrap(NSScreen.main).frame
            let point = CGPoint(x: screen.maxX - 4, y: floor(screen.midY))
            let window = try XCTUnwrap(controller.window)
            let source = TestInputSource("A")
            controller.updateIndicator(event: .inputSourceChanges(source, .noChanges), inputSource: source)
            controller.apply(placement: .caret(point))
            let dot = try XCTUnwrap(controller.indicatorVC.alwaysOnView)
            XCTAssertGreaterThan(dot.alphaValue, 0)
            XCTAssertEqual(window.convertToScreen(dot.convert(dot.bounds, to: nil)).midX, point.x)

            for event in [IndicatorVM.ActivateEvent.showCurrentInputSource, .functionKeyModeChanges(.functionKeys)] {
                controller.updateIndicator(event: event, inputSource: source)
                controller.apply(placement: .caret(point))
                let label = try XCTUnwrap(controller.indicatorVC.normalView)
                XCTAssertGreaterThan(label.alphaValue, 0)
                let visible = window.convertToScreen(label.convert(label.bounds, to: nil))
                XCTAssertTrue(screen.contains(visible), "\(event) at \(visible) exceeds \(screen)")
                XCTAssertEqual(visible.maxX, screen.maxX, accuracy: 1)
                XCTAssertEqual(visible.minY, point.y)
            }
        }
    }

    func testPendingCaretLabelFitsAtTopRightAfterFractionalResize() throws {
        final class USInputSource: InputSource {
            override var id: String { "com.apple.keylayout.US" }
            override var inputModeID: String? { nil }
        }

        try withIndicatorController { controller in
            let screen = try XCTUnwrap(NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor })
            let frame = screen.frame
            let window = try XCTUnwrap(controller.window)
            var config = IndicatorViewConfig(
                inputSource: USInputSource(tisInputSource: InputSource.getCurrentInputSource().tisInputSource),
                kind: .icon, size: .medium, bgColor: .black, textColor: .white, animationStyle: .none
            )
            controller.indicatorVC.prepare(config: config)
            controller.moveIndicator(position: (.inputCursor, CGPoint(x: frame.midX, y: frame.midY)))

            for customSize: CGFloat in [29.25, 43.75] {
                config.customSize = customSize
                controller.indicatorVC.prepare(config: config)
                let pending = try XCTUnwrap(controller.indicatorVC.nextNormalView)
                XCTAssertTrue(pending.window == nil || pending.isHiddenOrHasHiddenAncestor)
                let height = try XCTUnwrap(controller.getAppSize()).height
                let point = CGPoint(x: frame.maxX - 2, y: frame.maxY - height)
                controller.moveIndicator(position: (.inputCursor, point))

                let label = try XCTUnwrap(controller.indicatorVC.normalView)
                XCTAssertGreaterThan(label.alphaValue, 0)
                XCTAssertFalse(label.isHiddenOrHasHiddenAncestor)
                let visible = window.convertToScreen(label.convert(label.bounds, to: nil))
                XCTAssertTrue(frame.contains(visible), "Size \(customSize) at \(visible) exceeds \(frame)")
                XCTAssertTrue(window.frame.contains(visible))
                XCTAssertEqual(visible.maxX, frame.maxX, accuracy: 1)
                XCTAssertEqual(visible.maxY, frame.maxY, accuracy: 1)
            }
        }
    }

    func testCaretLabelKeepsTrailingCapsLockOnScreenWhenItWidens() throws {
        try withIndicatorController { controller in
            let screen = try XCTUnwrap(NSScreen.main).frame
            let window = try XCTUnwrap(controller.window)
            var config = IndicatorViewConfig(
                inputSource: TestInputSource("A"), kind: .title, size: .medium,
                bgColor: .black, textColor: .white, animationStyle: .none
            )
            controller.indicatorVC.prepare(config: config)
            let width = try XCTUnwrap(controller.getAppSize()).width
            let point = CGPoint(x: screen.maxX - width, y: floor(screen.midY))
            controller.moveIndicator(position: (.inputRect, point))

            config.showsCapsLock = true
            controller.indicatorVC.prepare(config: config)
            controller.moveIndicator(position: (.inputRect, point))
            let group = try XCTUnwrap(controller.indicatorVC.normalView)
            let visible = window.convertToScreen(group.convert(group.bounds, to: nil))
            XCTAssertGreaterThan(visible.width, width)
            XCTAssertTrue(screen.contains(visible), "Caps Lock at \(visible) exceeds \(screen)")
            XCTAssertEqual(visible.maxX, screen.maxX, accuracy: 1)
            XCTAssertEqual(visible.minY, point.y)
        }
    }

    func testPinnedContentRefreshesWhenEnabledLayoutsChangeWithoutSwitching() throws {
        let center = NotificationCenter()
        try withIndicatorController(inputSourceNotificationCenter: center) { controller in
            let source = controller.indicatorVM.state.inputSource
            var rendered: [InputSource?] = []
            let subscription = controller.pinnedContentPublisher().sink {
                rendered.append(controller.indicatorVC.config?.inputSource)
            }
            defer { subscription.cancel() }

            @MainActor func flushUpdates() {
                let delivered = expectation(description: "Delivered layout notifications and indicator updates")
                DispatchQueue.main.async {
                    DispatchQueue.main.async { delivered.fulfill() }
                }
                wait(for: [delivered], timeout: 1)
            }

            flushUpdates()
            XCTAssertEqual(rendered, [source])
            let changed = Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String)
            center.post(name: changed, object: nil)
            flushUpdates()
            XCTAssertEqual(rendered, [source, source])
            center.post(name: changed, object: nil)
            center.post(name: changed, object: nil)
            flushUpdates()
            XCTAssertEqual(rendered, [source, source, source])
        }
    }

    func testPinnedManualLabelFollowsCaretUntilLatestRequestExpires() throws {
        try withIndicatorController { controller in
            controller.preferencesVM.preferences.isAlwaysDisplayIndicatorNearMouse = true
            controller.preferencesVM.preferences.isShowCapsLockStatus = false
            controller.preferencesVM.preferences.indicatorCaretPosition = .below
            controller.preferencesVM.preferences.indicatorCustomSize = 36
            let window = try XCTUnwrap(controller.window)
            let view = controller.indicatorVC
            var expirations: [PassthroughSubject<Void, Never>] = []
            var queries: [(layout: IndicatorPosition.CaretLayout, reply: PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>)] = []

            @MainActor func trackApp() -> AnyCancellable {
                let content = controller.pinnedContentPublisher { _ in
                    let expiry = PassthroughSubject<Void, Never>()
                    expirations.append(expiry)
                    return expiry.eraseToAnyPublisher()
                }
                return controller.pinnedCaretPlacementPublisher(
                    refresh: content, isScrolling: Just(false).eraseToAnyPublisher()
                ) { layout in
                    let reply = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
                    queries.append((layout, reply))
                    return reply.eraseToAnyPublisher()
                }
                .sink { controller.apply(placement: $0) }
            }

            @MainActor func reply(at x: CGFloat) throws {
                let query = try XCTUnwrap(queries.last)
                let caret = CursorRectInfo(rect: CGRect(x: x, y: 300, width: 2, height: 20), kind: .caret)
                let point = try XCTUnwrap(caret.indicatorPoint(
                    on: [CGRect(x: 0, y: 0, width: 1440, height: 900)],
                    caretPosition: query.layout.position, indicatorHeight: query.layout.height
                ))
                query.reply.send((.inputCursor, point))
            }

            @MainActor func checkVisible(at x: CGFloat, compact: Bool) throws {
                XCTAssertTrue(controller.isActive)
                let shown = try XCTUnwrap(compact ? view.alwaysOnView : view.normalView)
                let hidden = try XCTUnwrap(compact ? view.normalView : view.alwaysOnView)
                XCTAssertGreaterThan(shown.alphaValue, 0)
                XCTAssertEqual(hidden.alphaValue, 0)
                let frame = window.convertToScreen(shown.convert(shown.bounds, to: nil))
                XCTAssertEqual(frame.maxY, 294, accuracy: 1)
                XCTAssertEqual(compact ? frame.midX : frame.minX, x + 1, accuracy: 1)
            }

            var subscription = trackApp()
            defer { subscription.cancel() }
            try reply(at: 400)
            try checkVisible(at: 400, compact: true)
            let dotHeight = try XCTUnwrap(view.alwaysOnView).bounds.height
            controller.indicatorVM.showCurrentInputSourceSubject.send(())
            try checkVisible(at: 400, compact: true)
            XCTAssertTrue(expirations.isEmpty)
            expirations.last?.send(())
            try reply(at: 400)
            try checkVisible(at: 400, compact: false)
            XCTAssertEqual(expirations.count, 1)
            let labelHeight = try XCTUnwrap(view.normalView).bounds.height
            XCTAssertGreaterThan(labelHeight, dotHeight)
            XCTAssertNil(view.config?.badge)
            controller.indicatorVM.showCurrentInputSourceSubject.send(())
            XCTAssertEqual(expirations.count, 2)
            expirations.first?.send(())
            XCTAssertEqual(queries.count, 2)
            try reply(at: 450)
            try checkVisible(at: 450, compact: false)
            XCTAssertEqual(expirations.count, 2)
            expirations.last?.send(())
            try checkVisible(at: 450, compact: false)
            try reply(at: 450)
            try checkVisible(at: 450, compact: true)

            controller.indicatorVM.showCurrentInputSourceSubject.send(())
            let oldApp = try XCTUnwrap(queries.last)
            subscription.cancel()
            subscription = trackApp()
            XCTAssertEqual(queries.map { $0.layout.height }, [dotHeight, labelHeight, dotHeight, labelHeight, dotHeight])
            oldApp.reply.send((.inputCursor, .zero))
            XCTAssertFalse(controller.isActive)
            try reply(at: 500)
            try checkVisible(at: 500, compact: true)
            XCTAssertEqual(expirations.count, 2)

            controller.indicatorVM.functionKeyModeChangeSubject.send(.functionKeys)
            XCTAssertEqual(expirations.count, 2)
            try reply(at: 500)
            try checkVisible(at: 500, compact: false)
            XCTAssertNotNil(view.config?.badge)
            XCTAssertEqual(expirations.count, 3)
            expirations.last?.send(())
            try reply(at: 500)
            try checkVisible(at: 500, compact: true)
        }
    }

    func testMouseSmoothingKeepsTheOldLabelUntilTheBadgeHasAPosition() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        try withIndicatorController { controller in
            controller.preferencesVM.preferences.isAlwaysDisplayIndicatorNearMouse = true
            controller.preferencesVM.preferences.isShowCapsLockStatus = false
            controller.preferencesVM.preferences.indicatorCustomSize = 36
            let window = try XCTUnwrap(controller.window)
            let reply = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
            let subscription = controller.pinnedCaretPlacementPublisher(
                refresh: controller.pinnedContentPublisher(), isScrolling: Just(false).eraseToAnyPublisher()
            ) { _ in reply.eraseToAnyPublisher() }
            .sink { controller.apply(placement: $0) }
            defer { subscription.cancel() }

            controller.indicatorVC.prepare(config: .init(
                inputSource: TestInputSource("A"), kind: .title, size: .small, bgColor: nil, textColor: nil
            ))
            reply.send(nil)
            controller.apply(placement: .mouse)
            let timer = try XCTUnwrap(controller.mouseFollowTimer)
            let screen = try XCTUnwrap(NSScreen.getScreenWithMouse()).visibleFrame
            let size = try XCTUnwrap(controller.getAppSize())
            let point = IndicatorPosition.pointNearMouse(
                mouseLocation: CGPoint(x: screen.maxX - 1, y: screen.midY), size: size, visibleFrame: screen
            )
            let frame = CGRect(origin: point, size: size)
            _ = controller.mouseSmoother.updateTarget(frame, within: screen, immediate: true)
            _ = controller.mouseSmoother.updateTarget(frame.offsetBy(dx: 0, dy: 100), within: screen, immediate: false)
            timer.fire()
            let labelWidth = window.frame.width

            controller.indicatorVM.functionKeyModeChangeSubject.send(.functionKeys)
            timer.fire()
            XCTAssertEqual(window.frame.width, labelWidth)
            XCTAssertLessThanOrEqual(window.frame.maxX, screen.maxX)

            reply.send(nil)
            XCTAssertGreaterThan(window.frame.width, labelWidth)
            XCTAssertLessThanOrEqual(window.frame.maxX, screen.maxX)
        }
    }

    func testIndependentTriggersActivateWithoutAppSwitchTriggerOrTextFocus() {
        let events: [IndicatorVM.ActivateEvent] = [
            .inputSourceChanges(InputSource.getCurrentInputSource(), .system),
            .longMouseDown,
            .showCurrentInputSource,
        ]

        for event in events {
            XCTAssertTrue(event.shouldActivateInitially(
                onAppSwitch: false,
                onInputFocus: true,
                isInputFocused: false
            ))
        }
    }

    func testExternalSourceChangeAcrossHostsUsesInputSourceTrigger() {
        let previous = state(source: "EN", host: "before.example")
        let current = state(source: "RU", host: "after.example")

        for hideForcedKeyboard in [false, true] {
            let event = activationEvent(
                previous: previous,
                current: current,
                hideWhenSwitchAppWithForceKeyboard: hideForcedKeyboard
            )

            guard case let .inputSourceChanges(source, reason) = event else {
                XCTFail("An external source change must use its enabled trigger across hosts")
                continue
            }
            XCTAssertEqual(source.persistentIdentifier, "RU")
            guard case .system = reason else {
                XCTFail("The external source-change reason must be preserved")
                continue
            }
        }
    }

    func testExternalSourceChangeWithinHostUsesInputSourceTrigger() {
        let event = activationEvent(
            previous: state(source: "EN", host: "example.com"),
            current: state(source: "RU", host: "example.com")
        )

        guard case let .inputSourceChanges(source, reason) = event else {
            return XCTFail("An external source change must use its enabled trigger within a host")
        }
        XCTAssertEqual(source.persistentIdentifier, "RU")
        guard case .system = reason else {
            return XCTFail("The external source-change reason must be preserved")
        }
    }

    func testDisabledSourceTriggerPreservesEnabledAppSwitchTrigger() {
        let previous = state(source: "EN", host: "before.example")
        let current = state(source: "RU", host: "after.example")
        let event = activationEvent(
            previous: previous,
            current: current,
            onAppSwitch: true,
            onInputSourceChange: false
        )

        guard case let .appChanges(actualCurrent, actualPrevious, inputSourceDidChange) = event else {
            return XCTFail("A disabled source trigger must leave the app-switch trigger available")
        }
        XCTAssertEqual(actualCurrent?.getId(), current.appKind?.getId())
        XCTAssertEqual(actualPrevious?.getId(), previous.appKind?.getId())
        XCTAssertTrue(inputSourceDidChange)
    }

    func testExternalSourceChangeStaysHiddenWhenAllTriggersAreDisabled() {
        let event = activationEvent(
            previous: state(source: "EN", host: "before.example"),
            current: state(source: "RU", host: "after.example"),
            onInputSourceChange: false
        )

        XCTAssertTrue(event.isJustHide)
    }

    func testInitialStateDoesNotInventAnExternalSourceChange() {
        let current = state(source: "RU", host: "example.com")

        XCTAssertTrue(activationEvent(previous: nil, current: current).isJustHide)
        let appEvent = activationEvent(previous: nil, current: current, onAppSwitch: true)
        guard case .appChanges = appEvent else {
            return XCTFail("Initial state must continue to use app-switch gating")
        }
    }

    func testSameProgramInAnotherPaneIsAFocusChange() {
        let rule = TerminalRule(program: "claude")
        func state(pane: String) -> IndicatorVM.State {
            .init(
                appKind: .terminal(
                    app: app,
                    info: (focusedElement: nil, isFocusOnInputContainer: true, program: TerminalProgram(key: "claude", pane: pane), rule: rule)
                ),
                inputSource: TestInputSource("EN"),
                inputSourceChangeReason: .noChanges
            )
        }

        let event = activationEvent(previous: state(pane: "A"), current: state(pane: "B"), onInputFocus: true)
        guard case let .appChanges(_, _, inputSourceDidChange) = event else {
            return XCTFail("Another pane must count as landing in a new field")
        }
        XCTAssertFalse(inputSourceDidChange)
        XCTAssertEqual(IndicatorWindowController.activationMode(event: event, focusedField: true), .autoShow)

        XCTAssertTrue(activationEvent(previous: state(pane: "A"), current: state(pane: "B")).isJustHide)
        XCTAssertTrue(activationEvent(previous: state(pane: "A"), current: state(pane: "A"), onInputFocus: true).isJustHide)
    }

    func testRuleDrivenSourceChangesPreserveForcedKeyboardHiding() {
        let previous = state(source: "EN", host: "before.example")
        let forcedSource = TestInputSource("RU")
        let current = state(
            source: "RU",
            host: "after.example",
            reason: .appSpecified(.specified(forcedSource))
        )

        XCTAssertTrue(activationEvent(
            previous: previous,
            current: current,
            onAppSwitch: true,
            hideWhenSwitchAppWithForceKeyboard: true
        ).isJustHide)
        let visibleEvent = activationEvent(previous: previous, current: current, onAppSwitch: true)
        guard case .appChanges = visibleEvent else {
            return XCTFail("Rule-driven switches must retain app-switch gating")
        }

        let cachedEvent = activationEvent(
            previous: previous,
            current: state(source: "RU", host: "after.example", reason: .appSpecified(.cached(forcedSource))),
            onAppSwitch: true,
            hideWhenSwitchAppWithForceKeyboard: true
        )
        guard case .appChanges = cachedEvent else {
            return XCTFail("Restoring a cached source must remain exempt from forced-keyboard hiding")
        }
    }

    func testAppSwitchStillRespectsInputSourceChangesAndFocusedFieldPreference() {
        let unchanged = IndicatorVM.ActivateEvent.appChanges(
            current: appKind(), prev: appKind(), inputSourceDidChange: false
        )
        XCTAssertFalse(unchanged.shouldActivateInitially(
            onAppSwitch: true, onInputFocus: false, isInputFocused: true
        ))
        XCTAssertFalse(unchanged.shouldActivateInitially(
            onAppSwitch: true, onInputFocus: true, isInputFocused: false
        ))
        XCTAssertTrue(unchanged.shouldActivateInitially(
            onAppSwitch: false, onInputFocus: true, isInputFocused: true
        ))

        let changed = IndicatorVM.ActivateEvent.appChanges(
            current: appKind(), prev: appKind(), inputSourceDidChange: true
        )
        XCTAssertTrue(changed.shouldActivateInitially(
            onAppSwitch: true, onInputFocus: false, isInputFocused: false
        ))
        XCTAssertFalse(changed.shouldActivateInitially(
            onAppSwitch: false, onInputFocus: false, isInputFocused: true
        ))
    }

    func testExplicitTriggersKeepWatchingFocusAfterImmediateHintCompletes() {
        let events: [IndicatorVM.ActivateEvent] = [
            .inputSourceChanges(InputSource.getCurrentInputSource(), .system),
            .longMouseDown,
            .showCurrentInputSource,
        ]

        for event in events {
            let focusedInputs = PassthroughSubject<Void, Never>()
            var showCount = 0
            var completed = false
            let subscription = IndicatorWindowController.focusTriggeredIndicatorPublisher(
                initialEvent: event.shouldActivateInitially(
                    onAppSwitch: false, onInputFocus: true, isInputFocused: false
                ) ? event : nil,
                inputSource: InputSource.getCurrentInputSource(),
                focusedInputs: focusedInputs.eraseToAnyPublisher(),
                show: { _ in
                    showCount += 1
                    return Just(()).eraseToAnyPublisher()
                }
            )
            .sink(receiveCompletion: { _ in completed = true }, receiveValue: { _ in })

            XCTAssertEqual(showCount, 1)
            XCTAssertFalse(completed)
            focusedInputs.send(())
            XCTAssertEqual(showCount, 2)
            XCTAssertFalse(completed)

            subscription.cancel()
            focusedInputs.send(())
            XCTAssertEqual(showCount, 2)
        }
    }

    func testStatusBadgesKeepWatchingFocusWithoutReplayingBadge() {
        let inputSource = InputSource.getCurrentInputSource()
        let events: [IndicatorVM.ActivateEvent] = [
            .capsLockChanges(true), .capsLockChanges(false),
            .functionKeyModeChanges(.functionKeys), .functionKeyModeChanges(.mediaKeys),
        ]

        for event in events {
            for completeBadgeBeforeFocus in [true, false] {
                XCTAssertEqual(IndicatorWindowController.activationMode(
                    event: event, focusedField: true
                ), .autoShow)

                let focusedInputs = PassthroughSubject<Void, Never>()
                let badge = PassthroughSubject<Void, Never>()
                var shown: [String] = []
                var completed = false
                var badgeCancelled = false
                let subscription = IndicatorWindowController.focusTriggeredIndicatorPublisher(
                    initialEvent: event,
                    inputSource: inputSource,
                    focusedInputs: focusedInputs.eraseToAnyPublisher()
                ) { shownEvent in
                    shown.append(shownEvent.description)
                    if case let .inputSourceChanges(source, reason) = shownEvent {
                        XCTAssertEqual(source.persistentIdentifier, inputSource.persistentIdentifier)
                        if case .noChanges = reason {} else {
                            XCTFail("Focusing a field must not report an input-source change")
                        }
                        return Just(()).eraseToAnyPublisher()
                    }
                    return badge
                        .handleEvents(receiveCancel: { badgeCancelled = true })
                        .eraseToAnyPublisher()
                }
                .sink(receiveCompletion: { _ in completed = true }, receiveValue: { _ in })

                XCTAssertEqual(shown, [event.description])
                if completeBadgeBeforeFocus {
                    badge.send(())
                    badge.send(completion: .finished)
                }
                XCTAssertFalse(completed)

                focusedInputs.send(())
                focusedInputs.send(())
                XCTAssertEqual(shown, [event.description, "inputSourceChanges", "inputSourceChanges"])
                XCTAssertEqual(badgeCancelled, !completeBadgeBeforeFocus)
                XCTAssertFalse(completed)

                subscription.cancel()
                focusedInputs.send(())
                XCTAssertEqual(shown.count, 3)
            }
        }
    }

    func testSuppressedInitialHintStillWatchesLaterFocus() {
        let focusedInputs = PassthroughSubject<Void, Never>()
        var showCount = 0
        let subscription = IndicatorWindowController.focusTriggeredIndicatorPublisher(
            initialEvent: nil,
            inputSource: InputSource.getCurrentInputSource(),
            focusedInputs: focusedInputs.eraseToAnyPublisher(),
            show: { _ in
                showCount += 1
                return Just(()).eraseToAnyPublisher()
            }
        )
        .sink { _ in }

        XCTAssertEqual(showCount, 0)
        focusedInputs.send(())
        XCTAssertEqual(showCount, 1)
        subscription.cancel()
    }

    private func withIndicatorController(
        inputSourceNotificationCenter: NotificationCenter = NotificationCenter(),
        _ body: (IndicatorWindowController) throws -> Void
    ) throws {
        let keys = [
            "isDetectSpotlightLikeApp", "isEnableAlwaysOnIndicator", "tryToDisplayIndicatorNearCursor",
            "isAlwaysDisplayIndicatorNearMouse", "indicatorPosition", "indicatorAnimationStyle",
            "isShowCapsLockStatus", "isKeepCapsLockIndicatorVisible", "indicatorCaretPosition", "indicatorCustomSize",
            "shortcutOwnerIDs",
        ]
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer { for key in keys { defaults.set(domain[key], forKey: key) } }

        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM(
            inputSourceNotificationCenter: inputSourceNotificationCenter
        )
        preferences.preferences.isEnhancedModeEnabled = true
        preferences.preferences.tryToDisplayIndicatorNearCursor = false
        preferences.preferences.isEnableAlwaysOnIndicator = true
        preferences.preferences.isAlwaysDisplayIndicatorNearMouse = false
        preferences.preferences.indicatorPosition = .nearMouse
        preferences.preferences.indicatorAnimationStyle = IndicatorAnimationStyle.none
        preferences.preferences.isShowCapsLockStatus = true
        preferences.preferences.isKeepCapsLockIndicatorVisible = true

        var environment = ApplicationVM.Environment.live(preferences)
        environment.frontmostApplication = { nil }
        environment.focusedApplication = { nil }
        environment.runningApplications = Just([]).eraseToAnyPublisher()
        let applications = ApplicationVM(preferencesVM: preferences, environment: environment)
        let sources = InputSourceVM(preferencesVM: preferences)
        let indicator = IndicatorVM(
            permissionsVM: preferences.permissionsVM, preferencesVM: preferences,
            applicationVM: applications, inputSourceVM: sources
        )
        let controller = IndicatorWindowController(
            permissionsVM: preferences.permissionsVM, preferencesVM: preferences,
            indicatorVM: indicator, applicationVM: applications, inputSourceVM: sources
        )
        defer {
            controller.close()
            controller.alwaysOnIndicator.close()
        }

        controller.cancelBag.cancel()
        try body(controller)
    }

    private func activationMode(
        inputSourceDidChange: Bool,
        focusedField: Bool = false
    ) -> IndicatorWindowController.ActivationMode {
        IndicatorWindowController.activationMode(
            event: .appChanges(current: appKind(), prev: appKind(), inputSourceDidChange: inputSourceDidChange),
            focusedField: focusedField
        )
    }

    private func state(
        source: String,
        host: String,
        reason: IndicatorVM.InputSourceChangeReason = .system
    ) -> IndicatorVM.State {
        .init(
            appKind: .browser(
                app: app,
                info: (
                    focusedElement: nil,
                    isFocusOnInputContainer: true,
                    url: URL(string: "https://\(host)/"),
                    rule: nil,
                    isFocusedOnAddressBar: false
                )
            ),
            inputSource: TestInputSource(source),
            inputSourceChangeReason: reason
        )
    }

    private func activationEvent(
        previous: IndicatorVM.State?,
        current: IndicatorVM.State,
        onAppSwitch: Bool = false,
        onInputFocus: Bool = false,
        onInputSourceChange: Bool = true,
        hideWhenSwitchAppWithForceKeyboard: Bool = false
    ) -> IndicatorVM.ActivateEvent {
        IndicatorVM.activationEvent(
            previous: previous,
            current: current,
            onAppSwitch: onAppSwitch,
            onInputFocus: onInputFocus,
            onInputSourceChange: onInputSourceChange,
            hideWhenSwitchAppWithForceKeyboard: hideWhenSwitchAppWithForceKeyboard
        )
    }

    private final class TestInputSource: InputSource {
        private let identifier: String

        init(_ identifier: String) {
            self.identifier = identifier
            super.init(tisInputSource: InputSource.getCurrentInputSource().tisInputSource)
        }

        override var persistentIdentifier: String { identifier }
        override var name: String { identifier }
    }
}
