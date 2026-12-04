import SwiftUI

struct AboutSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                SettingsSection(title: "Also by Runju") {
                    RefinePromotionCard()
                }

                Group {
                    SettingsSection(
                        title: "Find Us",
                        tips: Text("Right click each section to copy link").font(.subheadline).opacity(0.5)
                    ) {
                        Button(action: { URL.website.open() }) {
                            HStack {
                                Text("Website".i18n())
                                    .foregroundColor(Color.primary)

                                Spacer()

                                Text(URL.website.absoluteString)
                            }
                        }
                        .buttonStyle(SectionButtonStyle())
                        .contextMenu {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(URL.website.absoluteString, forType: .string)
                            }
                        }
                        .border(width: 1, edges: [.bottom], color: Color.settingsHairline)

                        Button(action: { URL.twitter.open() }) {
                            HStack {
                                Text("Twitter")
                                    .foregroundColor(Color.primary)

                                Spacer()

                                Text("@runjuuu")
                            }
                        }
                        .buttonStyle(SectionButtonStyle())
                        .contextMenu {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(URL.twitter.absoluteString, forType: .string)
                            }
                        }
                        .border(width: 1, edges: [.bottom], color: Color.settingsHairline)

                        Button(action: { URL.email.open() }) {
                            HStack {
                                Text("Email")
                                    .foregroundColor(Color.primary)

                                Spacer()

                                Text(URL.emailString)
                            }
                        }
                        .buttonStyle(SectionButtonStyle())
                        .contextMenu {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(URL.emailString, forType: .string)
                            }
                        }
                    }

                    SettingsSection(title: "") {
                        PromotionBadge()
                    }

                    SettingsSection(title: "") {
                        FeedbackButton()
                    }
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
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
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
