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
                preferencesVM.preferences.effectiveIndicatorSizeHeight
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [18, 24, 36], threshold: 1.2)
                preferencesVM.update {
                    $0.indicatorCustomSize = snapped
                    if snapped <= 21 {
                        $0.indicatorSize = .small
                    } else if snapped <= 30 {
                        $0.indicatorSize = .medium
                    } else {
                        $0.indicatorSize = .large
                    }
                }
            }
        )

        let opacitySliderBinding = Binding(
            get: {
                preferencesVM.preferences.indicatorOpacity
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [0.25, 0.5, 0.75, 1.0], threshold: 0.03)
                preferencesVM.update {
                    $0.indicatorOpacity = snapped
                }
            }
        )

        let currentSizeHeight = preferencesVM.preferences.effectiveIndicatorSizeHeight
        let currentOpacity = preferencesVM.preferences.indicatorOpacity

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("", selection: $preferencesVM.preferences.appearanceMode) {
                    Text("In Light Mode".i18n()).tag(Optional(Preferences.AppearanceMode.light))
                    Text("In Dark Mode".i18n()).tag(Optional(Preferences.AppearanceMode.dark))
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .flexibleButtonSizing()
                .frame(maxWidth: .infinity)

                ItemSection {
                    IndicatorView()
                        .fixedSize()
                }
                .frame(height: 116)
                .environment(\.colorScheme, preferencesVM.preferences.appearanceMode == .dark ? .dark : .light)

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
                                    Slider(value: sizeSliderBinding, in: 14 ... 44)

                                    SliderTickLabels(
                                        ticks: [
                                            SliderTick(label: "Small".i18n(), fraction: 4.0 / 30.0),
                                            SliderTick(label: "Medium".i18n(), fraction: 10.0 / 30.0),
                                            SliderTick(label: "Large".i18n(), fraction: 22.0 / 30.0),
                                        ],
                                        selectedFraction: CGFloat((currentSizeHeight - 14.0) / 30.0)
                                    )
                                }
                                .frame(width: 190)

                                Text("\(Int(currentSizeHeight.rounded()))px")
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

                        SettingsRowDivider()

                        HStack(alignment: .top, spacing: 12) {
                            Text("Indicator Opacity".i18n())
                                .padding(.top, 3)

                            Spacer(minLength: 12)

                            HStack(alignment: .top, spacing: 10) {
                                VStack(spacing: 4) {
                                    Slider(value: opacitySliderBinding, in: 0.2 ... 1.0)

                                    SliderTickLabels(
                                        ticks: [
                                            SliderTick(label: "25%", fraction: 0.05 / 0.8),
                                            SliderTick(label: "50%", fraction: 0.30 / 0.8),
                                            SliderTick(label: "75%", fraction: 0.55 / 0.8),
                                            SliderTick(label: "100%", fraction: 1.0),
                                        ],
                                        selectedFraction: CGFloat((currentOpacity - 0.2) / 0.8)
                                    )
                                }
                                .frame(width: 190)

                                Text("\(Int((currentOpacity * 100).rounded()))%")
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

                        SystemColorSchemeRow(
                            background: $preferencesVM.preferences.indicatorBackgroundColor,
                            foreground: $preferencesVM.preferences.indicatorForgegroundColor,
                            defaultBackground: defaultBackgroundColor,
                            defaultForeground: defaultForegroundColor
                        )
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
                                            .fixedSize()
                                            .allowsHitTesting(false)

                                        SwiftUI.Image(systemName: "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.secondary)
                                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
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

    private var defaultBackgroundColor: Color {
        preferencesVM.preferences.appearanceMode == .dark
            ? IndicatorColor.background.dark
            : IndicatorColor.background.light
    }

    private var defaultForegroundColor: Color {
        preferencesVM.preferences.appearanceMode == .dark
            ? IndicatorColor.forgeground.dark
            : IndicatorColor.forgeground.light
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
