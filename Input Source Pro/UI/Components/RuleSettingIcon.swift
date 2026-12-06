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

struct RuleActiveIconColumns: Equatable {
    var hideIndicator: Bool = false
    var forceEnglishPunctuation: Bool = false
    var restoreStrategy: Bool = false
    var functionKeyMode: Bool = false
    var forcedKeyboard: Bool = false

    var alignedColumnsWidth: CGFloat {
        var widths: [CGFloat] = []
        if hideIndicator { widths.append(RuleSettingIconStyle.size) }
        if forceEnglishPunctuation { widths.append(RuleSettingIconStyle.size) }
        if restoreStrategy { widths.append(RuleSettingIconStyle.size) }
        if functionKeyMode { widths.append(RuleSettingIconStyle.size) }
        if forcedKeyboard { widths.append(22) }
        guard !widths.isEmpty else { return 0 }
        return widths.reduce(0, +) + CGFloat(widths.count - 1) * 6
    }

    func shouldAlign(inListWidth listWidth: CGFloat, minContentWidth: CGFloat = 170) -> Bool {
        listWidth >= minContentWidth + alignedColumnsWidth
    }
}

@MainActor
final class RulesLayoutState: ObservableObject {
    @Published var rulesListWidth: CGFloat = 270
}

@MainActor
final class RulesSelectionState: ObservableObject {
    @Published var selectedApps = Set<AppRule>()
    @Published var selectedBrowserRules = Set<BrowserRule>()
    @Published var selectedTerminalRuleIds = Set<UUID>()
    @Published var pendingBrowserPermission: Browser? = nil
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

@MainActor
enum RuleSplitMetrics {
    static let rulesListMinWidth: CGFloat = max(appRulesLeftMinWidth, browserRulesLeftMinWidth, terminalRulesLeftMinWidth)

    static let browserRulesLeftMinWidth: CGFloat = {
        let badgeFont = NSFont.systemFont(ofSize: 10, weight: .medium)
        let maxBadgeWidth = BrowserRuleType.allCases
            .map { ceil(($0.name as NSString).size(withAttributes: [.font: badgeFont]).width) + 10 }
            .max() ?? 90
        // Checkbox (18) + spacing (8) + badge + spacing (8) + 2 compact icons (44) + row insets (36)
        return min(max(maxBadgeWidth + 18 + 8 + 8 + 44 + 36, 220), 280)
    }()

    static let terminalRulesLeftMinWidth: CGFloat = 200

    private static let cachedDetailMinWidth: CGFloat = computeDetailMinWidth(includeBrowserMatchRow: false)
    private static let cachedBrowserDetailMinWidth: CGFloat = computeDetailMinWidth(includeBrowserMatchRow: true)

    static func detailMinWidth(includeBrowserMatchRow: Bool = false) -> CGFloat {
        includeBrowserMatchRow ? cachedBrowserDetailMinWidth : cachedDetailMinWidth
    }

    private static func computeDetailMinWidth(includeBrowserMatchRow: Bool) -> CGFloat {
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

    static let appRulesLeftMinWidth: CGFloat = {
        let samplePopUp = NSPopUpButton(frame: .zero, pullsDown: true)
        samplePopUp.addItem(withTitle: "Add Running Apps".i18n())
        let popUpWidth = ceil(samplePopUp.fittingSize.width)
        // Two icon buttons (~36pt each on macOS 26) + HStack spacing (10) + outer padding (20) + safety (4)
        return min(max(popUpWidth + 72 + 10 + 20 + 4, 220), 360)
    }()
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
