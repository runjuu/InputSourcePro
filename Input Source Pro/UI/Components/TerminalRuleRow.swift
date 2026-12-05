import SwiftUI

struct TerminalRuleRow: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    var isSelected: Bool = false
    let rule: TerminalRule

    let imgSize: CGFloat = 16

    var body: some View {
        HStack {
            Toggle("", isOn: isEnabled)
                .labelsHidden()

            Text(rule.program)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 6) {
                if rule.hideIndicator {
                    RuleSettingIcon(systemName: "eye.slash.circle.fill", color: isSelected ? .primary : .gray)
                        .opacity(isSelected ? 0.92 : 0.85)
                }

                if rule.forceEnglishPunctuation {
                    RuleSettingIcon(systemName: "circle.lefthalf.filled", color: isSelected ? .primary : .orange)
                        .opacity(isSelected ? 0.92 : 0.85)
                }

                if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                    let color: Color = {
                        switch keyboardRestoreStrategy {
                        case .UseDefaultKeyboardInstead:
                            return isSelected ? .primary : .green
                        case .RestorePreviouslyUsedOne:
                            return isSelected ? .primary : .blue
                        }
                    }()
                    RuleSettingIcon(systemName: keyboardRestoreStrategy.systemImageName, color: color)
                        .opacity(isSelected ? 0.92 : 0.85)
                }

                if let functionKeyMode = rule.functionKeyMode {
                    if functionKeyMode == .functionKeys {
                        RuleSettingIcon(circledSystemName: "fn", color: isSelected ? .primary : .indigo)
                            .opacity(isSelected ? 0.92 : 0.85)
                    } else {
                        RuleSettingIcon(systemName: "play.circle.fill", color: isSelected ? .primary : .purple)
                            .opacity(isSelected ? 0.92 : 0.85)
                    }
                }

                if rule.forcedKeyboard == nil {
                    // Its keyboard is not installed: the rule applies nothing until one is picked.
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
