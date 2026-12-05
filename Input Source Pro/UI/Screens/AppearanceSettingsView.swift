import AVKit
import SwiftUI

struct AppearanceSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var navigationVM: NavigationVM

    @Environment(\.colorScheme) var colorScheme: ColorScheme

    @State private var width = CGFloat.zero
    @State private var expandedInputSourceID: String? = nil

    var body: some View {
        let infoBinding = Binding(
            get: {
                preferencesVM.preferences.indicatorInfo ?? .iconAndTitle
            },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.3)) {
                    preferencesVM.update {
                        $0.indicatorInfo = newValue
                    }
                }
            }
        )

        let sizeSliderBinding = Binding(
            get: {
                Double((preferencesVM.preferences.indicatorSize ?? .medium).rawValue)
            },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.2)) {
                    preferencesVM.update {
                        $0.indicatorSize = .fromSlide(value: newValue)
                    }
                }
            }
        )

        let currentSize = preferencesVM.preferences.indicatorSize ?? .medium

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ItemSection {
                    IndicatorView()
                        .fixedSize()
                }
                .frame(height: 116)

                SettingsSection(title: "Indicator") {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Text("Indicator Info".i18n())

                            Spacer(minLength: 12)

                            Picker("Indicator Info", selection: infoBinding) {
                                ForEach(IndicatorInfo.allCases) { item in
                                    Text(item.name).tag(item)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        SettingsRowDivider()

                        HStack(alignment: .top, spacing: 12) {
                            Text("Indicator Size".i18n())
                                .padding(.top, 3)

                            Spacer(minLength: 12)

                            HStack(alignment: .top, spacing: 10) {
                                VStack(spacing: 4) {
                                    Slider(value: sizeSliderBinding, in: 1 ... 3, step: 1)

                                    HStack {
                                        ForEach(IndicatorSize.allCases) { item in
                                            Text(item.displayName)
                                                .font(.caption)
                                                .fontWeight(item == currentSize ? .medium : .regular)
                                                .foregroundColor(item == currentSize ? .primary : .secondary)
                                            if item != IndicatorSize.allCases.last {
                                                Spacer()
                                            }
                                        }
                                    }
                                }
                                .frame(width: 190)

                                Text(currentSize.pixelLabel)
                                    .font(.callout.monospacedDigit())
                                    .foregroundColor(.primary)
                                    .padding(.horizontal, 8)
                                    .frame(minWidth: 54)
                                    .frame(height: 25)
                                    .background(Color.primary.opacity(0.06))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .noAnimation()
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }

                SettingsSection(title: "Color Scheme") {
                    VStack(spacing: 0) {
                        SettingsToggleRow(
                            title: "Sync with OS".i18n(),
                            isOn: $preferencesVM.preferences.isAutoAppearanceMode
                        )
                        SettingsRowDivider()

                        VStack(spacing: 14) {
                            Picker("", selection: $preferencesVM.preferences.appearanceMode) {
                                Text("In Light Mode".i18n()).tag(Optional(Preferences.AppearanceMode.light))
                                Text("In Dark Mode".i18n()).tag(Optional(Preferences.AppearanceMode.dark))
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)

                            ColorBlocks(
                                onSelectColor: { scheme in
                                    preferencesVM.update {
                                        $0.indicatorForgegroundColor = scheme.a
                                        $0.indicatorBackgroundColor = scheme.b
                                    }
                                }
                            )
                        }
                        .padding(14)

                        SettingsRowDivider()

                        HStack(spacing: 12) {
                            Text("Custom Colors".i18n())

                            Spacer()

                            ColorPicker(
                                "Color",
                                selection: $preferencesVM.preferences.indicatorForgegroundColor
                            )
                            .labelsHidden()

                            Button(
                                action: {
                                    preferencesVM.update {
                                        let a = $0.indicatorForgegroundColor
                                        let b = $0.indicatorBackgroundColor

                                        $0.indicatorForgegroundColor = b
                                        $0.indicatorBackgroundColor = a
                                    }
                                },
                                label: {
                                    SwiftUI.Image(systemName: "arrow.left.arrow.right")
                                }
                            )
                            .help("Swap Colors".i18n())

                            ColorPicker(
                                "Background",
                                selection: $preferencesVM.preferences.indicatorBackgroundColor
                            )
                            .labelsHidden()

                            Button("Reset".i18n(), action: resetColors)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }

                SettingsSection(title: "Input Sources") {
                    VStack(spacing: 0) {
                        let sources = InputSource.sources
                        ForEach(Array(sources.enumerated()), id: \.element.persistentIdentifier) { index, inputSource in
                            let isExpanded = expandedInputSourceID == inputSource.persistentIdentifier

                            VStack(spacing: 0) {
                                Button(action: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        expandedInputSourceID = isExpanded ? nil : inputSource.persistentIdentifier
                                    }
                                }) {
                                    HStack(spacing: 12) {
                                        Text(inputSource.name)
                                            .foregroundColor(.primary)

                                        Spacer()

                                        CustomizedIndicatorView(inputSource: inputSource)

                                        SwiftUI.Image(systemName: "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.secondary)
                                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isExpanded {
                                    SettingsRowDivider()
                                    KeyboardCustomization(inputSource: inputSource)
                                }

                                if index < sources.count - 1 {
                                    SettingsRowDivider()
                                }
                            }
                        }
                    }
                }
            }
            .padding()
            .padding(.bottom)
        }
        .settingsScrollBackground()
        .onAppear(perform: updatePreviewModeOnAppear)
        .onDisappear {
            NSColorPanel.shared.close()
        }
    }

    func updatePreviewModeOnAppear() {
        if preferencesVM.preferences.isAutoAppearanceMode {
            preferencesVM.preferences.appearanceMode = colorScheme == .dark ? .dark : .light
        }
    }

    func resetColors() {
        if preferencesVM.preferences.appearanceMode == .light {
            preferencesVM.preferences.indicatorForgegroundColor = IndicatorColor.forgeground.light
            preferencesVM.preferences.indicatorBackgroundColor = IndicatorColor.background.light
        }

        if preferencesVM.preferences.appearanceMode == .dark {
            preferencesVM.preferences.indicatorForgegroundColor = IndicatorColor.forgeground.dark
            preferencesVM.preferences.indicatorBackgroundColor = IndicatorColor.background.dark
        }
    }
}
