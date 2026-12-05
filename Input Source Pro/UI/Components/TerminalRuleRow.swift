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

            if rule.forcedKeyboard == nil {
                // Its keyboard is not installed: the rule applies nothing until one is picked.
                SwiftUI.Image(systemName: "exclamationmark.triangle")
                    .foregroundColor(isSelected ? .white.opacity(0.85) : .secondary)
            }

            if let forcedKeyboard = rule.forcedKeyboard {
                InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                    .foregroundColor(isSelected ? .white : .primary)
                    .opacity(isSelected ? 0.95 : 0.75)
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
