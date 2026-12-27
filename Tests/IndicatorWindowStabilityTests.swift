import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Input_Source_Pro

final class IndicatorWindowSelectionTests: XCTestCase {
    private let document = WindowInfo(bounds: CGRect(x: 0, y: 6, width: 1506, height: 943), layer: 0, number: 1)
    private let overlay = WindowInfo(bounds: CGRect(x: 560, y: 40, width: 65, height: 40), layer: 25, number: 2)

    func testInputMethodOverlayCannotReplaceDocumentAnchor() {
        for windows in [[document], [overlay, document], [document, overlay], [document]] {
            XCTAssertEqual(WindowInfo.preferred(in: windows, focusedBounds: nil)?.number, document.number)
        }
    }

    func testFocusedDocumentWinsEvenWhenOverlayUsesNormalLayer() {
        let normalLayerOverlay = WindowInfo(bounds: overlay.bounds, layer: 0, number: 2)
        XCTAssertEqual(
            WindowInfo.preferred(in: [normalLayerOverlay, document], focusedBounds: document.bounds)?.number,
            document.number
        )
    }

    func testSwitchingBetweenDocumentWindowsChangesTheAnchor() {
        let second = WindowInfo(bounds: CGRect(x: 100, y: 100, width: 800, height: 600), layer: 0, number: 3)
        let windows = [overlay, document, second]
        for focused in [document, second, document] {
            XCTAssertEqual(WindowInfo.preferred(in: windows, focusedBounds: focused.bounds)?.number, focused.number)
        }
    }

    func testFocusedDialogCanAnchorAboveItsParentDocument() {
        let dialog = WindowInfo(bounds: CGRect(x: 300, y: 300, width: 400, height: 200), layer: 8, number: 3)
        XCTAssertEqual(
            WindowInfo.preferred(in: [overlay, dialog, document], focusedBounds: dialog.bounds)?.number,
            dialog.number
        )
    }

    func testStaleAccessibilityBoundsFallBackToFrontmostNormalWindow() {
        XCTAssertEqual(
            WindowInfo.preferred(in: [overlay, document], focusedBounds: CGRect(x: 99, y: 99, width: 400, height: 300))?.number,
            document.number
        )
    }

    func testFloatingOnlyAppsStillHaveAnAnchorAndEmptyListsDoNot() {
        XCTAssertEqual(WindowInfo.preferred(in: [overlay], focusedBounds: nil)?.number, overlay.number)
        XCTAssertNil(WindowInfo.preferred(in: [], focusedBounds: document.bounds))
    }

    @MainActor
    func testSwitchingAppsDoesNotWaitForACancelledWindowLookup() async {
        let started = expectation(description: "First app is still answering")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }

        let first = NSRunningApplication.getWindowInfoPublisher(processIdentifier: 1) { _, _ in
            started.fulfill()
            release.wait()
            return nil
        }.sink { _ in XCTFail("Cancelled lookup delivered a result") }
        await fulfillment(of: [started], timeout: 2)
        first.cancel()

        let displayed = expectation(description: "Second app supplies its window")
        let second = NSRunningApplication.getWindowInfoPublisher(processIdentifier: 2) { [document] _, _ in
            document
        }.sink { [document] window in
            XCTAssertEqual(window?.number, document.number)
            displayed.fulfill()
        }
        defer { second.cancel() }
        await fulfillment(of: [displayed], timeout: 2)
    }
}

@MainActor
final class IndicatorWindowLayoutTests: XCTestCase {
    func testPendingContentDoesNotResizeDisplayedLabelBeforePositionArrives() throws {
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        controller.prepare(config: config(title: "A"))
        controller.refresh(at: CGPoint(x: 600, y: 200))
        let originalView = controller.normalView
        let originalFrame = window.frame

        controller.prepare(config: config(title: "Pinyin – Simplified"))
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.normalView === originalView)
        XCTAssertEqual(window.frame, originalFrame)
        XCTAssertGreaterThan(try XCTUnwrap(controller.fittingSize).width, originalFrame.width)

