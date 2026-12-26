import AppKit
import Carbon
import Combine
import KeyboardShortcuts
import SwiftUI
import XCTest
@testable import Input_Source_Pro

@MainActor
final class IndicatorLiquidGlassTests: XCTestCase {
    func testFloatingIndicatorUsesGlassEffectViewOnMacOS26() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(),
            kind: .title,
            size: .medium,
            bgColor: .black,
            textColor: .white,
            badge: .init(glyph: .text("A"), title: "ABC")
        )

        let view = try XCTUnwrap(config.render())
        let glassView = try XCTUnwrap(view as? NSGlassEffectView)
        XCTAssertNotNil(glassView.contentView)
        XCTAssertGreaterThan(glassView.fittingSize.width, 0)
        XCTAssertGreaterThan(glassView.fittingSize.height, 0)
    }

    func testIconAndTitleUsesConcentricCornerRadiusOnMacOS26() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(),
            kind: .iconAndTitle,
            size: .medium,
            bgColor: .black,
            textColor: .white
        )

        let view = try XCTUnwrap(config.render())
        let glassView = try XCTUnwrap(view as? NSGlassEffectView)
        XCTAssertEqual(glassView.cornerRadius, 10.5, accuracy: 0.01)
    }

    func testIconOnlyRendersCapsuleWhenSystemLabelExists() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let inputSource = InputSource.getCurrentInputSource()
        let compactConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassCornerRoundness: 0.0
        )
        let defaultConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassCornerRoundness: 0.5
        )
        let capsuleConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassCornerRoundness: 1.0
        )

        let compactGlass = try XCTUnwrap(compactConfig.render() as? NSGlassEffectView)
        let defaultGlass = try XCTUnwrap(defaultConfig.render() as? NSGlassEffectView)
        let capsuleGlass = try XCTUnwrap(capsuleConfig.render() as? NSGlassEffectView)

        XCTAssertLessThan(compactGlass.cornerRadius, defaultGlass.cornerRadius)
        XCTAssertLessThan(defaultGlass.cornerRadius, capsuleGlass.cornerRadius)
        if inputSource.getSystemLabelName() != nil {
            XCTAssertEqual(compactGlass.cornerRadius, 5.5, accuracy: 0.01)
            XCTAssertEqual(defaultGlass.cornerRadius, 8.5, accuracy: 0.01)
            XCTAssertEqual(capsuleGlass.cornerRadius, 12.0, accuracy: 0.01)
            XCTAssertEqual(capsuleGlass.fittingSize.height, 24, accuracy: 0.5)
        } else {
            XCTAssertGreaterThan(capsuleGlass.fittingSize.width, 0)
        }
    }

    func testIconOnlyDistinguishesKeyboardVariants() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let installed = TISCreateInputSourceList(nil, true).takeRetainedValue() as NSArray
        let sources = try XCTUnwrap(installed as? [TISInputSource])
        let layouts = [
            ["Dvorak", "DVORAK-QWERTYCMD", "Dvorak-Left", "Dvorak-Right"],
            ["Canadian", "Canadian-CSA"],
            ["French", "French-numerical"],
            ["SwissGerman", "SwissFrench"],
            ["Turkish-Standard", "Turkish-QWERTY-PC"],
            ["Serbian", "Serbian-Latin"],
            ["Devanagari", "Devanagari-QWERTY"],
        ]
        let vietnamese = ["Telex", "VNI", "VIQR", "SimpleTelex"].map { "com.apple.inputmethod.VietnameseIM.Vietnamese" + $0 }
        let families = layouts.map { $0.map { "com.apple.keylayout." + $0 } } + [vietnamese]
        for family in families {
            var glyphs = Set<Data>()
            for id in family {
                let source = try XCTUnwrap(sources.first { $0.id == id }, id)
                let config = IndicatorViewConfig(
                    inputSource: InputSource(tisInputSource: source), kind: .icon, size: .medium,
                    bgColor: .black, textColor: .white
                )
                let glass = try XCTUnwrap(config.render() as? NSGlassEffectView)
                glass.setFrameSize(glass.fittingSize)
                glass.layoutSubtreeIfNeeded()
                let content = try XCTUnwrap(glass.contentView)
                let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let glyph = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                XCTAssertTrue(glyphs.insert(glyph).inserted, "Duplicate icon for \(id)")
            }
        }
    }

    func testAlwaysOnDotRemainsCompactWithoutCapsLock() throws {
        let config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(),
            kind: .alwaysOn,
            size: .medium,
            bgColor: .black,
            textColor: .white,
            showsCapsLock: false
        )

        let view = try XCTUnwrap(config.renderAlwaysOn())
        XCTAssertEqual(view.fittingSize.width, 8, accuracy: 0.5)
        XCTAssertEqual(view.fittingSize.height, 8, accuracy: 0.5)
    }

    func testExtremeCustomSizeClampsWithoutNegativeMetrics() throws {
        let config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(),
            kind: .iconAndTitle,
            size: .medium,
            bgColor: .black,
            textColor: .white,
            customSize: 1.0,
            opacity: 0.01
        )

        let view = try XCTUnwrap(config.render())
        XCTAssertGreaterThan(view.fittingSize.width, 0)
        XCTAssertGreaterThan(view.fittingSize.height, 0)
        if #available(macOS 26.0, *), let glassView = view as? NSGlassEffectView {
            XCTAssertEqual(glassView.alphaValue, 1.0, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(glassView.contentView).alphaValue, 0.1, accuracy: 0.001)
        } else {
            XCTAssertEqual(view.alphaValue, 0.1, accuracy: 0.001)
        }
    }

    func testLeavingSliderBadgeUneditedPreservesFractionalValue() throws {
        XCTAssertEqual(try sliderBadgeCommits(value: 31.5, range: 14 ... 44, unit: ""), [])
    }

    func testSliderBadgeCommitsOnlyNumericChanges() throws {
        let sameSize = 24.0.formatted(.number.precision(.fractionLength(1)))
        XCTAssertEqual(try sliderBadgeCommits(value: 24, range: 14 ... 44, unit: "", draft: sameSize), [])
        XCTAssertEqual(try sliderBadgeCommits(value: 5, range: 0 ... 21, unit: "%", draft: "5%"), [])
        XCTAssertEqual(try sliderBadgeCommits(value: 5, range: 0 ... 21, unit: "%", draft: "\(8.5.formatted())%"), [8.5])
    }

    private func sliderBadgeCommits(
        value: Double, range: ClosedRange<Double>, unit: String, draft: String? = nil
    ) throws -> [Double] {
        var commits = [Double]()
        let badge = EditableSliderValueBadge(
            value: value, range: range, unit: unit, accessibilityLabelText: "Value"
        ) { commits.append($0) }
        let host = NSHostingView(rootView: badge)
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        defer { panel.close() }
        panel.contentView = host
        panel.alphaValue = 0
        panel.orderBack(nil)
        host.layoutSubtreeIfNeeded()

        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: host.bounds.midX, y: host.bounds.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(event)
        }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        let editor = try XCTUnwrap(panel.firstResponder as? NSTextView)
        XCTAssertEqual(editor.string, value.formatted())
        if let draft {
            editor.insertText(draft, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }
        XCTAssertTrue(panel.makeFirstResponder(nil))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        return commits
    }

    func testSettingsBackupRejectsOutOfRangeIndicatorValuesAndAcceptsLegacyDefaults() throws {
        func decode(_ preferences: [String: Double]) throws -> SettingsBackup {
            let json: [String: Any] = [
                "schemaVersion": 1, "preferences": preferences,
                "appRules": [], "browserRules": [], "keyboardConfigs": [], "hotKeyGroups": [],
                "keyboardShortcuts": [:],
            ]
            return try PreferencesVM.decodeSettingsBackup(from: JSONSerialization.data(withJSONObject: json))
        }

        for (key, invalidValue) in [
            "indicatorCustomSize": 1e20,
            "indicatorOpacity": 0.1,
            "indicatorCustomSpacing": 0.22,
            "indicatorGlassTint": -0.1,
            "indicatorGlassCornerRoundness": 1.1,
            "indicatorIconGlassCornerRoundness": 1.1,
        ] {
            XCTAssertThrowsError(try decode([key: invalidValue]), key)
        }

        let legacy = try decode(["indicatorCustomSize": 0, "indicatorCustomSpacing": -1])
        XCTAssertEqual(legacy.preferences.indicatorCustomSize, 0)
        XCTAssertEqual(legacy.preferences.indicatorCustomSpacing, -1)
        XCTAssertNoThrow(try decode([
            "indicatorCustomSize": 31.5, "indicatorOpacity": 0.2, "indicatorCustomSpacing": 0.21,
            "indicatorGlassTint": 0, "indicatorGlassCornerRoundness": 1, "indicatorIconGlassCornerRoundness": 0.5,
        ]))
    }

    func testSettingsBackupRoundTripsContinuousIndicatorPreferencesAndResetsLegacyOverrides() {
        withRestoredPreferences {
            let source = Preferences()
            source.indicatorSize = .large
            source.indicatorCustomSize = 31.5
            source.indicatorOpacity = 0.72
            source.indicatorPositionSpacing = .l
            source.indicatorCustomSpacing = 0.16

            let backup = SettingsBackupPreferences(source)
            XCTAssertEqual(backup.indicatorCustomSize, 31.5)
            XCTAssertEqual(backup.indicatorOpacity, 0.72)
            XCTAssertEqual(backup.indicatorCustomSpacing, 0.16)

            var indicator = SettingsBackupPreferences()
            indicator.indicatorSize = backup.indicatorSize
            indicator.indicatorCustomSize = backup.indicatorCustomSize
            indicator.indicatorOpacity = backup.indicatorOpacity
            indicator.indicatorPositionSpacing = backup.indicatorPositionSpacing
            indicator.indicatorCustomSpacing = backup.indicatorCustomSpacing

            var restored = Preferences()
            restored.indicatorSize = .small
            restored.indicatorCustomSize = 18
            restored.indicatorOpacity = 1
            restored.indicatorPositionSpacing = .xs
            restored.indicatorCustomSpacing = 0
            indicator.apply(to: &restored)
            XCTAssertEqual(restored.indicatorSize, .large)
            XCTAssertEqual(restored.indicatorPositionSpacing, .l)
            XCTAssertEqual(restored.indicatorCustomSize, 31.5)
            XCTAssertEqual(restored.indicatorOpacity, 0.72)
            XCTAssertEqual(restored.indicatorCustomSpacing, 0.16)

            var legacyBackup = SettingsBackupPreferences()
            legacyBackup.indicatorSize = .small
            legacyBackup.indicatorPositionSpacing = .xs
            legacyBackup.apply(to: &restored)
            XCTAssertEqual(restored.indicatorSize, .small)
            XCTAssertEqual(restored.indicatorCustomSize, 0)
            XCTAssertEqual(restored.indicatorPositionSpacing, .xs)
            XCTAssertEqual(restored.indicatorCustomSpacing, -1)
        }
    }

    func testCapsLockStyleAndKeyboardColorsApplyOnlyToInputSourceIndicators() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        try withRestoredPreferences {
            let vm = makePreferencesVM()
            vm.update {
                $0.indicatorInfo = .iconOnly
                $0.isAutoAppearanceMode = false
                $0.appearanceMode = .dark
                $0.indicatorBackground = .background
                $0.indicatorForgeground = .forgeground
                $0.isShowCapsLockStatus = true
                $0.indicatorCapsLockGlassStyle = .separated
            }
            let source = InputSource.getCurrentInputSource()
            let keyboard = KeyboardConfig(context: vm.container.viewContext)
            keyboard.id = source.persistentIdentifier
            keyboard.bgColorHex = "00ff00ff"
            keyboard.textColorHex = "ff0000ff"
            vm.keyboardConfigs = [keyboard]

            let active = vm.indicatorConfig(for: source, isCapsLockOn: true)
            let group = try XCTUnwrap(active.render() as? LiquidGlassIndicatorGroupView)
            XCTAssertEqual(group.glassContainer.spacing, 0)
            XCTAssertEqual(active.bgColor?.hex, "00ff00")
            XCTAssertEqual(active.textColor?.hex, "ff0000")

            let badge = vm.indicatorConfig(
                for: source, badge: .init(glyph: .text("F"), title: "Function Keys"), isCapsLockOn: true
            )
            XCTAssertTrue(badge.render() is NSGlassEffectView)
            XCTAssertFalse(badge.showsCapsLock)
            XCTAssertEqual(badge.bgColor?.hex, "000000")
            XCTAssertEqual(badge.textColor?.hex, "ffffff")

            vm.preferences.isShowCapsLockStatus = false
            XCTAssertTrue(vm.indicatorConfig(for: source, isCapsLockOn: true).render() is NSGlassEffectView)
        }
    }

    func testPersistentGlassTintFollowsAppearanceWithoutReplacingTheView() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }
        let config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(), kind: .title, size: .medium,
            bgColor: IndicatorColor.background.dynamicColor, textColor: IndicatorColor.forgeground.dynamicColor,
            glassTint: 1
        )
        let glass = try XCTUnwrap(config.render() as? NSGlassEffectView)
        for (mode, white) in [(NSAppearance.Name.aqua, 1.0), (.darkAqua, 0.0), (.aqua, 1.0)] {
            glass.appearance = NSAppearance(named: mode)
            glass.effectiveAppearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(glass.tintColor?.usingColorSpace(.sRGB)?.redComponent, CGFloat(white))
            }
        }
    }

    func testLongIndicatorPreviewsFitSettingsColumnsAtMaximumSize() throws {
        final class LongNameSource: InputSource {
            override var name: String { "Kashmiri (Devanagari) – InScript" }
        }

        func previews(in view: NSView) -> [NSView] {
            if view is NSViewHoverable { return view.subviews }
            return view.subviews.flatMap { previews(in: $0) }
        }

        try withRestoredPreferences {
            let vm = makePreferencesVM()
            vm.update {
                $0.indicatorInfo = .iconAndTitle
                $0.indicatorCustomSize = 44
            }
            let source = LongNameSource(tisInputSource: InputSource.getCurrentInputSource().tisInputSource)
            let config = vm.indicatorConfig(for: source)
            let idealWidth = try XCTUnwrap(config.render()).fittingSize.width
            let shortcutWidth: CGFloat = 288
            let paneWidth: CGFloat = 600
            XCTAssertGreaterThan(idealWidth, paneWidth - shortcutWidth)
            let shortcut = NSHostingView(rootView: HStack {
                DumpIndicatorView(config: config)
                Spacer()
                Color.clear.frame(width: shortcutWidth)
            }.padding().frame(width: paneWidth, height: 120))
            shortcut.frame.size = shortcut.fittingSize
            shortcut.layoutSubtreeIfNeeded()
            let badge = try XCTUnwrap(previews(in: shortcut).first)
            let bounds = badge.convert(badge.bounds, to: shortcut)
            let trailing = shortcut.userInterfaceLayoutDirection == .rightToLeft ? CGRectEdge.minXEdge : .maxXEdge
            let column = shortcut.bounds.divided(atDistance: shortcutWidth, from: trailing).remainder
            XCTAssertGreaterThan(bounds.width, 0)
            XCTAssertGreaterThanOrEqual(bounds.minX, column.minX)
            XCTAssertLessThanOrEqual(bounds.maxX, column.maxX)

            let collapsed = NSHostingView(rootView: CustomizedIndicatorView(inputSource: source)
                .environmentObject(vm).frame(width: paneWidth / 2))
            collapsed.frame.size = collapsed.fittingSize
            collapsed.layoutSubtreeIfNeeded()
            let sample = try XCTUnwrap(previews(in: collapsed).first)
            let compactFrame = sample.convert(sample.bounds, to: collapsed)
            XCTAssertGreaterThan(compactFrame.width, 0)
            XCTAssertGreaterThanOrEqual(compactFrame.minX, 0)
            XCTAssertLessThanOrEqual(compactFrame.maxX, collapsed.bounds.width)

            let appearance = NSHostingView(rootView: KeyboardCustomization(inputSource: source)
                .environmentObject(vm).frame(width: paneWidth))
            appearance.frame.size = appearance.fittingSize
            appearance.layoutSubtreeIfNeeded()
            let samples = previews(in: appearance)
            XCTAssertEqual(samples.count, 2)
            let full = try XCTUnwrap(samples.max { $0.bounds.width < $1.bounds.width })
            let frame = full.convert(full.bounds, to: appearance)
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertGreaterThanOrEqual(frame.minX, 14)
            XCTAssertLessThanOrEqual(frame.maxX, appearance.bounds.width - 14)
        }
    }

    func testAppearancePreviewStaysVisibleWhileScrollingToLowerControls() throws {
        try withRestoredPreferences {
            let vm = makePreferencesVM()
            let indicator = makeIndicator(vm)
            defer { KeyboardShortcuts.removeAllHandlers() }
            let host = NSHostingView(rootView: AppearanceSettingsView()
                .environmentObject(vm)
                .environmentObject(NavigationVM())
                .environmentObject(indicator))
            let window = NSWindow(
                contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 520),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            window.contentView = host
            defer { window.orderOut(nil) }
            for height: CGFloat in [520, 640] {
                window.setContentSize(CGSize(width: 600, height: height))
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                host.layoutSubtreeIfNeeded()
                let scroll = try XCTUnwrap(descendants(of: host, matching: NSScrollView.self).first)
                let document = try XCTUnwrap(scroll.documentView)
                let bottom = document.bounds.height - scroll.contentView.bounds.height
                XCTAssertGreaterThan(bottom, 0)
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
                host.layoutSubtreeIfNeeded()
                let preview = try XCTUnwrap(descendants(of: host, matching: NSViewHoverable.self).first {
                    host.bounds.contains($0.convert($0.bounds, to: host))
                })
                for offset in [0, bottom / 2, bottom] {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertEqual(scroll.contentView.bounds.minY, offset, accuracy: 1)
                    let frame = preview.convert(preview.bounds, to: host)
                    XCTAssertFalse(frame.isEmpty)
                    XCTAssertTrue(host.bounds.contains(frame), "Preview at \(frame) outside \(host.bounds)")
                }
            }
        }
    }

    func testEnablingAppearanceSyncUsesTheCurrentSchemeAndUndoesInOneStep() {
        withRestoredPreferences {
            let vm = makePreferencesVM()
            vm.update {
                $0.isAutoAppearanceMode = false
                $0.appearanceMode = .dark
                $0.indicatorBackground = .background
                $0.indicatorForgeground = .forgeground
            }
            vm.resetUndoHistory()
            let toggle = AppearanceSettingsView.syncAppearanceBinding(for: vm, colorScheme: .light)
            toggle.wrappedValue = true
            XCTAssertTrue(vm.preferences.isAutoAppearanceMode)
            XCTAssertEqual(vm.preferences.appearanceMode, .light)
            XCTAssertEqual(vm.preferences.indicatorBackgroundColor.hexWithAlpha, "fffffff2")
            XCTAssertEqual(vm.preferences.indicatorForgegroundColor.hexWithAlpha, "000000ff")

            vm.undoManager.undo()
            XCTAssertFalse(vm.preferences.isAutoAppearanceMode)
            XCTAssertEqual(vm.preferences.appearanceMode, .dark)
            XCTAssertFalse(vm.undoManager.canUndo)
            vm.undoManager.redo()
            XCTAssertTrue(vm.preferences.isAutoAppearanceMode)
            XCTAssertEqual(vm.preferences.appearanceMode, .light)
        }
    }

    func testRestoringAppearanceSyncUsesTheCurrentSchemeInBothPreviewPanes() {
        func check(_ pane: some View) {
            let vm = makePreferencesVM()
            vm.update(undoable: false) {
                $0.isAutoAppearanceMode = true
                $0.appearanceMode = .dark
                $0.indicatorBackground = .background
            }
            let indicator = makeIndicator(vm)
            defer { KeyboardShortcuts.removeAllHandlers() }
            let host = NSHostingView(rootView: pane
                .environmentObject(vm)
                .environmentObject(vm.permissionsVM)
                .environmentObject(NavigationVM())
                .environmentObject(indicator))
            let window = NSWindow(
                contentRect: NSRect(x: -10000, y: -10000, width: 650, height: 720),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = host
            defer { window.contentView = nil }

            func expect(_ mode: Preferences.AppearanceMode, automatic: Bool, line: UInt = #line) {
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(vm.preferences.isAutoAppearanceMode, automatic, "\(type(of: pane))", line: line)
                XCTAssertEqual(vm.preferences.appearanceMode, mode, "\(type(of: pane))", line: line)
            }

            expect(.light, automatic: true)
            AppearanceSettingsView.syncAppearanceBinding(for: vm, colorScheme: .light).wrappedValue = false
            window.appearance = NSAppearance(named: .darkAqua)
            expect(.light, automatic: false)

            vm.undoManager.undo()
            expect(.dark, automatic: true)
            XCTAssertEqual(vm.preferences.indicatorBackgroundColor.hexWithAlpha, "000000ff")
            XCTAssertFalse(vm.undoManager.canUndo)
            vm.undoManager.redo()
            expect(.light, automatic: false)

            AppearanceSettingsView.syncAppearanceBinding(for: vm, colorScheme: .dark).wrappedValue = true
            expect(.dark, automatic: true)
            vm.undoManager.undo()
            window.appearance = NSAppearance(named: .aqua)
            expect(.light, automatic: false)
            vm.undoManager.redo()
            expect(.light, automatic: true)
            vm.undoManager.undo()
            expect(.light, automatic: false)

            var imported = SettingsBackupPreferences()
            imported.isAutoAppearanceMode = true
            imported.appearanceMode = .dark
            vm.update(undoable: false) { imported.apply(to: &$0) }
            expect(.light, automatic: true)
        }

        withRestoredPreferences {
            check(AppearanceSettingsView())
            check(PositionSettingsView())
        }
    }

    func testCursorPositionPickerRequiresAnActiveCaretMode() {
        withRestoredPreferences {
            let vm = makePreferencesVM()
            vm.update(undoable: false) {
                $0.isEnhancedModeEnabled = true
                $0.indicatorPosition = .nearMouse
                $0.isAlwaysDisplayIndicatorNearMouse = true
                $0.isEnableAlwaysOnIndicator = false
                $0.tryToDisplayIndicatorNearCursor = true
                $0.isShowCapsLockStatus = true
                $0.isKeepCapsLockIndicatorVisible = false
            }
            let indicator = makeIndicator(vm)
            defer { KeyboardShortcuts.removeAllHandlers() }
            let host = NSHostingView(rootView: PositionSettingsView()
                .environmentObject(vm)
                .environmentObject(vm.permissionsVM)
                .environmentObject(NavigationVM())
                .environmentObject(indicator))
            host.frame = CGRect(x: 0, y: 0, width: 650, height: 900)

            @MainActor func expectEnabled(_ enabled: Bool, line: UInt = #line) {
                host.layoutSubtreeIfNeeded()
                let picker = descendants(of: host, matching: NSPopUpButton.self).first {
                    $0.itemTitles == IndicatorPosition.CaretPosition.allCases.map(\.name)
                }
                XCTAssertEqual(picker?.isEnabled, enabled, line: line)
            }

            expectEnabled(false)
            vm.update(undoable: false) { $0.isEnableAlwaysOnIndicator = true }
            expectEnabled(true)
            vm.update(undoable: false) { $0.isEnhancedModeEnabled = false }
            expectEnabled(false)
            vm.update(undoable: false) {
                $0.isEnhancedModeEnabled = true
                $0.isEnableAlwaysOnIndicator = false
                $0.indicatorPosition = .windowCorner
            }
            expectEnabled(true)
            vm.update(undoable: false) { $0.tryToDisplayIndicatorNearCursor = false }
            expectEnabled(false)
            vm.update(undoable: false) { $0.isKeepCapsLockIndicatorVisible = true }
            expectEnabled(true)
            vm.update(undoable: false) { $0.indicatorPosition = .nearMouse }
            expectEnabled(false)
        }
    }

    func testShortcutPreviewsUseLiveAppearanceAndIconRoundness() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        func previews(in view: NSView) -> [NSGlassEffectView] {
            if let preview = view as? NSViewHoverable {
                return preview.subviews.compactMap { $0 as? NSGlassEffectView }
            }
            return view.subviews.flatMap { previews(in: $0) }
        }

        try withRestoredPreferences {
            let vm = makePreferencesVM()
            vm.update {
                $0.indicatorInfo = .iconOnly
                $0.indicatorCustomSize = 24
                $0.indicatorIconGlassCornerRoundness = 1
                $0.indicatorGlassCornerRoundness = 0.5
                $0.isShowCapsLockStatus = false
                $0.appearanceMode = .dark
            }
            let indicator = makeIndicator(vm)
            defer { KeyboardShortcuts.removeAllHandlers() }
            for automatic in [true, false] {
                vm.preferences.isAutoAppearanceMode = automatic
                let host = NSHostingView(rootView: KeyboardsSettingsView()
                    .environmentObject(vm)
                    .environmentObject(indicator)
                    .environmentObject(vm.permissionsVM)
                    .environment(\.managedObjectContext, vm.container.viewContext))
                host.appearance = NSAppearance(named: .aqua)
                host.frame = CGRect(x: 0, y: 0, width: 720, height: 800)
                host.layoutSubtreeIfNeeded()
                let badges = previews(in: host)
                XCTAssertGreaterThanOrEqual(badges.count, 2)
                XCTAssertEqual(try XCTUnwrap(badges.first).cornerRadius, 12, accuracy: 0.01)
                for badge in badges {
                    XCTAssertEqual(badge.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), automatic ? .aqua : .darkAqua)
                }
            }
        }
    }

    func testGlassTintPreservesCustomBackgroundAlpha() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        func tintAlpha(_ background: NSColor) throws -> CGFloat {
            let config = IndicatorViewConfig(
                inputSource: InputSource.getCurrentInputSource(), kind: .title, size: .medium,
                bgColor: background, textColor: .white, appearanceMode: .dark, glassTint: 0.5
            )
            let glass = try XCTUnwrap(config.render() as? NSGlassEffectView)
            return glass.tintColor?.alphaComponent ?? 0
        }

        XCTAssertEqual(try tintAlpha(.black), 0.325, accuracy: 0.001)
        XCTAssertEqual(try tintAlpha(.black.withAlphaComponent(0.05)), 0.024, accuracy: 0.001)
        XCTAssertEqual(try tintAlpha(.red.withAlphaComponent(0)), 0)
    }

    func testZeroTintRecognizesOnlyTheStoredDefaultBackground() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        func tint(_ background: String, in mode: Preferences.AppearanceMode) throws -> NSColor? {
            let config = IndicatorViewConfig(
                inputSource: InputSource.getCurrentInputSource(), kind: .title, size: .medium,
                bgColor: NSColor(hex: background), textColor: .white, appearanceMode: mode, glassTint: 0
            )
            return try XCTUnwrap(config.render() as? NSGlassEffectView).tintColor
        }

        XCTAssertNil(try tint("000000ff", in: .dark))
        XCTAssertNil(try tint("fffffff2", in: .light))
        XCTAssertNotNil(try tint("000000f5", in: .dark))
        XCTAssertNotNil(try tint("010000ff", in: .dark))
        XCTAssertNotNil(try tint("fffffef2", in: .light))
    }

    func testGlassTintAndCornerRoundnessOnMacOS26() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let inputSource = InputSource.getCurrentInputSource()

        let clearConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .title,
            size: .medium,
            bgColor: NSColor(IndicatorColor.background.dark),
            textColor: .white,
            appearanceMode: .dark,
            glassTint: 0.0,
            glassCornerRoundness: 0.0
        )
        let clearGlass = try XCTUnwrap(clearConfig.render() as? NSGlassEffectView)
        XCTAssertEqual(clearGlass.style, .clear)
        XCTAssertNil(clearGlass.tintColor)

        let tintedConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .title,
            size: .medium,
            bgColor: NSColor(IndicatorColor.background.dark),
            textColor: .white,
            appearanceMode: .dark,
            glassTint: 0.8,
            glassCornerRoundness: 0.5
        )
        let tintedGlass = try XCTUnwrap(tintedConfig.render() as? NSGlassEffectView)
        XCTAssertEqual(tintedGlass.style, .clear)
        XCTAssertEqual(try XCTUnwrap(tintedGlass.tintColor).alphaComponent, 0.52, accuracy: 0.01)

        let customLowTint = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .title,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassTint: 0.0
        )
        let customHighTint = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .title,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassTint: 1.0
        )
        let lowAlpha = try XCTUnwrap((customLowTint.render() as? NSGlassEffectView)?.tintColor).alphaComponent
        let highAlpha = try XCTUnwrap((customHighTint.render() as? NSGlassEffectView)?.tintColor).alphaComponent
        XCTAssertLessThan(lowAlpha, highAlpha)

        let capsuleConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .title,
            size: .medium,
            bgColor: .black,
            textColor: .white,
            glassCornerRoundness: 1.0
        )
        let capsuleGlass = try XCTUnwrap(capsuleConfig.render() as? NSGlassEffectView)
        XCTAssertLessThan(clearGlass.cornerRadius, tintedGlass.cornerRadius)
        XCTAssertLessThan(tintedGlass.cornerRadius, capsuleGlass.cornerRadius)
        XCTAssertEqual(tintedGlass.cornerRadius, 10.5, accuracy: 0.01)
    }

    func testSettingsBackupRoundTripsGlassPreferences() {
        withRestoredPreferences {
            let source = Preferences()
            source.indicatorGlassStyle = .regular
            source.indicatorGlassTint = 0.65
            source.indicatorGlassCornerRoundness = 0.85
            source.indicatorIconGlassCornerRoundness = 0.35
            source.isIndicatorAlwaysActiveGlass = false

            let backup = SettingsBackupPreferences(source)
            XCTAssertEqual(backup.indicatorGlassStyle, .regular)
            XCTAssertEqual(backup.indicatorGlassTint, 0.65)
            XCTAssertEqual(backup.indicatorGlassCornerRoundness, 0.85)
            XCTAssertEqual(backup.indicatorIconGlassCornerRoundness, 0.35)
            XCTAssertEqual(backup.isIndicatorAlwaysActiveGlass, false)

            var glass = SettingsBackupPreferences()
            glass.indicatorGlassStyle = backup.indicatorGlassStyle
            glass.indicatorGlassTint = backup.indicatorGlassTint
            glass.indicatorGlassCornerRoundness = backup.indicatorGlassCornerRoundness
            glass.indicatorIconGlassCornerRoundness = backup.indicatorIconGlassCornerRoundness
            glass.isIndicatorAlwaysActiveGlass = backup.isIndicatorAlwaysActiveGlass

            var restored = Preferences()
            restored.indicatorGlassStyle = .clear
            restored.indicatorGlassTint = 0
            restored.indicatorGlassCornerRoundness = 0
            restored.indicatorIconGlassCornerRoundness = 0
            restored.isIndicatorAlwaysActiveGlass = true
            glass.apply(to: &restored)
            XCTAssertEqual(restored.indicatorGlassStyle, .regular)
            XCTAssertEqual(restored.indicatorGlassTint, 0.65)
            XCTAssertEqual(restored.indicatorGlassCornerRoundness, 0.85)
            XCTAssertEqual(restored.indicatorIconGlassCornerRoundness, 0.35)
            XCTAssertEqual(restored.isIndicatorAlwaysActiveGlass, false)

            let legacyBackup = SettingsBackupPreferences()
            var preserved = Preferences()
            preserved.indicatorGlassStyle = .regular
            preserved.indicatorGlassTint = 0.4
            preserved.indicatorGlassCornerRoundness = 0.2
            preserved.indicatorIconGlassCornerRoundness = 0.75
            preserved.isIndicatorAlwaysActiveGlass = false
            legacyBackup.apply(to: &preserved)
            XCTAssertEqual(preserved.indicatorGlassStyle, .regular)
            XCTAssertEqual(preserved.indicatorGlassTint, 0.4)
            XCTAssertEqual(preserved.indicatorGlassCornerRoundness, 0.2)
            XCTAssertEqual(preserved.indicatorIconGlassCornerRoundness, 0.75)
            XCTAssertEqual(preserved.isIndicatorAlwaysActiveGlass, false)
        }
    }

    func testDefaultIndicatorMetricsAndIconOnlyCapsuleRoundness() {
        withRestoredPreferences {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "indicatorInfo")
            defaults.removeObject(forKey: "indicatorSize")
            defaults.removeObject(forKey: "indicatorCustomSize")
            defaults.removeObject(forKey: "indicatorOpacity")
            defaults.removeObject(forKey: "indicatorGlassStyle")
            defaults.removeObject(forKey: "indicatorGlassTint")
            defaults.removeObject(forKey: "indicatorGlassCornerRoundness")
            defaults.removeObject(forKey: "indicatorIconGlassCornerRoundness")
            defaults.removeObject(forKey: "isIndicatorAlwaysActiveGlass")

            let prefs = Preferences()
            XCTAssertEqual(prefs.effectiveIndicatorSizeHeight, 24, accuracy: 0.001)
            XCTAssertEqual(prefs.indicatorOpacity, 1.0, accuracy: 0.001)
            XCTAssertEqual(prefs.indicatorGlassStyle, .clear)
            XCTAssertEqual(prefs.indicatorGlassTint, 0.5, accuracy: 0.001)
            XCTAssertEqual(prefs.isIndicatorAlwaysActiveGlass, true)
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .iconAndTitle), 0.5, accuracy: 0.001)
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .title), 0.5, accuracy: 0.001)
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .icon), 1.0, accuracy: 0.001)

            prefs.indicatorGlassCornerRoundness = 0.25
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .iconAndTitle), 0.25, accuracy: 0.001)
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .icon), 1.0, accuracy: 0.001)

            prefs.indicatorIconGlassCornerRoundness = 0.4
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .icon), 0.4, accuracy: 0.001)
            XCTAssertEqual(prefs.effectiveIndicatorGlassCornerRoundness(for: .iconAndTitle), 0.25, accuracy: 0.001)
        }
    }

    func testExtractBadgeCutoutGlyphSucceedsAndPreservesOrientation() throws {
        let badge = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 2, y: 2, width: 20, height: 14),
            isTemplate: true,
            color: .black,
            cutoutKind: .asymmetricL
        )

        let extracted = try XCTUnwrap(badge.extractBadgeCutoutGlyph())
        XCTAssertTrue(extracted.isTemplate)
        XCTAssertLessThan(extracted.size.width, 20)
        XCTAssertLessThan(extracted.size.height, 14)

        let rep = try XCTUnwrap(rgbaBitmapRep(for: extracted))
        let w = rep.pixelsWide
        let h = rep.pixelsHigh
        let bottomLeftAlpha = alphaAt(rep: rep, x: max(1, w / 6), y: max(1, h - h / 6))
        let topLeftAlpha = alphaAt(rep: rep, x: max(1, w / 6), y: max(1, h / 6))
        let topRightAlpha = alphaAt(rep: rep, x: max(1, w - w / 6), y: max(1, h / 6))

        XCTAssertGreaterThan(bottomLeftAlpha, 200)
        XCTAssertGreaterThan(topLeftAlpha, 200)
        XCTAssertLessThan(topRightAlpha, 30)
    }

    func testExtractBadgeCutoutGlyphHandlesEdgeTouchingBadge() throws {
        let badge = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 0, y: 0, width: 24, height: 18),
            isTemplate: true,
            color: .black,
            cutoutKind: .centeredBar
        )

        let extracted = try XCTUnwrap(badge.extractBadgeCutoutGlyph())
        XCTAssertTrue(extracted.isTemplate)
        XCTAssertLessThan(extracted.size.width, 24)
        XCTAssertLessThan(extracted.size.height, 18)

        let rep = try XCTUnwrap(rgbaBitmapRep(for: extracted))
        let centerAlpha = alphaAt(rep: rep, x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)
        XCTAssertGreaterThan(centerAlpha, 200)
    }

    func testExtractBadgeCutoutGlyphRejectsNonBadgesAndColoredIcons() {
        let nonTemplate = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 2, y: 2, width: 20, height: 14),
            isTemplate: false,
            color: .black,
            cutoutKind: .centeredBar
        )
        XCTAssertNil(nonTemplate.extractBadgeCutoutGlyph())

        let coloredTemplate = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 2, y: 2, width: 20, height: 14),
            isTemplate: true,
            color: .systemRed,
            cutoutKind: .centeredBar
        )
        XCTAssertNil(coloredTemplate.extractBadgeCutoutGlyph())

        let solidNoCutout = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 2, y: 2, width: 20, height: 14),
            isTemplate: true,
            color: .black,
            cutoutKind: .none
        )
        XCTAssertNil(solidNoCutout.extractBadgeCutoutGlyph())

        let hollowCircle = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
            let outer = NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 18, height: 18))
            NSColor.black.setStroke()
            outer.lineWidth = 3
            outer.stroke()
            return true
        }
        hollowCircle.isTemplate = true
        XCTAssertNil(hollowCircle.extractBadgeCutoutGlyph())
    }

    func testExtractedGlyphRendersCapsuleAndModernBadgeOnMacOS26() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let badge = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 2, y: 2, width: 20, height: 14),
            isTemplate: true,
            color: .black,
            cutoutKind: .asymmetricL
        )
        let cutout = try XCTUnwrap(badge.extractBadgeCutoutGlyph())
        let inputSource = InputSource.getCurrentInputSource()

        let compactConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassCornerRoundness: 0.0
        )
        let capsuleConfig = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassCornerRoundness: 1.0
        )

        let compactGlass = try XCTUnwrap(compactConfig.renderCapsuleImagePill(cutout) as? NSGlassEffectView)
        let capsuleGlass = try XCTUnwrap(capsuleConfig.renderCapsuleImagePill(cutout) as? NSGlassEffectView)

        XCTAssertEqual(compactGlass.cornerRadius, 5.5, accuracy: 0.01)
        XCTAssertEqual(capsuleGlass.cornerRadius, 12.0, accuracy: 0.01)
        XCTAssertEqual(capsuleGlass.fittingSize.height, 24, accuracy: 0.5)

        let modernBadge = compactConfig.makeModernIconBadge(glyphImage: cutout)
        XCTAssertEqual(modernBadge.fittingSize.width, 23, accuracy: 0.5)
        XCTAssertEqual(modernBadge.fittingSize.height, 17, accuracy: 0.5)
    }

    private enum SyntheticCutoutKind {
        case none
        case centeredBar
        case asymmetricL
    }

    private func makeSyntheticBadgeImage(
        canvasSize: CGSize,
        badgeRect: CGRect,
        isTemplate: Bool,
        color: NSColor,
        cutoutKind: SyntheticCutoutKind
    ) -> NSImage {
        let image = NSImage(size: canvasSize, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)

            let path = CGPath(
                roundedRect: badgeRect,
                cornerWidth: 3,
                cornerHeight: 3,
                transform: nil
            )
            ctx.addPath(path)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()

            ctx.setBlendMode(.destinationOut)
            ctx.setFillColor(NSColor.black.cgColor)

            switch cutoutKind {
            case .none:
                break
            case .centeredBar:
                let rect = badgeRect.insetBy(dx: badgeRect.width * 0.25, dy: badgeRect.height * 0.28)
                ctx.fill(rect)
            case .asymmetricL:
                let inner = badgeRect.insetBy(dx: badgeRect.width * 0.24, dy: badgeRect.height * 0.22)
                let stroke = max(2.0, min(inner.width, inner.height) * 0.28)
                // Vertical stem on left + horizontal base at bottom (non-flipped CG coordinates: y=minY is bottom).
                ctx.fill(CGRect(x: inner.minX, y: inner.minY, width: stroke, height: inner.height))
                ctx.fill(CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: stroke))
            }

            ctx.endTransparencyLayer()
            ctx.restoreGState()
            return true
        }
        image.isTemplate = isTemplate
        return image
    }

    private func rgbaBitmapRep(for image: NSImage) -> NSBitmapImageRep? {
        guard let cgImage = image.cgImage() else { return nil }
        return NSBitmapImageRep(cgImage: cgImage)
    }

    private func alphaAt(rep: NSBitmapImageRep, x: Int, y: Int) -> UInt8 {
        guard let color = rep.colorAt(x: x, y: y) else { return 0 }
        return UInt8(round(color.alphaComponent * 255))
    }

    func testSystemInputSourceIndicatorPreferenceParsing() {
        XCTAssertFalse(SystemInputSourceIndicatorPreference.isHidden(rawValue: nil))
        XCTAssertFalse(SystemInputSourceIndicatorPreference.isHidden(rawValue: true))
        XCTAssertTrue(SystemInputSourceIndicatorPreference.isHidden(rawValue: false))
        XCTAssertTrue(SystemInputSourceIndicatorPreference.isHidden(rawValue: NSNumber(value: 0)))
        XCTAssertFalse(SystemInputSourceIndicatorPreference.isHidden(rawValue: NSNumber(value: 1)))
        XCTAssertTrue(SystemInputSourceIndicatorPreference.isHidden(rawValue: "0"))
        XCTAssertFalse(SystemInputSourceIndicatorPreference.isHidden(rawValue: "1"))
        XCTAssertTrue(SystemInputSourceIndicatorPreference.isHidden(rawValue: "false"))
        XCTAssertTrue(SystemInputSourceIndicatorPreference.isHidden(rawValue: "NO"))
        XCTAssertFalse(SystemInputSourceIndicatorPreference.isHidden(rawValue: "true"))
    }

    func testSystemInputSourceIndicatorUndoesBeforeThePreviousSetting() {
        var rawValue: CFPropertyList?
        let preference = SystemInputSourceIndicatorPreference(read: { rawValue }, write: { rawValue = $0 })
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { _ in XCTFail("Undid the previous setting") }
        undo.endUndoGrouping()

        undo.beginUndoGrouping()
        preference.setHidden(true, undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertTrue(preference.isHidden)
        undo.undo()
        XCTAssertNil(rawValue)
        XCTAssertTrue(undo.canUndo)
        undo.redo()
        XCTAssertTrue(preference.isHidden)
    }

    func testSystemInputSourceIndicatorRestoresRawValuesAndPreservesExternalEdits() {
        var rawValue: CFPropertyList? = " NO " as CFString
        let preference = SystemInputSourceIndicatorPreference(read: { rawValue }, write: { rawValue = $0 })
        let undo = UndoManager()
        preference.setHidden(true, undoManager: undo)
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(rawValue as? String, " NO ")

        preference.setHidden(false, undoManager: undo)
        XCTAssertNil(rawValue)
        undo.undo()
        XCTAssertEqual(rawValue as? String, " NO ")
        undo.redo()
        XCTAssertNil(rawValue)

        rawValue = "YES" as CFString
        undo.undo()
        XCTAssertEqual(rawValue as? String, "YES")
        XCTAssertFalse(undo.canRedo)
    }

    func testCapsuleWidthIsUniformAcrossSingleTwoCharAndExtractedGlyphsOnMacOS26() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("Liquid Glass requires macOS 26.0 or newer")
        }

        let badge = makeSyntheticBadgeImage(
            canvasSize: CGSize(width: 24, height: 18),
            badgeRect: CGRect(x: 2, y: 2, width: 20, height: 14),
            isTemplate: true,
            color: .black,
            cutoutKind: .asymmetricL
        )
        let cutout = try XCTUnwrap(badge.extractBadgeCutoutGlyph())
        let config = IndicatorViewConfig(
            inputSource: InputSource.getCurrentInputSource(),
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white,
            glassCornerRoundness: 1.0
        )

        for label in ["A", "拼", "US", "繁拼"] {
            let size = config.renderCapsuleGlyphPill(label).fittingSize
            XCTAssertEqual(size.width, 32, accuracy: 0.5, "Expected uniform width for '\(label)'")
            XCTAssertEqual(size.height, 24, accuracy: 0.5, "Expected uniform height for '\(label)'")
        }

        let imageSize = config.renderCapsuleImagePill(cutout).fittingSize
        XCTAssertEqual(imageSize.width, 32, accuracy: 0.5)
        XCTAssertEqual(imageSize.height, 24, accuracy: 0.5)
    }

    func testDefaultAndClampedIndicatorHideDelay() {
        withRestoredPreferences {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "indicatorHideDelay")

            let prefs = Preferences()
            XCTAssertEqual(prefs.indicatorHideDelay, 1.0, accuracy: 0.001)
            XCTAssertEqual(prefs.effectiveIndicatorHideDelay, 1.0, accuracy: 0.001)

            prefs.indicatorHideDelay = 2.3
            XCTAssertEqual(prefs.effectiveIndicatorHideDelay, 2.3, accuracy: 0.001)

            prefs.indicatorHideDelay = 0.1
            XCTAssertEqual(prefs.effectiveIndicatorHideDelay, 0.5, accuracy: 0.001)

            prefs.indicatorHideDelay = 9.9
            XCTAssertEqual(prefs.effectiveIndicatorHideDelay, 3.0, accuracy: 0.001)

            prefs.indicatorHideDelay = .nan
            XCTAssertEqual(prefs.effectiveIndicatorHideDelay, 1.0, accuracy: 0.001)

            prefs.indicatorHideDelay = .infinity
            XCTAssertEqual(prefs.effectiveIndicatorHideDelay, 1.0, accuracy: 0.001)
        }
    }

    func testSettingsBackupRoundTripsIndicatorHideDelay() throws {
        try withRestoredPreferences {
            let source = Preferences()
            source.indicatorHideDelay = 2.4

            var backup = SettingsBackupPreferences()
            backup.indicatorHideDelay = SettingsBackupPreferences(source).indicatorHideDelay
            let data = try JSONEncoder().encode(backup)
            let decoded = try JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
            XCTAssertEqual(decoded.indicatorHideDelay, 2.4)

            var restored = Preferences()
            restored.indicatorHideDelay = 1.2
            decoded.apply(to: &restored)
            XCTAssertEqual(restored.indicatorHideDelay, 2.4, accuracy: 0.001)

            var outOfRangeBackup = SettingsBackupPreferences()
            outOfRangeBackup.indicatorHideDelay = 12.0
            outOfRangeBackup.apply(to: &restored)
            XCTAssertEqual(restored.indicatorHideDelay, 3.0, accuracy: 0.001)

            let legacyBackup = try JSONDecoder().decode(SettingsBackupPreferences.self, from: Data("{}".utf8))
            var preserved = Preferences()
            preserved.indicatorHideDelay = 1.8
            legacyBackup.apply(to: &preserved)
            XCTAssertEqual(preserved.indicatorHideDelay, 1.8, accuracy: 0.001)
        }
    }

    func testAutoHideSignalUsesConfiguredHideDelayAndRespectsHover() {
        var requestedDelays: [TimeInterval] = []
        var timeoutSubject = PassthroughSubject<Void, Never>()
        var hoverDelaySubject = PassthroughSubject<Void, Never>()
        let hoverSubject = PassthroughSubject<Bool, Never>()
        var hiddenCount = 0

        let cancellable = IndicatorWindowController.autoHideSignalPublisher(
            hideDelay: 2.4,
            traceID: "test-timeout",
            hoverPublisher: hoverSubject.eraseToAnyPublisher(),
            delay: { seconds in
                requestedDelays.append(seconds)
                if abs(seconds - 0.15) < 0.001 {
                    return hoverDelaySubject.eraseToAnyPublisher()
                }
                return timeoutSubject.eraseToAnyPublisher()
            }
        )
        .sink { hiddenCount += 1 }

        XCTAssertEqual(requestedDelays, [2.4])
        XCTAssertEqual(hiddenCount, 0)

        timeoutSubject.send(())
        XCTAssertEqual(hiddenCount, 1)
        cancellable.cancel()

        requestedDelays.removeAll()
        timeoutSubject = PassthroughSubject<Void, Never>()
        hoverDelaySubject = PassthroughSubject<Void, Never>()
        hiddenCount = 0

        let hoverCancellable = IndicatorWindowController.autoHideSignalPublisher(
            hideDelay: 2.4,
            traceID: "test-hover",
            hoverPublisher: hoverSubject.eraseToAnyPublisher(),
            delay: { seconds in
                requestedDelays.append(seconds)
                if abs(seconds - 0.15) < 0.001 {
                    return hoverDelaySubject.eraseToAnyPublisher()
                }
                return timeoutSubject.eraseToAnyPublisher()
            }
        )
        .sink { hiddenCount += 1 }

        hoverSubject.send(true)
        XCTAssertEqual(requestedDelays, [2.4, 0.15])
        XCTAssertEqual(hiddenCount, 0)

        hoverDelaySubject.send(())
        XCTAssertEqual(hiddenCount, 1)
        hoverCancellable.cancel()
    }

    func testDefaultAndClampedIndicatorAnimationSpeed() {
        withRestoredPreferences {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "indicatorAnimationSpeed")

            let prefs = Preferences()
            XCTAssertEqual(prefs.indicatorAnimationSpeed, 1.0, accuracy: 0.001)
            XCTAssertEqual(prefs.effectiveIndicatorAnimationSpeed, 1.0, accuracy: 0.001)

            prefs.indicatorAnimationSpeed = 1.6
            XCTAssertEqual(prefs.effectiveIndicatorAnimationSpeed, 1.6, accuracy: 0.001)

            prefs.indicatorAnimationSpeed = 0.1
            XCTAssertEqual(prefs.effectiveIndicatorAnimationSpeed, 0.5, accuracy: 0.001)

            prefs.indicatorAnimationSpeed = 5.0
            XCTAssertEqual(prefs.effectiveIndicatorAnimationSpeed, 2.0, accuracy: 0.001)

            prefs.indicatorAnimationSpeed = .nan
            XCTAssertEqual(prefs.effectiveIndicatorAnimationSpeed, 1.0, accuracy: 0.001)

            prefs.indicatorAnimationSpeed = .infinity
            XCTAssertEqual(prefs.effectiveIndicatorAnimationSpeed, 1.0, accuracy: 0.001)
        }
    }

    func testSettingsBackupRoundTripsIndicatorAnimationSpeed() throws {
        try withRestoredPreferences {
            let source = Preferences()
            source.indicatorAnimationSpeed = 1.5

            var backup = SettingsBackupPreferences()
            backup.indicatorAnimationSpeed = SettingsBackupPreferences(source).indicatorAnimationSpeed
            let data = try JSONEncoder().encode(backup)
            let decoded = try JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
            XCTAssertEqual(decoded.indicatorAnimationSpeed, 1.5)

            var restored = Preferences()
            restored.indicatorAnimationSpeed = 0.75
            decoded.apply(to: &restored)
            XCTAssertEqual(restored.indicatorAnimationSpeed, 1.5, accuracy: 0.001)

            var outOfRangeBackup = SettingsBackupPreferences()
            outOfRangeBackup.indicatorAnimationSpeed = 4.0
            outOfRangeBackup.apply(to: &restored)
            XCTAssertEqual(restored.indicatorAnimationSpeed, 2.0, accuracy: 0.001)

            let legacyBackup = try JSONDecoder().decode(SettingsBackupPreferences.self, from: Data("{}".utf8))
            var preserved = Preferences()
            preserved.indicatorAnimationSpeed = 0.8
            legacyBackup.apply(to: &preserved)
            XCTAssertEqual(preserved.indicatorAnimationSpeed, 0.8, accuracy: 0.001)
        }
    }

    func testSlidePreviewFollowsConfiguredIndicatorPosition() throws {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        var overrides = arguments
        overrides["isDetectSpotlightLikeApp"] = false
        overrides["tryToDisplayIndicatorNearCursor"] = true
        overrides["isAlwaysDisplayIndicatorNearMouse"] = false
        overrides["isEnableAlwaysOnIndicator"] = false
        overrides["indicatorCaretPosition"] = try JSONEncoder().encode(IndicatorPosition.CaretPosition.above)
        let preferences = Preferences()
        func previewOffset() -> CGFloat {
            defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
            return AppearanceSettingsView.previewSlideOffsetY(for: preferences)
        }

        for position in [IndicatorPosition.screenCorner, .windowCorner] {
            overrides["indicatorPosition"] = try JSONEncoder().encode(position)
            overrides["indicatorPositionAlignment"] = try JSONEncoder().encode(IndicatorPosition.Alignment.topLeft)
            XCTAssertEqual(previewOffset(), -6)
            overrides["indicatorPositionAlignment"] = try JSONEncoder().encode(IndicatorPosition.Alignment.bottomLeft)
            XCTAssertEqual(previewOffset(), 6)
        }

        overrides["indicatorPosition"] = try JSONEncoder().encode(IndicatorPosition.nearMouse)
        XCTAssertEqual(previewOffset(), -5)
        overrides["isDetectSpotlightLikeApp"] = true
        XCTAssertEqual(previewOffset(), 6)
        overrides["isAlwaysDisplayIndicatorNearMouse"] = true
        XCTAssertEqual(previewOffset(), -5)
        overrides["isEnableAlwaysOnIndicator"] = true
        XCTAssertEqual(previewOffset(), 6)
        overrides["indicatorCaretPosition"] = try JSONEncoder().encode(IndicatorPosition.CaretPosition.below)
        XCTAssertEqual(previewOffset(), -6)
    }

    func testIndicatorAnimationTimingScalesWithSpeed() {
        XCTAssertEqual(IndicatorWindowController.scaledAnimationDuration(0.20, speed: 1.0), 0.20, accuracy: 0.0001)
        XCTAssertEqual(IndicatorWindowController.scaledAnimationDuration(0.20, speed: 2.0), 0.10, accuracy: 0.0001)
        XCTAssertEqual(IndicatorWindowController.scaledAnimationDuration(0.20, speed: 0.5), 0.40, accuracy: 0.0001)
        XCTAssertEqual(IndicatorWindowController.scaledAnimationDuration(0.20, speed: 10.0), 0.10, accuracy: 0.0001)
        XCTAssertEqual(IndicatorWindowController.scaledAnimationDuration(0.20, speed: .nan), 0.20, accuracy: 0.0001)

        let baseStiffness: CGFloat = 420
        let baseDamping: CGFloat = 28
        let baseRatio = baseDamping / (2 * sqrt(baseStiffness))
        let fast = IndicatorWindowController.scaledSpringParameters(
            stiffness: baseStiffness,
            damping: baseDamping,
            speed: 2.0
        )
        let fastRatio = fast.damping / (2 * sqrt(fast.stiffness))
        XCTAssertEqual(fast.stiffness, baseStiffness * 4, accuracy: 0.001)
        XCTAssertEqual(fast.damping, baseDamping * 2, accuracy: 0.001)
        XCTAssertEqual(fastRatio, baseRatio, accuracy: 0.0001)
    }

    private func descendants<T: NSView>(of view: NSView, matching type: T.Type) -> [T] {
        if let match = view as? T { return [match] }
        return view.subviews.flatMap { descendants(of: $0, matching: type) }
    }

    private func makeIndicator(_ vm: PreferencesVM) -> IndicatorVM {
        let application = ApplicationVM(preferencesVM: vm, environment: .init(
            frontmostApplication: { nil }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(),
            isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: .live
        ))
        return IndicatorVM(
            permissionsVM: vm.permissionsVM, preferencesVM: vm,
            applicationVM: application, inputSourceVM: InputSourceVM(preferencesVM: vm)
        )
    }

    private func makePreferencesVM() -> PreferencesVM {
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        let store = NSPersistentStoreDescription()
        store.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [store]
        container.loadPersistentStores { _, error in XCTAssertNil(error) }
        return PreferencesVM(permissionsVM: PermissionsVM(), container: container)
    }

    private func withRestoredPreferences(_ body: () throws -> Void) rethrows {
        let keys = [
            "shortcutOwnerIDs",
            "appearanceMode",
            "isAutoAppearanceMode",
            "isShowCapsLockStatus",
            "isKeepCapsLockIndicatorVisible",
            "isDetectSpotlightLikeApp",
            "indicatorPosition",
            "isAlwaysDisplayIndicatorNearMouse",
            "isEnableAlwaysOnIndicator",
            "tryToDisplayIndicatorNearCursor",
            "indicatorCapsLockGlassStyle",
            "indicatorBackground",
            "indicatorForgeground",
            "indicatorInfo",
            "indicatorSize",
            "indicatorCustomSize",
            "indicatorOpacity",
            "indicatorGlassStyle",
            "indicatorGlassTint",
            "indicatorGlassCornerRoundness",
            "indicatorIconGlassCornerRoundness",
            "isIndicatorAlwaysActiveGlass",
            "indicatorPositionSpacing",
            "indicatorCustomSpacing",
            "indicatorAnimationSpeed",
            "indicatorHideDelay",
        ]
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer {
            for key in keys {
                if let value = domain[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }

        try body()
    }
}
