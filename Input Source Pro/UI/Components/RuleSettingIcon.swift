import AppKit
import SwiftUI

enum RuleSettingIconStyle {
    static let size: CGFloat = 16
    static let customFnCircleSymbolName = "custom.fn.circle.fill"
    static let indicatorColor: Color = .gray
    static let punctuationColor: Color = .orange
    static let restoreStrategyColor: Color = .blue
    static let functionKeysColor: Color = .purple
    static var imageFont: Font { .system(size: size) }
    static var textFont: Font { .system(size: size, weight: .regular, design: .rounded) }

    static var keyboardSlotWidth: CGFloat {
        if #available(macOS 26.0, *) {
            return round(size * 1.35)
        }
        return size
    }
}

struct RuleIconColumns: Equatable {
    var showIndicator = false
    var showPunctuation = false
    var showRestoreStrategy = false
    var showFunctionKeys = false
    var showWarning = false
    var showForcedKeyboard = false
}

struct RuleIconSlot<Content: View>: View {
    let isVisible: Bool
    var width: CGFloat = RuleSettingIconStyle.size
    var height: CGFloat = RuleSettingIconStyle.size
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            if isVisible {
                content()
            }
        }
        .frame(width: width, height: height, alignment: .center)
    }
}

struct RuleSettingIcon: View {
    enum Content {
        case system(String)
        case circledSymbol(String)
        case text(String)
    }

    let content: Content
    let color: Color

    init(systemName: String, color: Color = .primary) {
        content = .system(systemName)
        self.color = color
    }

    init(circledSystemName: String, color: Color = .primary) {
        content = .circledSymbol(circledSystemName)
        self.color = color
    }

    init(text: String, color: Color = .primary) {
        content = .text(text)
        self.color = color
    }

    var body: some View {
        Group {
            switch content {
            case .system(let name):
                Image(systemName: name)
                    .font(RuleSettingIconStyle.imageFont)
                    .foregroundColor(color)
            case .circledSymbol(let name):
                if name == "fn", NSImage(named: RuleSettingIconStyle.customFnCircleSymbolName) != nil {
                    Image(RuleSettingIconStyle.customFnCircleSymbolName)
                        .font(RuleSettingIconStyle.imageFont)
                        .foregroundColor(color)
                } else {
                    ZStack {
                        Circle()
                            .fill(color)

                        Image(systemName: name)
                            .font(.system(size: 9.2, weight: .semibold))
                            .foregroundColor(.black)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .frame(width: RuleSettingIconStyle.size, height: RuleSettingIconStyle.size)
                }
            case .text(let value):
                Text(value)
                    .font(RuleSettingIconStyle.textFont)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundColor(color)
            }
        }
        .frame(
            width: RuleSettingIconStyle.size,
            height: RuleSettingIconStyle.size,
            alignment: .center
        )
    }
}

enum RuleMenuIcon {
    static func image(forRestoreStrategyId id: String?) -> NSImage? {
        switch id {
        case KeyboardRestoreStrategy.UseDefaultKeyboardInstead.rawValue:
            return templateSymbol(KeyboardRestoreStrategy.UseDefaultKeyboardInstead.systemImageName)
        case KeyboardRestoreStrategy.RestorePreviouslyUsedOne.rawValue:
            return templateSymbol(KeyboardRestoreStrategy.RestorePreviouslyUsedOne.systemImageName)
        default:
            return nil
        }
    }

    static func image(forFunctionKeyModeId id: String?) -> NSImage? {
        switch id {
        case FKeyMode.functionKeys.rawValue:
            return customTemplateSymbol(RuleSettingIconStyle.customFnCircleSymbolName) ?? circledSymbolImage("fn")
        case FKeyMode.mediaKeys.rawValue:
            return templateSymbol("play.circle.fill")
        default:
            return nil
        }
    }

    private static func customTemplateSymbol(_ name: String, size: CGFloat = 14) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size - 1, weight: .medium)
        guard let baseImage = NSImage(named: name) else { return nil }
        let symbol = baseImage.withSymbolConfiguration(config) ?? baseImage

        let canvasSize = NSSize(width: size, height: size)
        let image = NSImage(size: canvasSize, flipped: false) { bounds in
            let symbolSize = symbol.size
            let drawRect = NSRect(
                x: (bounds.width - symbolSize.width) / 2,
                y: (bounds.height - symbolSize.height) / 2,
                width: symbolSize.width,
                height: symbolSize.height
            )
            symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func templateSymbol(_ name: String, size: CGFloat = 14) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size - 1, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else { return nil }

        let canvasSize = NSSize(width: size, height: size)
        let image = NSImage(size: canvasSize, flipped: false) { bounds in
            let symbolSize = symbol.size
            let drawRect = NSRect(
                x: (bounds.width - symbolSize.width) / 2,
                y: (bounds.height - symbolSize.height) / 2,
                width: symbolSize.width,
                height: symbolSize.height
            )
            symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func circledSymbolImage(_ name: String, size: CGFloat = 14) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 8.2, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else { return nil }

        let canvasSize = NSSize(width: size, height: size)
        let image = NSImage(size: canvasSize, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)

            context.setFillColor(NSColor.black.cgColor)
            context.fillEllipse(in: bounds.insetBy(dx: 0.25, dy: 0.25))

            let symbolSize = symbol.size
            let drawRect = NSRect(
                x: (bounds.width - symbolSize.width) / 2,
                y: (bounds.height - symbolSize.height) / 2,
                width: symbolSize.width,
                height: symbolSize.height
            )
            symbol.draw(in: drawRect, from: .zero, operation: .destinationOut, fraction: 1.0)

            context.endTransparencyLayer()
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }
}