        let size = try XCTUnwrap(controller.fittingSize)
        let inset = controller.glassWindowInset
        controller.refresh(at: CGPoint(x: originalFrame.maxX - inset - ceil(size.width), y: 200))
        window.displayIfNeeded()
        XCTAssertFalse(controller.normalView === originalView)
        XCTAssertEqual(window.frame.maxX, originalFrame.maxX, accuracy: 1)
        XCTAssertEqual(window.frame.minY + inset, 200, accuracy: 1)
        XCTAssertEqual(window.frame.width, ceil(size.width) + 2 * inset, accuracy: 1)
    }

    func testRapidSupersedingContentKeepsVisibleTopRightCornerAtZeroSpacing() throws {
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)

        for title in ["A", "Pinyin – Simplified", "US", "Pinyin – Simplified", "A"] {
            controller.prepare(config: config(title: "Superseded update"))
            let superseded = controller.nextNormalView
            controller.prepare(config: config(title: title))
            let expected = controller.nextNormalView
            let size = try XCTUnwrap(controller.fittingSize)
            controller.refresh(at: CGPoint(x: 800 - ceil(size.width), y: 600 - ceil(size.height)))
            controller.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            XCTAssertTrue(controller.normalView === expected)
            XCTAssertFalse(controller.normalView === superseded)
            let indicator = try XCTUnwrap(controller.normalView)
            let visibleFrame = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
            XCTAssertEqual(visibleFrame.maxX, 800, accuracy: 1)
            XCTAssertEqual(visibleFrame.maxY, 600, accuracy: 1)
            XCTAssertTrue(window.frame.contains(visibleFrame))
        }
    }

    func testCapsLockResizingKeepsAlwaysOnIndicatorAtCaret() throws {
        let controller = AlwaysOnIndicatorWindowController()
        defer { controller.close() }
        controller.position = CGPoint(x: 585, y: 114)
        let window = try XCTUnwrap(controller.window)
        var config = config(title: "")
        config.badge = nil
        for capsLock in [false, true, false, true, false] {
            config.showsCapsLock = capsLock
            controller.update(config: config)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let indicator = try XCTUnwrap(controller.indicatorView)
            let visible = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
            XCTAssertEqual(visible.midX, 585)
            XCTAssertEqual(visible.minY, 114)
            XCTAssertTrue(window.frame.contains(visible))
            if #available(macOS 26.0, *), capsLock {
                XCTAssertEqual(window.frame.width, 24 + 2 * 4, accuracy: 1)
            } else {
                XCTAssertEqual(window.frame.width, capsLock ? 22 : 8, accuracy: 1)
            }
        }
    }

    func testCompactCapsLockStaysOnScreenAtBothCaretEdges() throws {
        let independent = AlwaysOnIndicatorWindowController()
        let pinned = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = pinned
        defer {
            independent.close()
            panel.close()
        }
        let screen = try XCTUnwrap(NSScreen.screens.max { $0.frame.maxX < $1.frame.maxX })
        var configuration = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(), kind: .title, size: .large,
            bgColor: .black, textColor: .white, showsCapsLock: true
        )

        for (customSize, distance): (CGFloat?, CGFloat) in [(nil, 16), (44, 4), (43.25, 0), (43.75, 0), (44, 24)] {
            configuration.customSize = customSize
            independent.update(config: configuration)
            pinned.prepare(config: configuration)
            for x in [screen.frame.minX + distance, screen.frame.maxX - distance] {
                let point = CGPoint(x: x, y: floor(screen.frame.midY))
                independent.position = point
                pinned.refresh(at: point, displayMode: .alwaysOn)

                for view in [try XCTUnwrap(independent.indicatorView), try XCTUnwrap(pinned.alwaysOnView)] {
                    let window = try XCTUnwrap(view.window)
                    let visible = window.convertToScreen(view.convert(view.bounds, to: nil))
                    XCTAssertTrue(screen.frame.contains(visible), "\(visible) at \(point)")
                    XCTAssertTrue(window.frame.contains(visible))
                    XCTAssertEqual(visible.minY, point.y)
                    let margin = min(visible.minX - screen.frame.minX, screen.frame.maxX - visible.maxX)
                    XCTAssertEqual(margin, max(0, distance - visible.width / 2), accuracy: 1 / screen.backingScaleFactor)
                }
            }
        }
    }

    func testFractionalCapsLockFitsAboveCaretAtTopOfScreen() throws {
        let independent = AlwaysOnIndicatorWindowController()
        let pinned = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = pinned
        defer {
            independent.close()
            panel.close()
        }
        let screen = try XCTUnwrap(NSScreen.screens.max { $0.frame.maxY < $1.frame.maxY })
        let frame = screen.frame
        func placement(height: CGFloat) throws -> CGPoint {
            let caret = CursorRectInfo(
                rect: CGRect(x: frame.midX, y: frame.maxY - height - 6 - 20, width: 2, height: 20),
                kind: .caret
            )
            let point = try XCTUnwrap(caret.indicatorPoint(
                on: [frame], caretPosition: .above, indicatorHeight: height
            ))
            XCTAssertEqual(point.y + height, frame.maxY)
            return point
        }

        for customSize: CGFloat in [14.25, 43.25] {
            let configuration = IndicatorViewConfig(
                inputSource: InputSource.getCurrentInputSource(), kind: .title, size: .large,
                bgColor: .black, textColor: .white, showsCapsLock: true, customSize: customSize
            )
            independent.update(config: configuration)
            pinned.prepare(config: configuration)
            let independentPoint = try placement(height: XCTUnwrap(independent.indicatorHeight))
            let pinnedPoint = try placement(height: XCTUnwrap(pinned.alwaysOnIndicatorHeight))
            independent.position = independentPoint
            pinned.refresh(at: pinnedPoint, displayMode: .alwaysOn)

            for (mode, view, point) in [
                ("independent", independent.indicatorView, independentPoint),
                ("pinned", pinned.alwaysOnView, pinnedPoint),
            ] {
                let indicator = try XCTUnwrap(view)
                let window = try XCTUnwrap(indicator.window)
                let visible = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
                XCTAssertTrue(frame.contains(visible), "\(mode) size \(customSize), \(visible) at \(point) on \(frame)")
                XCTAssertTrue(window.frame.contains(visible))
                XCTAssertEqual(visible.minY, point.y, accuracy: 1 / screen.backingScaleFactor)
            }
        }
    }

    func testCaretAppearanceIsAppliedBeforeWindowIsDisplayedAtNewPosition() {
        let controller = IndicatorViewController()
        let window = PresentationObservingPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        var config = config(title: "")
        config.badge = nil
        controller.prepare(config: config)
        controller.refresh(at: CGPoint(x: 600, y: 200))

        var displays = 0
        window.onDisplay = {
            displays += 1
            XCTAssertEqual(controller.normalView?.alphaValue, 0)
            XCTAssertEqual(controller.alwaysOnView?.alphaValue, 1)
        }
        let inset = controller.glassWindowInset
        controller.refresh(at: CGPoint(x: 200, y: 300), displayMode: .alwaysOn)
        XCTAssertGreaterThan(displays, 0)
        XCTAssertEqual(window.frame.minX + inset + (controller.alwaysOnView?.fittingSize.width ?? 0) / 2, 200)
        XCTAssertEqual(window.frame.minY + inset, 300)

        // A content refresh while pinned must not reintroduce the full label.
        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh(at: CGPoint(x: 220, y: 300), displayMode: .alwaysOn)
        XCTAssertEqual(controller.normalView?.alphaValue, 0)
        XCTAssertEqual(window.frame.minX + inset + (controller.alwaysOnView?.fittingSize.width ?? 0) / 2, 220)

        window.onDisplay = {
            XCTAssertEqual(controller.normalView?.alphaValue, 1)
            XCTAssertEqual(controller.alwaysOnView?.alphaValue, 0)
        }
        controller.refresh(at: CGPoint(x: 600, y: 200), displayMode: .normal)
        XCTAssertEqual(window.frame.origin, CGPoint(x: 600 - inset, y: 200 - inset))
    }

    func testPinnedAppearanceSurvivesContentRefreshAndBadgeExpiry() {
        let controller = IndicatorViewController()
        var config = config(title: "")
        config.badge = nil
        controller.prepare(config: config)
        controller.showAlwaysOnView()

        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh()
        XCTAssertEqual(controller.normalView?.alphaValue, 0)
        XCTAssertEqual(controller.alwaysOnView?.alphaValue, 1)

        config.badge = .init(glyph: .symbol("globe"), title: "Function Keys")
        controller.prepare(config: config)
        controller.refresh()
        XCTAssertEqual(controller.normalView?.alphaValue, 1)
        XCTAssertEqual(controller.alwaysOnView?.alphaValue, 0)

        config.badge = nil
        controller.prepare(config: config)
        controller.refresh()
        XCTAssertEqual(controller.normalView?.alphaValue, 0)
        XCTAssertEqual(controller.alwaysOnView?.alphaValue, 1)
    }

    func testPinnedIndicatorAlignsCompactContentInsteadOfHiddenLabelToPixels() throws {
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        XCTAssertFalse(NSScreen.screens.isEmpty)

        for screen in NSScreen.screens {
            let point = CGPoint(x: screen.frame.midX + 0.37, y: screen.frame.midY + 0.19)
            for capsLock in [false, true, false] {
                var configuration = config(title: "")
                configuration.badge = nil
                configuration.showsCapsLock = capsLock
                controller.prepare(config: configuration)
                controller.refresh(at: point, displayMode: .alwaysOn)
                let indicator = try XCTUnwrap(controller.alwaysOnView)
                let frame = window.frame
                let visibleFrame = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
                let pixels = screen.convertRectToBacking(visibleFrame)
                XCTAssertEqual(pixels.minX, pixels.minX.rounded(), accuracy: 0.001)
                XCTAssertEqual(pixels.minY, pixels.minY.rounded(), accuracy: 0.001)
                XCTAssertEqual(visibleFrame.midX, point.x, accuracy: 0.5 / screen.backingScaleFactor + 0.001)
                XCTAssertEqual(visibleFrame.minY, point.y, accuracy: 0.5 / screen.backingScaleFactor + 0.001)
                XCTAssertTrue(frame.contains(visibleFrame))

                controller.refresh(at: point, displayMode: .alwaysOn)
                let repeatedFrame = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
                XCTAssertEqual(repeatedFrame, visibleFrame)
            }
        }
    }

    func testPixelAlignedContentFitsWholePointWindowsOnBothSidesOfScreenOrigin() {
        for scale: CGFloat in [1, 2] {
            for origin in [CGPoint(x: 100.5, y: 200.5), CGPoint(x: -500.5, y: -100.5)] {
                for width: CGFloat in [8, 22] {
                    let pixelOrigin = CGPoint(
                        x: (origin.x * scale).rounded() / scale,
                        y: (origin.y * scale).rounded() / scale
                    )
                    let size = CGSize(width: width, height: 8)
                    let layout = PixelAlignedWindowLayout(origin: pixelOrigin, size: size)
                    XCTAssertEqual(layout.frame.minX, floor(layout.frame.minX))
                    XCTAssertEqual(layout.frame.minY, floor(layout.frame.minY))
                    let content = CGRect(origin: CGPoint(
                        x: layout.frame.minX + layout.contentOffset.x,
                        y: layout.frame.minY + layout.contentOffset.y
                    ), size: size)
                    XCTAssertEqual(content.origin, pixelOrigin)
                    XCTAssertTrue(layout.frame.contains(content))
                }
            }
        }
    }

    func testPreviewRestoresCapsLockWhenMergeReverses() async throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        let controller = IndicatorViewController(layout: .preview)
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        var config = config(title: "")
        config.badge = nil
        config.capsLockGlassStyle = .separated
        config.opacity = 0.6
        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh()
        panel.window?.setContentSize(try XCTUnwrap(controller.fittingSize))
        controller.view.layoutSubtreeIfNeeded()

        config.showsCapsLock = false
        controller.prepare(config: config)
        controller.refresh()
        try await Task.sleep(nanoseconds: 40_000_000)
        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh()
        try await Task.sleep(nanoseconds: 500_000_000)
        controller.view.layoutSubtreeIfNeeded()

        let group = try XCTUnwrap(controller.normalView as? LiquidGlassIndicatorGroupView)
        let pill = try XCTUnwrap(group.capsLockPill as? NSGlassEffectView)
        XCTAssertFalse(pill.isHidden)
        if group.userInterfaceLayoutDirection == .rightToLeft {
            XCTAssertLessThan(pill.frame.maxX, group.mainPill.frame.minX)
        } else {
            XCTAssertGreaterThan(pill.frame.minX, group.mainPill.frame.maxX)
        }
        XCTAssertEqual(try XCTUnwrap(pill.contentView).alphaValue, 0.6, accuracy: 0.01)
        XCTAssertEqual(group.glassContainer.spacing, 0)
    }

    func testVisibleCapsLockMergeImmediatelyFollowsMovedAnchor() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        for destination in [CGPoint(x: 600, y: 300), CGPoint(x: 200, y: 200)] {
            try withVisibleCapsLockTurningOff { controller, window, size in
                controller.refresh(at: destination)
                let indicator = try XCTUnwrap(controller.normalView)
                let frame = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
                XCTAssertEqual(frame.origin, destination)
                XCTAssertEqual(frame.width, size.width, accuracy: 1)
            }
        }
    }

    func testVisibleCapsLockMergesAtUnchangedLeftCenterAndRightAnchors() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        for alignment: CGFloat in [0, 0.5, 1] {
            try withVisibleCapsLockTurningOff { controller, window, size in
                let originalFrame = window.frame
                let finalWidth = ceil(size.width) + 2 * controller.glassWindowInset
                let shift = (originalFrame.width - finalWidth) * alignment
                controller.refresh(at: CGPoint(x: 600 + shift, y: 200))
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    XCTAssertEqual(window.frame.width, finalWidth)
                } else {
                    XCTAssertEqual(window.frame, originalFrame)
                }
            }
        }
    }

    private func withVisibleCapsLockTurningOff(
        _ check: (IndicatorViewController, NSWindow, CGSize) throws -> Void
    ) throws {
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        var config = config(title: "")
        config.badge = nil
        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh(at: CGPoint(x: 600, y: 200))
        window.alphaValue = 0
        panel.active()
        XCTAssertTrue(window.isVisible)

        config.showsCapsLock = false
        controller.prepare(config: config)
        let size = try XCTUnwrap(controller.fittingSize)
        XCTAssertLessThan(ceil(size.width) + 2 * controller.glassWindowInset, window.frame.width)
        try check(controller, window, size)
    }

    func testAnimationNoneImmediatelyShowsAndHidesFloatingCapsLock() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = arguments
        overrides[UpdateChannelSettings.preferenceKey] = false
        overrides["indicatorAnimationStyle"] = try JSONEncoder().encode(IndicatorAnimationStyle.none)
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        XCTAssertEqual(preferences.preferences.indicatorAnimationStyle, IndicatorAnimationStyle.none)

        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        let point = CGPoint(x: 600, y: 200)
        var config = preferences.indicatorConfig(for: InputSource.getCurrentInputSource())
        config.capsLockGlassStyle = .separated
        controller.prepare(config: config)
        controller.refresh(at: point)
        let initialFrame = window.frame
        window.alphaValue = 0
        panel.active()
        XCTAssertTrue(window.isVisible)

        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh(at: point)
        let group = try XCTUnwrap(controller.normalView as? LiquidGlassIndicatorGroupView)
        XCTAssertEqual(group.glassContainer.spacing, 0)
        XCTAssertGreaterThan(window.frame.width, initialFrame.width)

        config.showsCapsLock = false
        controller.prepare(config: config)
        controller.refresh(at: point)
        XCTAssertEqual(window.frame, initialFrame)
    }

    func testCapsLockMergeAlignsFinalContentAtLatestTopRightCorner() async throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        var config = config(title: "")
        config.badge = nil
        config.showsCapsLock = true
        controller.prepare(config: config)
        let initialSize = try XCTUnwrap(controller.fittingSize)
        controller.refresh(at: CGPoint(x: 800 - ceil(initialSize.width), y: 600 - ceil(initialSize.height)))
        window.alphaValue = 0
        panel.active()

        config.showsCapsLock = false
        controller.prepare(config: config)
        let size = try XCTUnwrap(controller.fittingSize)
        XCTAssertLessThan(size.width, initialSize.width)
        controller.refresh(at: CGPoint(x: 800 - ceil(size.width), y: 600 - ceil(size.height)))
        controller.moveOrigin(to: CGPoint(x: 750 - ceil(size.width), y: 550 - ceil(size.height)))
        XCTAssertEqual(window.frame.minY + controller.glassWindowInset, 550 - ceil(size.height), accuracy: 1)
        try await Task.sleep(nanoseconds: 500_000_000)
        controller.view.layoutSubtreeIfNeeded()

        let indicator = try XCTUnwrap(controller.normalView)
        let visibleFrame = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
        XCTAssertLessThan(visibleFrame.width, initialSize.width)
        XCTAssertEqual(visibleFrame.maxX, 750, accuracy: 1)
        XCTAssertEqual(visibleFrame.maxY, 550, accuracy: 1)
        XCTAssertEqual(window.frame.width, ceil(visibleFrame.width) + 2 * controller.glassWindowInset, accuracy: 1)
    }

    func testReopeningAfterCapsLockTurnsOffDoesNotShowPreviousLocation() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        let controller = IndicatorViewController()
        let panel = FloatWindowController()
        panel.contentViewController = controller
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        var config = config(title: "")
        config.badge = nil
        config.showsCapsLock = true
        controller.prepare(config: config)
        controller.refresh(at: CGPoint(x: 600, y: 200))

        config.showsCapsLock = false
        controller.prepare(config: config)
        controller.refresh(at: CGPoint(x: 400, y: 300))
        let indicator = try XCTUnwrap(controller.normalView)
        let frame = window.convertToScreen(indicator.convert(indicator.bounds, to: nil))
        XCTAssertEqual(frame.origin, CGPoint(x: 400, y: 300))
        XCTAssertEqual(frame.width, try XCTUnwrap(controller.fittingSize).width, accuracy: 1)
    }

    private func config(title: String) -> IndicatorViewConfig {
        IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(), kind: .title, size: .medium,
            bgColor: .black, textColor: .white,
            badge: .init(glyph: .symbol("globe"), title: title)
        )
    }
}

