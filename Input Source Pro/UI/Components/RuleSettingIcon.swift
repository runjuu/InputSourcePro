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

@MainActor
final class RulesSelectionState: ObservableObject {
    @Published var selectedApps = Set<AppRule>()
    @Published var selectedBrowserRules = Set<BrowserRule>()
    @Published var selectedTerminalRuleIds = Set<UUID>()
    @Published var rulesListWidth: CGFloat = 270

    var alignRuleIcons: Bool {
        rulesListWidth >= 300
    }
}

struct RuleIconSlot<Content: View>: View {
    let isVisible: Bool
    let aligned: Bool
    var width: CGFloat = RuleSettingIconStyle.size
    @ViewBuilder let content: () -> Content

    var body: some View {
        if isVisible {
            content()
                .frame(width: width, height: RuleSettingIconStyle.size, alignment: .center)
        } else if aligned {
            Color.clear
                .frame(width: width, height: RuleSettingIconStyle.size)
        }
    }
}

enum RuleSplitMetrics {
    static let bottomToggleBarHeight: CGFloat = 38

    static var browserRulesLeftMinWidth: CGFloat {
        let badgeFont = NSFont.systemFont(ofSize: 10, weight: .medium)
        let maxBadgeWidth = BrowserRuleType.allCases
            .map { ceil(($0.name as NSString).size(withAttributes: [.font: badgeFont]).width) + 10 }
            .max() ?? 90
        // Checkbox (18) + spacing (8) + badge + spacing (8) + 2 compact icons (44) + row insets (36)
        return min(max(maxBadgeWidth + 18 + 8 + 8 + 44 + 36, 220), 280)
    }

    static let terminalRulesLeftMinWidth: CGFloat = 200

    static func detailMinWidth(includeBrowserMatchRow: Bool = false) -> CGFloat {
        let regularFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let mediumFont = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let badgeFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

        func textWidth(_ string: String, font: NSFont) -> CGFloat {
            ceil((string as NSString).size(withAttributes: [.font: font]).width)
        }

        let titleWidths: [CGFloat] = [
            textWidth("Default Keyboard".i18n(), font: mediumFont),
            textWidth("Function Keys".i18n(), font: mediumFont),
            textWidth("Keyboard Restore Strategy".i18n(), font: mediumFont),
            textWidth("Indicator".i18n(), font: mediumFont),
            textWidth("Process Name".i18n(), font: mediumFont),
            textWidth("Match".i18n(), font: mediumFont),
        ]

        let checkboxWidths: [CGFloat] = [
            ceil(NSButton(checkboxWithTitle: "Hide Indicator".i18n(), target: nil, action: nil).fittingSize.width),
            ceil(NSButton(checkboxWithTitle: "Force English Punctuation".i18n(), target: nil, action: nil).fittingSize.width),
        ]

        let punctuationHeaderWidth =
            textWidth("Punctuation".i18n(), font: mediumFont)
            + 8
            + textWidth("Enhanced Mode Required".i18n(), font: badgeFont)
            + 14

        var candidates = titleWidths + checkboxWidths + [punctuationHeaderWidth]

        if includeBrowserMatchRow {
            let samplePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
            for ruleType in BrowserRuleType.allCases {
                samplePopUp.addItem(withTitle: ruleType.name)
            }
            let ruleTypePopUpWidth = ceil(samplePopUp.fittingSize.width)
            let ruleTypeRowWidth =
                textWidth("Rule Type".i18n() + ":", font: regularFont)
                + 8
                + ruleTypePopUpWidth
                + 8
                + 22
            candidates.append(ruleTypeRowWidth)
        }

        let maxContentWidth = candidates.max() ?? 148
        return min(max(maxContentWidth + 36, 190), 400)
    }

    static var appRulesLeftMinWidth: CGFloat {
        let samplePopUp = NSPopUpButton(frame: .zero, pullsDown: true)
        samplePopUp.addItem(withTitle: "Add Running Apps".i18n())
        let popUpWidth = ceil(samplePopUp.fittingSize.width)
        // Two icon buttons (~36pt each on macOS 26) + HStack spacing (10) + outer padding (20) + safety (4)
        return min(max(popUpWidth + 72 + 10 + 20 + 4, 220), 360)
    }
}

struct RulesSplitView<Left: View, Right: View>: View {
    let leftMinWidth: CGFloat
    let rightMinWidth: CGFloat
    let idealLeftWidth: CGFloat
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right

    @State private var leftWidth: CGFloat?
    @State private var dragStartLeftWidth: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let totalWidth = proxy.size.width
            let maxLeftWidth = max(leftMinWidth, totalWidth - rightMinWidth - 1)
            let resolvedLeftWidth = min(
                max(leftWidth ?? idealLeftWidth, leftMinWidth),
                maxLeftWidth
            )

            HStack(spacing: 0) {
                left()
                    .frame(width: resolvedLeftWidth, alignment: .leading)
                    .frame(maxHeight: .infinity)

                Rectangle()
                    .fill(Color(NSColor.gridColor))
                    .frame(width: 1)
                    .overlay(
                        Color.clear
                            .frame(width: 7)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    NSCursor.resizeLeftRight.push()
                                } else {
                                    NSCursor.pop()
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named("RulesSplitView"))
                                    .onChanged { value in
                                        let baseWidth = dragStartLeftWidth ?? resolvedLeftWidth
                                        if dragStartLeftWidth == nil {
                                            dragStartLeftWidth = resolvedLeftWidth
                                        }
                                        let proposed = baseWidth + value.translation.width
                                        leftWidth = min(max(proposed, leftMinWidth), maxLeftWidth)
                                    }
                                    .onEnded { _ in
                                        dragStartLeftWidth = nil
                                    }
                            )
                    )

                right()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .coordinateSpace(name: "RulesSplitView")
        }
    }
}

extension View {
    @ViewBuilder
    func hideRuleListScrollBackground() -> some View {
        if #available(macOS 13.0, *) {
            scrollContentBackground(.hidden)
        } else {
            self
        }
    }

    @ViewBuilder
    func scrollBounceBehaviorBasedOnSize() -> some View {
        if #available(macOS 13.3, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }
}

struct RulesCardContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                content()
                    .background(Color.settingsCardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.settingsCardBorder, lineWidth: 1)
                    )
            } else {
                content()
                    .background(NSColor.background2.color)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(NSColor.border2.color, lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}
