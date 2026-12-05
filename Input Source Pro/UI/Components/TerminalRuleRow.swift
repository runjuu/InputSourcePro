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
                        .opacity(0.75)
                }

                if rule.forceEnglishPunctuation {
                    RuleSettingIcon(systemName: "square.lefthalf.filled", color: isSelected ? .primary : .orange)
                        .opacity(0.75)
                }

                if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                    let symbolName = keyboardRestoreStrategy.systemImageName
                    let color: Color = {
                        switch symbolName {
                        case "d.circle.fill", "d.square.fill":
                            return isSelected ? .primary : .green
                        case "arrow.uturn.left.circle.fill":
                            return isSelected ? .primary : .blue
                        default:
                            return .primary
                        }
                    }()
                    RuleSettingIcon(systemName: symbolName, color: color)
                        .opacity(isSelected ? 0.7 : 1.0)
                }

                if let functionKeyMode = rule.functionKeyMode {
                    let systemName = functionKeyMode == .functionKeys ? "keyboard" : "sun.max"
                    RuleSettingIcon(systemName: systemName)
                        .opacity(0.7)
                }

                if rule.forcedKeyboard == nil {
                    // Its keyboard is not installed: the rule applies nothing until one is picked.
                    RuleSettingIcon(
                        systemName: "exclamationmark.triangle.fill",
                        color: Color(red: 1.0, green: 0.84, blue: 0.0)
                    )
                }

                if let forcedKeyboard = rule.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                        .foregroundColor(isSelected ? .white : .primary)
                        .opacity(isSelected ? 0.95 : 0.75)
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
