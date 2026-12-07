import SwiftUI

struct TerminalRuleRow: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    var isSelected: Bool = false
    var alignIcons: Bool = false
    var activeColumns: RuleActiveIconColumns = RuleActiveIconColumns()
    let rule: TerminalRule

    let imgSize: CGFloat = 16

    var body: some View {
        let displayProgram = rule.program.trimmingCharacters(in: .whitespacesAndNewlines)

        HStack {
            Toggle("", isOn: isEnabled)
                .labelsHidden()
                .accessibilityLabel(displayProgram.isEmpty ? "New Rule".i18n() : displayProgram)

            Text(displayProgram.isEmpty ? "New Rule".i18n() : displayProgram)
                .foregroundColor(displayProgram.isEmpty ? (isSelected ? .primary.opacity(0.7) : .secondary) : .primary)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 6) {
                let hasAnyAction = rule.forcedKeyboard != nil
                    || rule.hideIndicator
                    || rule.forceEnglishPunctuation
                    || rule.keyboardRestoreStrategy != nil
                    || rule.functionKeyMode != nil
                let hasMissingKeyboard = rule.inputSourceId != nil && rule.forcedKeyboard == nil
                let hasWarning = displayProgram.isEmpty || hasMissingKeyboard || !hasAnyAction

                RuleIconSlot(isVisible: rule.hideIndicator, aligned: alignIcons && activeColumns.hideIndicator) {
                    RuleSettingIcon(
                        systemName: "eye.slash.circle.fill",
                        color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                RuleIconSlot(isVisible: rule.forceEnglishPunctuation, aligned: alignIcons && activeColumns.forceEnglishPunctuation) {
                    RuleSettingIcon(
                        systemName: "circle.lefthalf.filled",
                        color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                RuleIconSlot(isVisible: rule.keyboardRestoreStrategy != nil, aligned: alignIcons && activeColumns.restoreStrategy) {
                    if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                        RuleSettingIcon(
                            systemName: keyboardRestoreStrategy.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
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
                        } else {
                            RuleSettingIcon(
                                systemName: "play.circle.fill",
                                color: isSelected ? .primary : RuleSettingIconStyle.functionKeysColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                        }
                    }
                }

                RuleIconSlot(
                    isVisible: hasWarning && rule.forcedKeyboard != nil,
                    aligned: alignIcons && activeColumns.warningBeforeKeyboard
                ) {
                    RuleWarningIcon()
                }

                if let forcedKeyboard = rule.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                        .foregroundColor(.primary)
                        .opacity(isSelected ? 0.92 : 0.85)
                        .frame(width: 22, height: RuleSettingIconStyle.size, alignment: .center)
                } else if hasWarning {
                    RuleWarningIcon()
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
        }
    }

    var isEnabled: Binding<Bool> {
        Binding(
            get: { !rule.disabled },
            set: { isEnabled in
                var rule = rule
                rule.disabled = !isEnabled
                preferencesVM.saveTerminalRule(rule)
            }
        )
    }
}
