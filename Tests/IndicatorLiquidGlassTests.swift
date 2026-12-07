import AppKit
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
        let config = IndicatorViewConfig(
            inputSource: inputSource,
            kind: .icon,
            size: .medium,
            bgColor: .systemBlue,
            textColor: .white
        )

        let view = try XCTUnwrap(config.render())
        let glassView = try XCTUnwrap(view as? NSGlassEffectView)
        if inputSource.getSystemLabelName() != nil {
            XCTAssertEqual(glassView.cornerRadius, 12, accuracy: 0.01)
            XCTAssertEqual(glassView.fittingSize.height, 24, accuracy: 0.5)
        } else {
            XCTAssertGreaterThan(glassView.fittingSize.width, 0)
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

    func testSettingsBackupRoundTripsContinuousIndicatorPreferencesAndResetsLegacyOverrides() {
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
