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
}
