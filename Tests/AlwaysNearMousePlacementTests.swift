import AppKit
import Combine
import XCTest
@testable import Input_Source_Pro

/// Verifies how the always-near-mouse mode decides where the indicator goes:
/// hidden while a caret scrolls, pinned to the text caret when one is found, and
/// following the mouse otherwise.
@MainActor
final class AlwaysNearMousePlacementTests: XCTestCase {
    private typealias Placement = IndicatorWindowController.AlwaysNearMouse.Placement

    private let point = CGPoint(x: 10, y: 20)
    private let dotLayout = IndicatorPosition.CaretLayout(position: .below, height: 8)
    private let labelLayout = IndicatorPosition.CaretLayout(position: .below, height: 36)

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
            let subscription = IndicatorWindowController.caretPlacementPublisher(
                isScrolling: scrolling.eraseToAnyPublisher(),
                layouts: Just(dotLayout).eraseToAnyPublisher()
            ) { _ in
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
            let subscription = IndicatorWindowController.caretPlacementPublisher(
                isScrolling: scrolling.eraseToAnyPublisher(),
                layouts: Just(dotLayout).eraseToAnyPublisher()
            ) { _ in
                queryCount += 1
                return position.eraseToAnyPublisher()
            }
            .sink { placements.append($0) }

            scrolling.send(false)
            position.send((kind, point))
            scrolling.send(true)
            XCTAssertEqual(placements, [.caret(point), .hidden])
            XCTAssertEqual(queryCount, 1)

            // A query cancelled by scrolling cannot restore a stale caret.
            position.send((kind, CGPoint(x: 30, y: 40)))
            scrolling.send(true)
            XCTAssertEqual(placements, [.caret(point), .hidden])

            scrolling.send(false)
            XCTAssertEqual(queryCount, 2)
            let movedPoint = CGPoint(x: 50, y: 60)
            position.send((kind, movedPoint))
            XCTAssertEqual(placements, [.caret(point), .hidden, .caret(movedPoint)])

            // Losing text focus must also clear the remembered caret placement.
            scrolling.send(false)
            position.send(nil)
            scrolling.send(true)
            XCTAssertEqual(placements, [.caret(point), .hidden, .caret(movedPoint), .mouse])
            subscription.cancel()
        }
    }

    func testScrollingBeforeFirstCaretResultKeepsMouseFallback() {
        let scrolling = PassthroughSubject<Bool, Never>()
        let position = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            isScrolling: scrolling.eraseToAnyPublisher(),
            layouts: Just(dotLayout).eraseToAnyPublisher(),
            getPosition: { _ in position.eraseToAnyPublisher() }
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

    func testPinnedLabelWaitsForItsOwnBelowCaretPosition() {
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let dot = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        let label = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var placements: [Placement] = []
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            isScrolling: Just(false).eraseToAnyPublisher(),
            layouts: layouts.eraseToAnyPublisher()
        ) { layout in
            (layout.height == 8 ? dot : label).eraseToAnyPublisher()
        }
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

    func testScrollingCancelsPendingExpansionAndResumesWithLatestLayout() {
        let scrolling = CurrentValueSubject<Bool, Never>(false)
        let layouts = CurrentValueSubject<IndicatorPosition.CaretLayout, Never>(dotLayout)
        let label = PassthroughSubject<PreferencesVM.IndicatorPositionInfo?, Never>()
        var queries: [IndicatorPosition.CaretLayout] = []
        var placements: [Placement] = []
        let subscription = IndicatorWindowController.caretPlacementPublisher(
            isScrolling: scrolling.eraseToAnyPublisher(),
            layouts: layouts.eraseToAnyPublisher()
        ) { [point] layout in
            queries.append(layout)
            if layout.height == 8 { return Just((.inputCursor, point)).eraseToAnyPublisher() }
            return label.eraseToAnyPublisher()
        }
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
