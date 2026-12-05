import SwiftUI

struct BrowserRuleRow: View {
    var isSelected: Bool = false

    @ObservedObject var rule: BrowserRule

    let imgSize: CGFloat = 16

    var body: some View {
        HStack(spacing: 8) {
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
                    Image(systemName: "eye.slash.circle.fill")
                        .foregroundColor(isSelected ? .white.opacity(0.85) : .secondary)
                        .frame(width: imgSize, height: imgSize)
                }

                if let keyboardRestoreStrategy = rule.keyboardRestoreStrategy {
                    let symbolName = keyboardRestoreStrategy.systemImageName
                    let color: Color = {
                        switch symbolName {
                        case "d.circle.fill", "d.square.fill":
                            return isSelected ? .white.opacity(0.85) : .green
                        case "arrow.uturn.left.circle.fill":
                            return isSelected ? .white.opacity(0.85) : .blue
                        default:
                            return isSelected ? .white.opacity(0.85) : .primary
                        }
                    }()
                    Image(systemName: symbolName)
                        .foregroundColor(color)
                        .frame(width: imgSize, height: imgSize)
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
