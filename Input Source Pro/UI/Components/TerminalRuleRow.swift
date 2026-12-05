import SwiftUI

struct TerminalRuleRow: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    var isSelected: Bool = false
    let rule: TerminalRule
    var columns: RuleIconColumns = .init()

    let imgSize: CGFloat = 16

    static func isIncomplete(_ rule: TerminalRule) -> Bool {
        let displayProgram = rule.program.trimmingCharacters(in: .whitespacesAndNewlines)
        return displayProgram.isEmpty || rule.forcedKeyboard == nil
    }

    var body: some View {
        let displayProgram = rule.program.trimmingCharacters(in: .whitespacesAndNewlines)
        let isIncomplete = Self.isIncomplete(rule)

        HStack {
            Toggle("", isOn: isEnabled)
                .labelsHidden()

            Text(displayProgram.isEmpty ? "New Rule".i18n() : displayProgram)
                .foregroundColor(displayProgram.isEmpty ? (isSelected ? .primary.opacity(0.7) : .secondary) : .primary)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 6) {
                if columns.showIndicator {
                    RuleIconSlot(isVisible: rule.hideIndicator) {
                        RuleSettingIcon(
                            systemName: "eye.slash.circle.fill",
                            color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                    }
                }

                if columns.showPunctuation {
                    RuleIconSlot(isVisible: rule.forceEnglishPunctuation) {
                        RuleSettingIcon(
                            systemName: "circle.lefthalf.filled",
                            color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                    }
                }

                if columns.showRestoreStrategy {
                    RuleIconSlot(isVisible: rule.keyboardRestoreStrategy != nil) {
                        if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                            RuleSettingIcon(
                                systemName: keyboardRestoreStrategy.systemImageName,
                                color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                        }
                    }
                }

                if columns.showFunctionKeys {
                    RuleIconSlot(isVisible: rule.functionKeyMode != nil) {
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
                }

                if columns.showWarning {
                    RuleIconSlot(isVisible: isIncomplete) {
                        // Its keyboard is not installed or process name is empty.
                        RuleSettingIcon(
                            systemName: "exclamationmark.triangle.fill",
                            color: isSelected ? .primary : Color(red: 1.0, green: 0.84, blue: 0.0)
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                    }
                }

                if columns.showForcedKeyboard {
                    RuleIconSlot(
                        isVisible: rule.forcedKeyboard != nil,
                        width: RuleSettingIconStyle.keyboardSlotWidth,
                        height: imgSize
                    ) {
                        if let forcedKeyboard = rule.forcedKeyboard {
                            InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                                .foregroundColor(.primary)
                                .opacity(isSelected ? 0.92 : 0.85)
                        }
                    }
                }
            }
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
