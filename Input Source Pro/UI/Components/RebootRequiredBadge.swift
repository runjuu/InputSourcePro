import SwiftUI

struct RebootRequiredBadge: View {
    let isRequired: Bool

    var body: some View {
        Text("System Reboot Required".i18n())
            .font(.footnote)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.orange.opacity(0.18))
            .foregroundColor(.primary)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.orange.opacity(0.35), lineWidth: 0.5)
            )
            .fixedSize()
            .opacity(isRequired ? 1 : 0)
            .accessibilityHidden(!isRequired)
    }
}
