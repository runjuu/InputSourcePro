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

            VStack(alignment: .leading, spacing: 3) {
                Text(rule.value ?? "")
                    .lineLimit(1)

                Text(rule.type.name)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .foregroundColor(isSelected ? .white : .accentColor)
                    .background(isSelected ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                if rule.hideIndicator == true {
                    RuleSettingIcon(systemName: "eye.slash.circle.fill", color: isSelected ? .primary : .gray)
                        .opacity(0.75)
                }

                if rule.forceEnglishPunctuation == true {
                    RuleSettingIcon(systemName: "circle.lefthalf.filled", color: isSelected ? .primary : .orange)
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

                if let forcedKeyboard = rule.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                        .foregroundColor(isSelected ? .white : .primary)
                        .opacity(isSelected ? 0.95 : 0.75)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
