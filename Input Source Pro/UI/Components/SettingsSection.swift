import SwiftUI

struct SettingsSection<Content: View, Tips: View>: View {
    let title: String

    let tips: Tips?

    let noI18N: Bool

    let content: Content

    init(title: String, noI18N: Bool = false, tips: Tips? = nil, @ViewBuilder _ content: () -> Content) {
        self.title = title
        self.noI18N = noI18N
        self.tips = tips
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading) {
            if !title.isEmpty || tips != nil {
                HStack {
                    if !title.isEmpty {
                        if #available(macOS 26.0, *) {
                            Text(noI18N ? title : title.i18n())
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(noI18N ? title : title.i18n())
                                .opacity(0.8)
                        }
                    }

                    tips
                }
                .padding(.horizontal)
            }

            if #available(macOS 26.0, *) {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .frame(maxWidth: .infinity)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .frame(maxWidth: .infinity)
                .background(NSColor.background2.color)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(NSColor.border2.color, lineWidth: 1)
                )
            }
        }
    }
}

// Support optional footer
extension SettingsSection where Tips == EmptyView {
    init(title: String, noI18N: Bool = false, @ViewBuilder _ content: () -> Content) {
        self.title = title
        self.noI18N = noI18N
        tips = nil
        self.content = content()
    }
}
