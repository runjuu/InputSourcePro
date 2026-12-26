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
                        title: "Twitter".i18n(),
                        valueText: "@runjuuu",
                        copyValue: URL.twitter.absoluteString,
                        onOpen: { URL.twitter.open() }
                    )
                    SettingsRowDivider()

                    AboutLinkRow(
                        title: "Email".i18n(),
                        valueText: URL.emailString,
                        copyValue: URL.emailString,
                        onOpen: { URL.email.open() }
                    )
                    SettingsRowDivider()

                    AboutLinkRow(
                        title: "Contributors".i18n(),
                        valueText: "View on GitHub".i18n(),
                        copyValue: URL.contributors.absoluteString,
                        onOpen: { URL.contributors.open() }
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
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .padding()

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
            AppIconPicker(choice: preferencesVM.binding(\.appIconChoice))

            VStack(alignment: .leading, spacing: 4) {
                Text("Input Source Pro")
                    .font(.title2.weight(.semibold))

                Text("Version".i18n() + " \(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
                    .font(.callout)
                    .foregroundColor(.secondary)

                Text("Created by Runju & Die2".i18n())
                    .font(.callout)
                    .foregroundColor(.secondary)

                if let issue = preferencesVM.appIconIssue {
                    HStack {
                        if issue == .customFinderIcon {
                            Text("Your custom Finder icon is unchanged.".i18n())
                        } else {
                            Text("Couldn’t update the icon in Finder.".i18n())
                            Button("Retry".i18n(), action: preferencesVM.retryAppIconUpdate)
                                .buttonStyle(.link)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
    }
}

private struct AppIconPicker: View {
    @Binding var choice: AppIconChoice
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            VStack(spacing: 0) {
                preview(choice, size: 64)
                HStack(spacing: 3) {
                    Text("Change".i18n()).font(.caption)
                    SwiftUI.Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change app icon".i18n())
        .accessibilityValue(choice.title)
        .help("Change app icon".i18n())
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 12) {
                Text("App Icon".i18n()).font(.headline)
                HStack(spacing: 12) {
                    ForEach(AppIconChoice.allCases, id: \.self) { item in
                        option(item)
                    }
                }
            }
            .padding(16)
        }
    }

    private func option(_ item: AppIconChoice) -> some View {
        let selected = item == choice
        return Button {
            if choice != item { choice = item }
            isPresented = false
        } label: {
            VStack(spacing: 4) {
                preview(item, size: 60)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2)
                    }
                Text(item.title)
                    .font(.callout)
                    .fontWeight(selected ? .medium : .regular)
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
            }
            .frame(minWidth: 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.image == nil)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(_ item: AppIconChoice, size: CGFloat) -> some View {
        let image = item.image.map(SwiftUI.Image.init(nsImage:)) ?? SwiftUI.Image(systemName: "app")
        return image.resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private extension AppIconChoice {
    var title: String {
        self == .original ? "Original".i18n() : "Liquid Glass".i18n()
    }
}

private struct AboutLinkRow: View {
    let title: String
    let valueText: String
    let copyValue: String
    let onOpen: () -> Void

    @State private var didCopy = false
    @State private var isCopyHovered = false

    private var copyButtonTrailingPadding: CGFloat {
        if #available(macOS 26.0, *) {
            return 14
        } else {
            return 16
        }
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundColor(.primary)

                Spacer()

                Text(valueText)

                Color.clear
                    .frame(width: 24, height: 22)
            }
        }
        .buttonStyle(SectionButtonStyle())
        .overlay(alignment: .trailing) {
            Button(action: copy) {
                SwiftUI.Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(didCopy ? .green : (isCopyHovered ? .primary : .secondary))
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isCopyHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isCopyHovered = $0 }
            .help("Copy".i18n())
            .accessibilityLabel("Copy".i18n() + " " + title)
            .padding(.trailing, copyButtonTrailingPadding)
        }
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
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(SectionButtonStyle())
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
