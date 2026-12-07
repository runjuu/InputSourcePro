import SwiftUI

struct AboutSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                SettingsSection(title: "") {
                    PromotionBadge()
                }

                SettingsSection(title: "Find Us") {
                    AboutLinkRow(
                        title: "Website".i18n(),
                        valueText: URL.website.absoluteString,
                        copyValue: URL.website.absoluteString,
                        onOpen: { URL.website.open() }
                    )
                    SettingsRowDivider()

                    AboutLinkRow(
                        title: "Twitter",
                        valueText: "@runjuuu",
                        copyValue: URL.twitter.absoluteString,
                        onOpen: { URL.twitter.open() }
                    )
                    SettingsRowDivider()

                    AboutLinkRow(
                        title: "Email",
                        valueText: URL.emailString,
                        copyValue: URL.emailString,
                        onOpen: { URL.email.open() }
                    )
                }

                SettingsSection(title: "") {
                    FeedbackButton()
                }

                SettingsSection(title: "Also by Runju") {
                    RefinePromotionCard()
                }

                SettingsSection(title: "Privacy") {
                    HStack {
                        Text("Privacy Content".i18n())
                            .multilineTextAlignment(.leading)
                            .padding()
                            .opacity(0.8)

                        Spacer(minLength: 0)
                    }
                }
            }
            .padding()
            .padding(.bottom)
        }
        .settingsScrollBackground()
    }

    private var headerCard: some View {
        HStack(spacing: 16) {
            SwiftUI.Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text("Input Source Pro")
                    .font(.title2.weight(.semibold))

                Text("Version \(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
                    .font(.callout)
                    .foregroundColor(.secondary)

                Text("Created by Runju & Die2")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
    }
}

private struct AboutLinkRow: View {
    let title: String
    let valueText: String
    let copyValue: String
    let onOpen: () -> Void

    @State private var didCopy = false
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack {
                    Text(title)
                        .foregroundColor(.primary)

                    Spacer()

                    Text(valueText)
                }
            }
            .buttonStyle(SectionButtonStyle())

            Button(action: copy) {
                SwiftUI.Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(didCopy ? .green : .secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovered || didCopy ? 1 : 0.45)
            .help("Copy".i18n())
            .accessibilityLabel("Copy".i18n() + " " + title)
            .padding(.trailing, 10)
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy".i18n(), action: copy)
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copyValue, forType: .string)
        didCopy = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            didCopy = false
        }
    }
}

private struct RefinePromotionCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var iconImage: NSImage?

    private let websiteURL = URL(string: "https://refine.sh?utm_source=inputsourcepro")!

    private var iconURL: URL {
        URL(string: colorScheme == .dark ? "https://refine.sh/icon-dark.png" : "https://refine.sh/icon.png")!
    }

    var body: some View {
        Button(action: {
            NSWorkspace.shared.open(websiteURL)
        }) {
            HStack(alignment: .center, spacing: 12) {
                if let iconImage {
                    SwiftUI.Image(nsImage: iconImage)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .frame(width: 48, height: 48)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 48, height: 48)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Refine")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary)

                    Text("An AI-powered grammar checker that runs 100% locally".i18n())
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                SwiftUI.Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary.opacity(0.6))
            }
            .padding(.vertical, 8)
            .padding(.horizontal)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: iconURL) {
            await loadIcon()
        }
    }

    @MainActor
    private func loadIcon() async {
        iconImage = nil

        let request = URLRequest(
            url: iconURL,
            cachePolicy: .returnCacheDataElseLoad,
            timeoutInterval: 30
        )

        guard let (data, _) = try? await URLSession.shared.data(for: request),
              !Task.isCancelled,
              let image = NSImage(data: data)
        else { return }

        iconImage = image
    }
}
