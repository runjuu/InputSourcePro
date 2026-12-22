import SwiftUI

struct BrowserRuleRow: View {
    var isSelected: Bool = false
    var alignIcons: Bool = false
    var activeColumns: RuleActiveIconColumns = RuleActiveIconColumns()

    @ObservedObject var rule: BrowserRule
    @EnvironmentObject var preferencesVM: PreferencesVM

    let imgSize: CGFloat = 16

    var body: some View {
        let displayTitle = rule.displayTitle
        let matchValue = (rule.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: { !rule.disabled },
                set: { isEnabled in
                    preferencesVM.setBrowserRuleDisabled(rule, !isEnabled)
                }
            ))
            .labelsHidden()
            .accessibilityLabel(displayTitle.isEmpty ? "New Rule".i18n() : displayTitle)
            .padding(.top, 1)

            let hasAnyAction = rule.forcedKeyboard != nil
                || rule.hideIndicator
                || rule.forceEnglishPunctuation
                || rule.keyboardRestoreStrategy != nil
                || rule.functionKeyMode != nil
            let hasMissingKeyboard = !(rule.inputSourceId ?? "").isEmpty && rule.forcedKeyboard == nil
            let warningMessage = RuleWarningReason.browserRuleWarning(
                value: rule.value,
                hasConfiguredAction: hasAnyAction,
                hasMissingKeyboard: hasMissingKeyboard
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle.isEmpty ? "New Rule".i18n() : displayTitle)
                    .foregroundColor(displayTitle.isEmpty ? (isSelected ? .primary.opacity(0.7) : .secondary) : .primary)
                    .lineLimit(1)
                    .help(rule.type == .urlRegex && !rule.trimmedFriendlyName.isEmpty ? matchValue : "")

                Text(rule.type.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .foregroundColor(isSelected ? .primary : .accentColor)
                    .background(isSelected ? Color.primary.opacity(0.14) : Color.accentColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .opacity(rule.disabled ? 0.45 : 1.0)

            HStack(spacing: 6) {
                let hasWarning = warningMessage != nil

                RuleIconSlot(isVisible: rule.hideIndicator == true, aligned: alignIcons && activeColumns.hideIndicator) {
                    RuleSettingIcon(
                        systemName: "eye.slash.circle.fill",
                        color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                    .help("Hide Indicator".i18n())
                }

                RuleIconSlot(isVisible: rule.forceEnglishPunctuation == true, aligned: alignIcons && activeColumns.forceEnglishPunctuation) {
                    RuleSettingIcon(
                        systemName: "circle.lefthalf.filled",
                        color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                    .help("Force English Punctuation".i18n())
                }

                RuleIconSlot(isVisible: rule.keyboardRestoreStrategy != nil, aligned: alignIcons && activeColumns.restoreStrategy) {
                    if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                        RuleSettingIcon(
                            systemName: keyboardRestoreStrategy.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                        .help(keyboardRestoreStrategy.name)
                    }
                }

                RuleIconSlot(isVisible: rule.functionKeyMode != nil, aligned: alignIcons && activeColumns.functionKeyMode) {
                    if let functionKeyMode = rule.functionKeyMode {
                        if functionKeyMode == .functionKeys {
                            RuleSettingIcon(
                                circledSystemName: "fn",
                                color: isSelected ? .primary : RuleSettingIconStyle.functionKeysColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                            .help("Use Function Keys".i18n())
                        } else {
                            RuleSettingIcon(
                                circledSystemName: "sun.max",
                                color: isSelected ? .primary : RuleSettingIconStyle.functionKeysColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                            .help("Use Media Keys".i18n())
                        }
                    }
                }

                RuleIconSlot(
                    isVisible: hasWarning && rule.forcedKeyboard != nil,
                    aligned: alignIcons && activeColumns.warningBeforeKeyboard
                ) {
                    RuleWarningIcon(toolTip: warningMessage)
                }

                if let forcedKeyboard = rule.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                        .foregroundColor(.primary)
                        .opacity(isSelected ? 0.92 : 0.85)
                        .frame(width: 22, height: RuleSettingIconStyle.size, alignment: .center)
                        .help(forcedKeyboard.name)
                } else if hasWarning {
                    RuleWarningIcon(toolTip: warningMessage)
                        .frame(
                            width: alignIcons ? activeColumns.trailingSlotWidth : RuleSettingIconStyle.size,
                            height: RuleSettingIconStyle.size,
                            alignment: .center
                        )
                } else if alignIcons && activeColumns.trailingSlotWidth > 0 {
                    Color.clear
                        .frame(width: activeColumns.trailingSlotWidth, height: RuleSettingIconStyle.size)
                }
            }
            .fixedSize()
            .opacity(rule.disabled ? 0.45 : 1.0)
        }
        .padding(.vertical, 2)
    }
}
