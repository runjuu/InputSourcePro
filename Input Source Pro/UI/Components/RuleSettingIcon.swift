import AppKit
import SwiftUI

enum RuleSettingIconStyle {
    static let size: CGFloat = 16
    static let customFnCircleSymbolName = "custom.fn.circle.fill"
    static let indicatorColor: Color = .secondary
    static let punctuationColor: Color = .orange
    static let restoreStrategyColor: Color = .teal
    static let functionKeysColor: Color = .indigo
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
    var toolTip: String? = nil

    var body: some View {
        let icon = SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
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
        if let toolTip, !toolTip.isEmpty {
            icon.help(toolTip)
        } else {
            icon
        }
    }
}

enum RuleWarningReason {
    static func browserRuleWarning(
        value: String?,
        hasConfiguredAction: Bool,
        hasMissingKeyboard: Bool
    ) -> String? {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Match pattern is empty.".i18n()
        }
        if hasMissingKeyboard {
            return "Selected input source is unavailable.".i18n()
        }
        if !hasConfiguredAction {
            return "No actions configured for this rule.".i18n()
        }
        return nil
    }

    static func terminalRuleWarning(
        program: String,
        hasConfiguredAction: Bool,
        hasMissingKeyboard: Bool
    ) -> String? {
        let trimmed = program.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Process name is empty.".i18n()
        }
        if hasMissingKeyboard {
            return "Selected input source is unavailable.".i18n()
        }
        if !hasConfiguredAction {
            return "No actions configured for this rule.".i18n()
        }
        return nil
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
    @Published var focusPrimaryFieldNonce: Int = 0
    @Published var openBrowserTogglesNonce: Int = 0
    @Published var openTerminalTogglesNonce: Int = 0

    // SwiftUI keeps offscreen rows selected in the old table when Add replaces the selection.
    private(set) var appListID = UUID()
    private(set) var browserListID = UUID()
    private(set) var terminalListID = UUID()

    func selectAddedApps(_ apps: Set<AppRule>) {
        appListID = UUID()
        selectedApps = apps
    }

    func selectAddedBrowserRule(_ rule: BrowserRule) {
        browserListID = UUID()
        selectedBrowserRules = [rule]
    }

    func selectAddedTerminalRule(_ id: UUID) {
        terminalListID = UUID()
        selectedTerminalRuleIds = [id]
    }
}

@MainActor
final class RuleListSnapshot {
    private lazy var sources = InputSource.sources

    func keyboard(for id: String?) -> InputSource? {
        guard let id, !id.isEmpty else { return nil }
        return InputSource.resolvePersistedIdentifier(id, in: sources)
    }

    func warning(for rule: BrowserRule) -> String? {
        let hasMissingKeyboard = !(rule.inputSourceId ?? "").isEmpty && rule.forcedKeyboard(in: sources) == nil
        return RuleWarningReason.browserRuleWarning(
            value: rule.value,
            hasConfiguredAction: rule.hasConfiguredAction(in: sources),
            hasMissingKeyboard: hasMissingKeyboard
        )
    }

    func warning(for rule: TerminalRule) -> String? {
        let keyboard = keyboard(for: rule.inputSourceId)
        let hasAnyAction = keyboard != nil
            || rule.hideIndicator
            || rule.forceEnglishPunctuation
            || rule.keyboardRestoreStrategy != nil
            || rule.functionKeyMode != nil
        return RuleWarningReason.terminalRuleWarning(
            program: rule.program,
            hasConfiguredAction: hasAnyAction,
            hasMissingKeyboard: !(rule.inputSourceId ?? "").isEmpty && keyboard == nil
        )
    }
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
        let checkboxWidth: CGFloat = 18
        let spacing: CGFloat = 8
        let rowInsets: CGFloat = 36
        let icons = RuleActiveIconColumns(hideIndicator: true, forcedKeyboard: true)
        let rowWidth = checkboxWidth + maxBadgeWidth + icons.alignedColumnsWidth + 2 * spacing + rowInsets
        return min(max(rowWidth, 220), 280)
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

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .frame(height: RuleSplitMetrics.bottomBarHeight)
    }
}

struct RuleDetailContextHeader<Icon: View, Subtitle: View>: View {
    let title: String
    var isDisabled: Bool = false
    var iconSize: CGFloat = 32
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let subtitle: () -> Subtitle

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            icon()
                .frame(width: iconSize, height: iconSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)

                subtitle()
            }

            Spacer(minLength: 8)

            if isDisabled {
                Text("Disabled".i18n())
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14))
                    .clipShape(Capsule())
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }
}

struct RuleDetailMultiSelectHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                SwiftUI.Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }
}

struct RuleWarningBanner<TrailingContent: View>: View {
    let message: String
    @ViewBuilder let trailingContent: () -> TrailingContent

    init(
        message: String,
        @ViewBuilder trailingContent: @escaping () -> TrailingContent = { EmptyView() }
    ) {
        self.message = message
        self.trailingContent = trailingContent
    }

    var body: some View {
        HStack(spacing: 8) {
            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)

            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            trailingContent()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
    }
}

struct RulePrerequisiteBanner<TrailingContent: View>: View {
    let message: String
    @ViewBuilder let trailingContent: () -> TrailingContent

    var body: some View {
        HStack(spacing: 6) {
            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundColor(.orange)

            Text(message)
                .font(.caption)
                .foregroundColor(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            trailingContent()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .border(width: 1, edges: [.bottom], color: Color.orange.opacity(0.25))
    }
}

struct PunctuationPermissionBanner: View {
    @ObservedObject var permissions: PermissionsVM

    var body: some View {
        if !permissions.isAccessibilityEnabled || !permissions.isInputMonitoringEnabled {
            VStack(alignment: .leading, spacing: 10) {
                if !permissions.isAccessibilityEnabled {
                    guidance(
                        "Open Accessibility Settings, find \"Input Source Pro\" in the list and enable the toggle.".i18n(),
                        button: "Open Accessibility Settings".i18n(),
                        action: { NSWorkspace.shared.openAccessibilityPreferences() }
                    )
                }
                if !permissions.isInputMonitoringEnabled {
                    guidance(
                        "This feature requires input monitoring permission to work".i18n(),
                        button: "Open Input Monitoring Settings".i18n(),
                        action: { NSWorkspace.shared.openInputMonitoringPreferences() }
                    )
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

    @ViewBuilder
    private func guidance(_ message: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button(button, action: action)
            .frame(maxWidth: .infinity, alignment: .trailing)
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
    func reconcileRuleSelection<ID: Hashable>(
        _ selection: Binding<Set<ID>>,
        visible: [ID],
        listID: UUID,
        editor: RuleListEditor,
        query: String,
        selectionQuery: Binding<String?>
    ) -> some View {
        func reconcile(_ ids: [ID], selectFirst: Bool) {
            var selected = selection.wrappedValue.intersection(ids)
            if selectFirst, selected.isEmpty, let first = ids.first {
                selected.insert(first)
            }
            if selection.wrappedValue != selected {
                selection.wrappedValue = selected
            }
        }

        return ScrollViewReader { proxy in
            self.background(editor)
                .onAppear {
                    reconcile(visible, selectFirst: true)
                    selectionQuery.wrappedValue = query
                }
                .onChange(of: query) { selectionQuery.wrappedValue = $0 }
                .onChange(of: visible) { reconcile($0, selectFirst: false) }
                .onChange(of: listID) { _ in editor.revealSelection(selection, in: proxy) }
        }
    }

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
