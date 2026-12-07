import AppKit
import SwiftUI

enum RuleSettingIconStyle {
    static let size: CGFloat = 16
    static let customFnCircleSymbolName = "custom.fn.circle.fill"
    static let indicatorColor: Color = .gray
    static let punctuationColor: Color = .orange
    static let restoreStrategyColor: Color = .blue
    static let functionKeysColor: Color = .purple
    static let warningPrimaryColor: Color = Color.black.opacity(0.85)
    static let warningSecondaryColor: Color = .yellow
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

struct RuleWarningIcon: View {
    var body: some View {
        SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
            .font(RuleSettingIconStyle.imageFont)
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                RuleSettingIconStyle.warningPrimaryColor,
                RuleSettingIconStyle.warningSecondaryColor
            )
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
    var warningBeforeKeyboard: Bool = false
    var forcedKeyboard: Bool = false
    var warningOnly: Bool = false

    var trailingSlotWidth: CGFloat {
        if forcedKeyboard { return 22 }
        if warningOnly { return RuleSettingIconStyle.size }
        return 0
    }

    var alignedColumnsWidth: CGFloat {
        var widths: [CGFloat] = []
        if hideIndicator { widths.append(RuleSettingIconStyle.size) }
        if forceEnglishPunctuation { widths.append(RuleSettingIconStyle.size) }
        if restoreStrategy { widths.append(RuleSettingIconStyle.size) }
        if functionKeyMode { widths.append(RuleSettingIconStyle.size) }
        if warningBeforeKeyboard { widths.append(RuleSettingIconStyle.size) }
        if trailingSlotWidth > 0 { widths.append(trailingSlotWidth) }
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
    @Published var appSearchQuery = ""
    @Published var browserSearchQuery = ""
    @Published var terminalSearchQuery = ""
}

enum RuleSearchFilter {
    static func matches(query: String, fields: [String?]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let tokens = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return true }

        let nonEmptyFields = fields.compactMap { field -> String? in
            guard let field, !field.isEmpty else { return nil }
            return field
        }
        guard !nonEmptyFields.isEmpty else { return false }

        return tokens.allSatisfy { token in
            nonEmptyFields.contains { $0.localizedStandardContains(token) }
        }
    }
}

enum RuleDeletionPolicy {
    static func requiresConfirmation(count: Int) -> Bool {
        count > 1
    }
}

struct RuleSearchBar: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SwiftUI.Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .accessibilityLabel(placeholder)

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        SwiftUI.Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear Search".i18n())
                    .accessibilityLabel("Clear Search".i18n())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .onExitCommand {
                if !text.isEmpty {
                    text = ""
                }
            }
        }
        .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))
    }
}

struct RuleListEmptyState: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 8) {
            SwiftUI.Image(systemName: systemImage)
                .font(.system(size: 24))
                .foregroundStyle(.tertiary)

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 200)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        let sampleBar = RuleListBottomBar(
            onAdd: {},
            onRemove: {},
            isRemoveDisabled: false
        ) {
            SamplePullDownPopUp(title: "Add Running Apps".i18n())
                .fixedSize()
        }
        let measured = ceil(NSHostingView(rootView: sampleBar).fittingSize.width)
        return min(max(measured + 8, 220), 380)
    }()

    static let bottomBarHeight: CGFloat = {
        let samplePopUp = NSPopUpButton(frame: .zero, pullsDown: true)
        samplePopUp.addItem(withTitle: "Add Running Apps".i18n())
        return max(44, ceil(samplePopUp.fittingSize.height) + 20)
    }()
}

private struct SamplePullDownPopUp: NSViewRepresentable {
    let title: String

    func makeNSView(context _: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.addItem(withTitle: title)
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context _: Context) {
        if nsView.numberOfItems == 0 {
            nsView.addItem(withTitle: title)
        } else {
            nsView.item(at: 0)?.title = title
        }
    }
}

struct RuleListBottomBar<TrailingContent: View>: View {
    let onAdd: () -> Void
    let onRemove: () -> Void
    let isRemoveDisabled: Bool
    var addLabel: String = "Add".i18n()
    var removeLabel: String = "Remove".i18n()
    @ViewBuilder let trailingContent: () -> TrailingContent

    init(
        onAdd: @escaping () -> Void,
        onRemove: @escaping () -> Void,
        isRemoveDisabled: Bool,
        addLabel: String = "Add".i18n(),
        removeLabel: String = "Remove".i18n(),
        @ViewBuilder trailingContent: @escaping () -> TrailingContent = { EmptyView() }
    ) {
        self.onAdd = onAdd
        self.onRemove = onRemove
        self.isRemoveDisabled = isRemoveDisabled
        self.addLabel = addLabel
        self.removeLabel = removeLabel
        self.trailingContent = trailingContent
    }

    var body: some View {
        HStack(spacing: 5) {
            Button(action: onAdd) {
                SwiftUI.Image(systemName: "plus")
                    .frame(width: 14, height: 14)
            }
            .fixedSize()
            .help(addLabel)
            .accessibilityLabel(addLabel)

            Button(action: onRemove) {
                SwiftUI.Image(systemName: "minus")
                    .frame(width: 14, height: 14)
            }
            .fixedSize()
            .disabled(isRemoveDisabled)
            .help(removeLabel)
            .accessibilityLabel(removeLabel)

            trailingContent()

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: RuleSplitMetrics.bottomBarHeight)
    }
}

struct InputMonitoringPermissionBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)

                Text("This feature requires input monitoring permission to work".i18n())
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Open Permission Settings".i18n()) {
                    NSWorkspace.shared.openInputMonitoringPreferences()
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
        .padding(.top, 8)
    }
}

struct RuleDetailEmptyState: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            SwiftUI.Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)

            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .padding(.top, 4)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
