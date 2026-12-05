import SwiftUI

struct TerminalRuleRow: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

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
                    .opacity(0.7)
            }

            if let forcedKeyboard = rule.forcedKeyboard {
                InputSourceIconView(inputSource: forcedKeyboard, height: imgSize)
                    .opacity(0.75)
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
