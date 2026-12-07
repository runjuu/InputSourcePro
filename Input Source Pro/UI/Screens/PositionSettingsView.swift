import AVKit
import SwiftUI

struct PositionSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var navigationVM: NavigationVM

    @Environment(\.colorScheme) var colorScheme: ColorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State var displayIndicatorNearCursorTips = false
    @State var displayAlwaysOnIndicatorTips = false
    @State private var width = CGFloat.zero

    var body: some View {
        let sliderBinding = Binding(
            get: {
                preferencesVM.preferences.effectiveIndicatorSpacingRatio * 100.0
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [0, 2, 5, 8, 13, 21], threshold: 0.5)
                preferencesVM.update {
                    $0.indicatorCustomSpacing = snapped / 100.0
                    if let matched = IndicatorPosition.Spacing.allCases.min(by: {
                        abs($0.ratio * 100.0 - snapped) < abs($1.ratio * 100.0 - snapped)
                    }) {
                        $0.indicatorPositionSpacing = matched
                    }
                }
            }
        )

        let currentSpacingPercent = preferencesVM.preferences.effectiveIndicatorSpacingRatio * 100.0

        let positionBinding = Binding(
            get: {
                preferencesVM.preferences.indicatorPosition ?? .nearMouse
            },
            set: { newValue in
                let apply = {
                    preferencesVM.update {
                        $0.indicatorPosition = newValue
                    }
                }
                if reduceMotion {
                    apply()
                } else {
                    withAnimation(.easeInOut(duration: 0.3), apply)
                }
            }
        )

        let alwaysNearMouseBinding = Binding(
            get: {
                preferencesVM.preferences.isAlwaysDisplayIndicatorNearMouse
            },
            set: { newValue in
                preferencesVM.update {
                    $0.isAlwaysDisplayIndicatorNearMouse = newValue
                }
            }
        )

        ScrollView {
            VStack(spacing: 18) {
                SettingsSection(title: "Position") {
                    VStack(spacing: 0) {
                        if #available(macOS 26.0, *) {
                            IndicatorPositionEditor()
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .padding(.horizontal)
                                .padding(.top)
                        } else {
                            IndicatorPositionEditor()
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .padding(.horizontal)
                                .padding(.top)
                        }

                        Picker("Position", selection: positionBinding) {
                            ForEach(IndicatorPosition.allCases) { item in
                                Text(item.name).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .padding()

                        if preferencesVM.preferences.indicatorPosition == .nearMouse {
                            SettingsRowDivider()
                            SettingsToggleRow(
                                title: "isAlwaysDisplayIndicatorNearMouse".i18n(),
                                isOn: alwaysNearMouseBinding
                            ) {
                                QuestionButton(
                                    content: {
                                        SwiftUI.Image(systemName: "questionmark")
                                            .font(.system(size: 11, weight: .bold))
                                    },
                                    popover: { _ in
                                        Text("alwaysDisplayIndicatorNearMouseTips".i18n())
                                            .font(.body)
                                            .lineSpacing(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .padding(14)
                                    }
                                )
                            }
                        }

                        if preferencesVM.preferences.indicatorPosition != .nearMouse {
                            SettingsRowDivider()
                            HStack(alignment: .top) {
                                Text("Spacing".i18n() + ":")
                                    .alignedView(width: $width, alignment: .leading)
                                    .padding(.top, 3)

                                HStack(alignment: .top, spacing: 10) {
                                    TickedSlider(
                                        value: sliderBinding,
                                        range: 0 ... 21,
                                        ticks: IndicatorPosition.Spacing.allCases.map {
                                            SliderTickPoint(value: $0.ratio * 100.0, label: $0.name)
                                        },
                                        accessibilityLabelText: "Spacing".i18n()
                                    )

                                    EditableSliderValueBadge(
                                        value: currentSpacingPercent,
                                        range: 0 ... 21,
                                        unit: "%",
                                        minWidth: 50
                                    ) { newValue in
                                        let apply = {
                                            preferencesVM.update {
                                                $0.indicatorCustomSpacing = newValue / 100.0
                                                if let matched = IndicatorPosition.Spacing.allCases.min(by: {
                                                    abs($0.ratio * 100.0 - newValue) < abs($1.ratio * 100.0 - newValue)
                                                }) {
                                                    $0.indicatorPositionSpacing = matched
                                                }
                                            }
                                        }
                                        if reduceMotion {
                                            apply()
                                        } else {
                                            withAnimation(.easeInOut(duration: 0.15), apply)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                }

                SettingsSection(title: "Advanced", tips: EnhancedModeRequiredBadge()) {
                    VStack(spacing: 0) {
                        SettingsToggleRow(
                            title: "tryToDisplayIndicatorNearCursor".i18n(),
                            isOn: $preferencesVM.preferences.tryToDisplayIndicatorNearCursor,
                            disabled: !preferencesVM.preferences.isEnhancedModeEnabled
                        ) {
                            QuestionButton(
                                content: {
                                    SwiftUI.Image(systemName: "video")
                                        .font(.system(size: 11, weight: .bold))
                                },
                                popover: {
                                    PlayerView(url: Bundle.main.url(
                                        forResource: "Indicator-Near-Cursor-Demo-\($0 == .dark ? "Dark" : "Light")",
                                        withExtension: "mp4"
                                    )!)
                                        .frame(height: 118)

                                    Text("Enhanced Mode Required Tips".i18n())
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .padding(.vertical, 10)
                                }
                            )
                        }
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isEnableAlwaysOnIndicator".i18n(),
                            isOn: $preferencesVM.preferences.isEnableAlwaysOnIndicator,
                            disabled: !preferencesVM.preferences.isEnhancedModeEnabled
                        ) {
                            QuestionButton(
                                content: {
                                    SwiftUI.Image(systemName: "questionmark")
                                        .font(.system(size: 11, weight: .bold))
                                },
                                popover: { _ in
                                    Text("alwaysOnIndicatorTips".i18n())
                                        .font(.body)
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(14)
                                }
                            )
                        }
                        SettingsRowDivider()

                        AdditionalCursorSupportView()
                    }
                }
            }
            .padding()
            .padding(.bottom)
        }
        .onAppear(perform: updatePreviewModeOnAppear)
        .settingsScrollBackground()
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