@MainActor
private final class PresentationObservingPanel: NSPanel {
    var onDisplay: (() -> Void)?

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        if flag { onDisplay?() }
        super.setFrame(frameRect, display: flag)
    }
}

@MainActor
final class IndicatorPreviewLayoutTests: XCTestCase {
    func testAppearancePreviewIsCenteredAndFitsItsContent() throws {
        for size in IndicatorSize.allCases {
            for kind: IndicatorKind in [.icon, .title, .iconAndTitle] {
                let hostingView = NSHostingView(rootView: ItemSection {
                    DumpIndicatorView(config: config(kind: kind, size: size))
                })
                hostingView.frame = CGRect(x: 0, y: 0, width: 500, height: 100)
                hostingView.layoutSubtreeIfNeeded()

                let preview = try XCTUnwrap(previews(in: hostingView).first)
                let content = try XCTUnwrap(preview.subviews.first)
                let frame = content.convert(content.bounds, to: hostingView)
                XCTAssertEqual(frame.midX, hostingView.bounds.midX, accuracy: 1)
                XCTAssertEqual(frame.midY, hostingView.bounds.midY, accuracy: 1)
                XCTAssertGreaterThanOrEqual(preview.bounds.height, content.fittingSize.height)
                XCTAssertTrue(hostingView.bounds.contains(frame))
            }
        }
    }

