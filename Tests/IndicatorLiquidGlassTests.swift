import AppKit
import Combine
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
        var commits = [Double]()
        let badge = EditableSliderValueBadge(value: 31.5, range: 14 ... 44, unit: "px") { commits.append($0) }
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
        XCTAssertEqual(editor.string, 31.5.formatted())
        XCTAssertTrue(panel.makeFirstResponder(nil))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertTrue(commits.isEmpty)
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
            var source = Preferences()
            source.indicatorSize = .large
            source.indicatorCustomSize = 31.5
            source.indicatorOpacity = 0.72
            source.indicatorPositionSpacing = .l
            source.indicatorCustomSpacing = 0.16

            let backup = SettingsBackupPreferences(source)
            XCTAssertEqual(backup.indicatorCustomSize, 31.5)
            XCTAssertEqual(backup.indicatorOpacity, 0.72)
            XCTAssertEqual(backup.indicatorCustomSpacing, 0.16)

            var restored = Preferences()
            backup.apply(to: &restored)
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

            var restored = Preferences()
            backup.apply(to: &restored)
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
        // Bottom-left of the L glyph (vertical stem + horizontal base) is opaque,
        // while top-right of the L glyph is transparent.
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

            let data = try JSONEncoder().encode(SettingsBackupPreferences(source))
            let decoded = try JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
            XCTAssertEqual(decoded.indicatorHideDelay, 2.4)

            var restored = Preferences()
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

        // Hover should schedule 0.15s delay and hide before the longer timeout fires.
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

            let data = try JSONEncoder().encode(SettingsBackupPreferences(source))
            let decoded = try JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
            XCTAssertEqual(decoded.indicatorAnimationSpeed, 1.5)

            var restored = Preferences()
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

    private func withRestoredPreferences(_ body: () throws -> Void) rethrows {
        let keys = [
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
