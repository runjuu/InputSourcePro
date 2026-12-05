import SwiftUI

struct BrowserRuleRow: View {
    var isSelected: Bool = false

    @ObservedObject var rule: BrowserRule
    @EnvironmentObject var preferencesVM: PreferencesVM

    let imgSize: CGFloat = 16

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: { !rule.disabled },
                set: { isEnabled in
                    preferencesVM.setBrowserRuleDisabled(rule, !isEnabled)
                }
            ))
            .labelsHidden()
            .padding(.top, 1)

            let displayValue = (rule.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasAnyAction = rule.forcedKeyboard != nil
                || rule.hideIndicator
                || rule.forceEnglishPunctuation
                || rule.keyboardRestoreStrategy != nil
                || rule.functionKeyMode != nil

            VStack(alignment: .leading, spacing: 3) {
                Text(displayValue.isEmpty ? "New Rule".i18n() : displayValue)
                    .foregroundColor(displayValue.isEmpty ? (isSelected ? .primary.opacity(0.7) : .secondary) : .primary)
                    .lineLimit(1)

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

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                if rule.hideIndicator == true {
                    RuleSettingIcon(
                        systemName: "eye.slash.circle.fill",
                        color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                if rule.forceEnglishPunctuation == true {
                    RuleSettingIcon(
                        systemName: "circle.lefthalf.filled",
                        color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                    RuleSettingIcon(
                        systemName: keyboardRestoreStrategy.systemImageName,
                        color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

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

                if displayValue.isEmpty || !hasAnyAction {
                    RuleSettingIcon(
                        systemName: "exclamationmark.triangle.fill",
                        color: isSelected ? .primary : Color(red: 1.0, green: 0.84, blue: 0.0)
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                if let forcedKeyboard = rule.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                        .foregroundColor(.primary)
                        .opacity(isSelected ? 0.92 : 0.85)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