    func testColorSchemeGridReservesHeightAndCentersEachPreview() throws {
        for size in IndicatorSize.allCases {
            let hostingView = NSHostingView(rootView:
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())]) {
                    DumpIndicatorView(config: config(kind: .alwaysOn, size: size))
                    DumpIndicatorView(config: config(kind: .iconAndTitle, size: size))
                    Text("Always-On Indicator")
                    Text("Tooltip")
                }
                .padding(16)
            )
            hostingView.frame = CGRect(x: 0, y: 0, width: 500, height: hostingView.fittingSize.height)
            hostingView.layoutSubtreeIfNeeded()

            let previews = previews(in: hostingView)
            XCTAssertEqual(previews.count, 2)
            for preview in previews {
                let content = try XCTUnwrap(preview.subviews.first)
                let frame = content.convert(content.bounds, to: hostingView)
                let columnCenter: CGFloat = frame.midX < 250 ? 131 : 369
                XCTAssertEqual(frame.midX, columnCenter, accuracy: 1)
                XCTAssertGreaterThanOrEqual(preview.bounds.height, content.fittingSize.height)
                XCTAssertTrue(hostingView.bounds.contains(frame))
            }
        }
    }

    func testPositionPreviewFitsAtEveryAlignment() throws {
        for alignment in IndicatorPosition.Alignment.allCases {
            let hostingView = NSHostingView(rootView:
                IndicatorAlignmentView(alignment: alignment) {
                    DumpIndicatorView(config: config(kind: .iconAndTitle, size: .large))
                        .padding(12)
                }
            )
            hostingView.frame = CGRect(x: 0, y: 0, width: 500, height: 230)
            hostingView.layoutSubtreeIfNeeded()

            let preview = try XCTUnwrap(previews(in: hostingView).first)
            let content = try XCTUnwrap(preview.subviews.first)
            let frame = content.convert(content.bounds, to: hostingView)
            XCTAssertTrue(hostingView.bounds.insetBy(dx: 11, dy: 11).contains(frame), "\(alignment)")
            XCTAssertEqual(preview.bounds.width, content.fittingSize.width, accuracy: 1)
            XCTAssertEqual(preview.bounds.height, content.fittingSize.height, accuracy: 1)
            if alignment == .center {
                XCTAssertEqual(frame.midX, hostingView.bounds.midX, accuracy: 1)
                XCTAssertEqual(frame.midY, hostingView.bounds.midY, accuracy: 1)
            }
        }
    }

    func testPositionEditorMatchesScreenCoordinatesInBothLayoutDirections() throws {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        var overrides = arguments
        overrides[UpdateChannelSettings.preferenceKey] = false
        overrides["indicatorPosition"] = try JSONEncoder().encode(IndicatorPosition.screenCorner)
        let spacingRatio = 0.05
        overrides["indicatorCustomSpacing"] = spacingRatio
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        let editor = positionEditor(preferences: try ApplicationVMTerminalTests.inMemoryPreferencesVM())

        let anchors: [(IndicatorPosition.Alignment, CGFloat, CGFloat)] = [
            (.topLeft, 0, 0), (.topCenter, 0.5, 0), (.topRight, 1, 0),
            (.centerLeft, 0, 0.5), (.center, 0.5, 0.5), (.centerRight, 1, 0.5),
            (.bottomLeft, 0, 1), (.bottomCenter, 0.5, 1), (.bottomRight, 1, 1),
        ]
        for (alignment, x, y) in anchors {
            overrides["indicatorPositionAlignment"] = try JSONEncoder().encode(alignment)
            defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
            for direction: LayoutDirection in [.leftToRight, .rightToLeft] {
                let host = NSHostingView(rootView: editor.environment(\.layoutDirection, direction))
                host.frame = CGRect(x: 0, y: 0, width: 500, height: 230)
                host.layoutSubtreeIfNeeded()

                let preview = try XCTUnwrap(previews(in: host).first)
                let frame = preview.convert(preview.bounds, to: host)
                let inset = host.bounds.height * spacingRatio
                let area = host.bounds.insetBy(dx: inset, dy: inset)
                XCTAssertEqual(frame.minX, area.minX + x * (area.width - frame.width), accuracy: 1, "\(alignment) \(direction)")
                XCTAssertEqual(frame.minY, area.minY + y * (area.height - frame.height), accuracy: 1, "\(alignment) \(direction)")
            }
        }
    }

    func testWindowCornerTipsSelectTheirOwnAlignmentAtMaximumSpacing() throws {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        let key = "indicatorPositionAlignment"
        let saved = defaults.persistentDomain(forName: try XCTUnwrap(Bundle.main.bundleIdentifier))?[key]
        defer {
            defaults.set(saved, forKey: key)
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        var overrides = arguments
        overrides[UpdateChannelSettings.preferenceKey] = false
        overrides["indicatorPosition"] = try JSONEncoder().encode(IndicatorPosition.windowCorner)
        overrides["indicatorCustomSpacing"] = 0.21
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let editor = positionEditor(preferences: preferences)
        let targets: [(CGPoint, IndicatorPosition.Alignment)] = [
            (CGPoint(x: 64, y: 83), .topLeft),
            (CGPoint(x: 436, y: 147), .bottomRight),
            (CGPoint(x: 64, y: 115), .centerLeft),
        ]
        for (point, alignment) in targets {
            preferences.preferences.indicatorPositionAlignment = .topCenter
            let host = NSHostingView(rootView: editor.environment(\.layoutDirection, .leftToRight))
            let panel = NSPanel(
                contentRect: CGRect(x: 0, y: 0, width: 500, height: 230),
                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false
            )
            defer { panel.close() }
            panel.contentView = host
            panel.alphaValue = 0
            panel.orderBack(nil)
            panel.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()

            let preview = try XCTUnwrap(previews(in: host).first)
            let window = host.bounds.insetBy(dx: 20, dy: 20)
            let expectedTop = window.minY + window.height * 0.21
            XCTAssertEqual(preview.convert(preview.bounds, to: host).minY, expectedTop, accuracy: 1)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: host.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(event)
            }
            XCTAssertEqual(preferences.preferences.indicatorPositionAlignment, alignment, "\(point)")
        }
    }

    private func positionEditor(preferences: PreferencesVM) -> some View {
        let defaults = UserDefaults.standard
        let key = "shortcutOwnerIDs"
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0)?[key] }
        addTeardownBlock { defaults.set(saved, forKey: key) }

        let application = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { nil }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) }, terminalPanelFocus: .live
        ))
        let indicator = IndicatorVM(
            permissionsVM: preferences.permissionsVM, preferencesVM: preferences,
            applicationVM: application, inputSourceVM: InputSourceVM(preferencesVM: preferences)
        )
        return IndicatorPositionEditor().environmentObject(preferences).environmentObject(indicator)
    }

    private func previews(in view: NSView) -> [NSViewHoverable] {
        if let preview = view as? NSViewHoverable { return [preview] }
        return view.subviews.flatMap { previews(in: $0) }
    }

    private func config(kind: IndicatorKind, size: IndicatorSize) -> IndicatorViewConfig {
        IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(), kind: kind, size: size,
            bgColor: .black, textColor: .white,
            badge: .init(glyph: .symbol("globe"), title: "Pinyin – Simplified")
        )
    }
}
