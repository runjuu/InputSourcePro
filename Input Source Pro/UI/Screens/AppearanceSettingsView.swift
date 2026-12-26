import AVKit
import SwiftUI

struct AppearanceSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var navigationVM: NavigationVM

    @Environment(\.colorScheme) var colorScheme: ColorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var width = CGFloat.zero
    @State private var expandedInputSourceID: String? = nil
    @State private var previewOpacity: Double = 1.0
    @State private var previewScale: CGFloat = 1.0
    @State private var previewOffsetY: CGFloat = 0
    @State private var previewReplayGeneration = 0
    @State private var previewCapsLockOverride: Bool? = nil
    @State private var previewCapsLockGeneration = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 18) {
                LiquidGlassSegmentedPicker(
                    options: [
                        LiquidGlassSegmentedOption(value: Preferences.AppearanceMode.light, title: "In Light Mode".i18n()),
                        LiquidGlassSegmentedOption(value: Preferences.AppearanceMode.dark, title: "In Dark Mode".i18n()),
                    ],
                    selection: Self.appearanceModeBinding(for: preferencesVM),
                    accessibilityLabel: "Appearance".i18n()
                )

                indicatorPreview
            }
            .padding([.horizontal, .top])

            settings
        }
        .settingsScrollBackground()
        .onAppear { preferencesVM.syncPreviewAppearance(with: colorScheme) }
        .onChange(of: colorScheme) { preferencesVM.syncPreviewAppearance(with: $0) }
        .onChange(of: preferencesVM.preferences.isAutoAppearanceMode) { _ in
            preferencesVM.syncPreviewAppearance(with: colorScheme)
        }
        .onDisappear {
            NSColorPanel.shared.close()
        }
    }

    static func appearanceModeBinding(for preferencesVM: PreferencesVM) -> Binding<Preferences.AppearanceMode> {
        Binding(
            get: { preferencesVM.preferences.appearanceMode ?? .dark },
            set: { newValue in
                preferencesVM.update(undoable: !preferencesVM.preferences.isAutoAppearanceMode) {
                    $0.appearanceMode = newValue
                }
            }
        )
    }

    static func syncAppearanceBinding(for preferencesVM: PreferencesVM, colorScheme: ColorScheme) -> Binding<Bool> {
        Binding(
            get: { preferencesVM.preferences.isAutoAppearanceMode },
            set: { enabled in
                preferencesVM.update {
                    $0.isAutoAppearanceMode = enabled
                    if enabled {
                        $0.appearanceMode = colorScheme == .dark ? .dark : .light
                    }
                }
            }
        )
    }

    private var settings: some View {
        let infoBinding = Binding(
            get: {
                preferencesVM.preferences.indicatorInfo ?? .iconAndTitle
            },
            set: { newValue in
                let apply = {
                    preferencesVM.update {
                        $0.indicatorInfo = newValue
                    }
                }
                if reduceMotion {
                    apply()
                } else {
                    withAnimation(.easeInOut(duration: 0.3), apply)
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

        let glassTintSliderBinding = Binding(
            get: {
                preferencesVM.preferences.indicatorGlassTint * 100.0
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [0, 50, 100], threshold: 3.0)
                preferencesVM.update {
                    $0.indicatorGlassTint = snapped / 100.0
                }
            }
        )

        let glassRoundnessSliderBinding = Binding(
            get: {
                preferencesVM.preferences.effectiveIndicatorGlassCornerRoundness * 100.0
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [0, 50, 100], threshold: 3.0)
                preferencesVM.update {
                    if $0.indicatorKind == .icon {
                        $0.indicatorIconGlassCornerRoundness = snapped / 100.0
                    } else {
                        $0.indicatorGlassCornerRoundness = snapped / 100.0
                    }
                }
            }
        )

        let currentGlassTintPercent = preferencesVM.preferences.indicatorGlassTint * 100.0
        let currentGlassRoundnessPercent = preferencesVM.preferences.effectiveIndicatorGlassCornerRoundness * 100.0

        let hideDelaySliderBinding = Binding(
            get: {
                preferencesVM.preferences.effectiveIndicatorHideDelay
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [0.5, 1.0, 1.5, 2.0, 2.5, 3.0], threshold: 0.08)
                let rounded = (snapped * 10).rounded() / 10.0
                preferencesVM.update {
                    $0.indicatorHideDelay = Preferences.clampedIndicatorHideDelay(rounded)
                }
            }
        )

        let currentHideDelay = preferencesVM.preferences.effectiveIndicatorHideDelay

        let animationSpeedSliderBinding = Binding(
            get: {
                preferencesVM.preferences.effectiveIndicatorAnimationSpeed
            },
            set: { newValue in
                let snapped = snappedSliderValue(newValue, snapPoints: [0.5, 1.0, 1.5, 2.0], threshold: 0.06)
                let rounded = (snapped * 10).rounded() / 10.0
                preferencesVM.update {
                    $0.indicatorAnimationSpeed = Preferences.clampedIndicatorAnimationSpeed(rounded)
                }
            }
        )

        let currentAnimationSpeed = preferencesVM.preferences.effectiveIndicatorAnimationSpeed
        let isAnimationDisabled = (preferencesVM.preferences.indicatorAnimationStyle ?? .pop) == .none

        let glassStyleBinding = Binding(
            get: {
                preferencesVM.preferences.indicatorGlassStyle ?? .clear
            },
            set: { newValue in
                preferencesVM.update {
                    $0.indicatorGlassStyle = newValue
                }
            }
        )

        let indicatorPickerTitleWidth: CGFloat = {
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            var titles: [String] = []
            titles.append(contentsOf: IndicatorInfo.allCases.map(\.name))
            titles.append(contentsOf: IndicatorGlassStyle.allCases.map(\.name))
            titles.append(contentsOf: IndicatorAnimationStyle.allCases.map(\.name))
            titles.append(contentsOf: IndicatorCapsLockGlassStyle.allCases.map(\.name))
            return titles
                .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
                .max() ?? 0
        }()
        let indicatorPickerWidth = max(140, ceil(indicatorPickerTitleWidth) + 44)

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsSection(title: "Indicator") {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Text("Content".i18n())

                            Spacer(minLength: 12)

                            PopUpButtonPicker<IndicatorInfo>(
                                accessibilityLabel: "Content".i18n(),
                                items: IndicatorInfo.allCases,
                                width: indicatorPickerWidth,
                                isItemSelected: { $0 == (preferencesVM.preferences.indicatorInfo ?? .iconAndTitle) },
                                getTitle: { $0.name },
                                getToolTip: { _ in nil },
                                onSelect: { infoBinding.wrappedValue = $0 }
                            )
                            .fixedSize()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        SettingsRowDivider()

                        HStack(alignment: .top, spacing: 12) {
                            Text("Size".i18n())
                                .padding(.top, 3)

                            Spacer(minLength: 12)

                            HStack(alignment: .top, spacing: 10) {
                                TickedSlider(
                                    value: sizeSliderBinding,
                                    range: 14 ... 44,
                                    ticks: [
                                        SliderTickPoint(value: 18, label: "S".i18n()),
                                        SliderTickPoint(value: 24, label: "M".i18n()),
                                        SliderTickPoint(value: 36, label: "L".i18n()),
                                    ],
                                    accessibilityLabelText: "Size".i18n()
                                )
                                .frame(width: 190)

                                EditableSliderValueBadge(
                                    value: currentSizeHeight,
                                    range: 14 ... 44,
                                    unit: "",
                                    accessibilityLabelText: "Size".i18n(),
                                    minWidth: 54
                                ) { newValue in
                                    preferencesVM.update {
                                        $0.indicatorCustomSize = newValue
                                        if newValue <= 21 {
                                            $0.indicatorSize = .small
                                        } else if newValue <= 30 {
                                            $0.indicatorSize = .medium
                                        } else {
                                            $0.indicatorSize = .large
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        SettingsRowDivider()

                        HStack(alignment: .top, spacing: 12) {
                            Text("Opacity".i18n())
                                .padding(.top, 3)

                            Spacer(minLength: 12)

                            HStack(alignment: .top, spacing: 10) {
                                TickedSlider(
                                    value: opacitySliderBinding,
                                    range: 0.2 ... 1.0,
                                    ticks: [
                                        SliderTickPoint(value: 0.25, label: "25%"),
                                        SliderTickPoint(value: 0.50, label: "50%"),
                                        SliderTickPoint(value: 0.75, label: "75%"),
                                        SliderTickPoint(value: 1.00, label: "100%"),
                                    ],
                                    accessibilityLabelText: "Opacity".i18n()
                                )
                                .frame(width: 190)

                                EditableSliderValueBadge(
                                    value: currentOpacity * 100,
                                    range: 20 ... 100,
                                    unit: "%",
                                    accessibilityLabelText: "Opacity".i18n(),
                                    minWidth: 54
                                ) { newValue in
                                    preferencesVM.update {
                                        $0.indicatorOpacity = newValue / 100.0
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        if #available(macOS 26.0, *) {
                            SettingsRowDivider()

                            HStack(alignment: .top, spacing: 12) {
                                Text("Corner Roundness".i18n())
                                    .padding(.top, 3)

                                Spacer(minLength: 12)

                                HStack(alignment: .top, spacing: 10) {
                                    TickedSlider(
                                        value: glassRoundnessSliderBinding,
                                        range: 0 ... 100,
                                        ticks: [
                                            SliderTickPoint(value: 0, label: "Compact".i18n()),
                                            SliderTickPoint(value: 50, label: "Balanced".i18n()),
                                            SliderTickPoint(value: 100, label: "Capsule".i18n()),
                                        ],
                                        accessibilityLabelText: "Corner Roundness".i18n()
                                    )
                                    .frame(width: 190)

                                    EditableSliderValueBadge(
                                        value: currentGlassRoundnessPercent,
                                        range: 0 ... 100,
                                        unit: "%",
                                        accessibilityLabelText: "Corner Roundness".i18n(),
                                        minWidth: 54
                                    ) { newValue in
                                        preferencesVM.update {
                                            if $0.indicatorKind == .icon {
                                                $0.indicatorIconGlassCornerRoundness = newValue / 100.0
                                            } else {
                                                $0.indicatorGlassCornerRoundness = newValue / 100.0
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                }

                if #available(macOS 26.0, *) {
                    SettingsSection(title: "Liquid Glass") {
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Text("Glass Style".i18n())

                                Spacer(minLength: 12)

                                PopUpButtonPicker<IndicatorGlassStyle>(
                                    accessibilityLabel: "Glass Style".i18n(),
                                    items: IndicatorGlassStyle.allCases,
                                    width: indicatorPickerWidth,
                                    isItemSelected: { $0 == (preferencesVM.preferences.indicatorGlassStyle ?? .clear) },
                                    getTitle: { $0.name },
                                    getToolTip: { _ in nil },
                                    onSelect: { glassStyleBinding.wrappedValue = $0 }
                                )
                                .fixedSize()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                            SettingsRowDivider()

                            HStack(spacing: 12) {
                                Text("Caps Lock Style".i18n())

                                Spacer(minLength: 12)

                                Button {
                                    previewCapsLockAnimation()
                                } label: {
                                    SwiftUI.Image(systemName: "play.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .offset(x: 0.5)
                                }
                                .buttonStyle(QuestionButtonStyle())
                                .accessibilityLabel("Caps Lock Style".i18n())
                                .help("Caps Lock Style".i18n())

                                PopUpButtonPicker<IndicatorCapsLockGlassStyle>(
                                    accessibilityLabel: "Caps Lock Style".i18n(),
                                    items: IndicatorCapsLockGlassStyle.allCases,
                                    width: indicatorPickerWidth,
                                    isItemSelected: { $0 == (preferencesVM.preferences.indicatorCapsLockGlassStyle ?? .connected) },
                                    getTitle: { $0.name },
                                    getToolTip: { _ in nil },
                                    onSelect: { selected in
                                        preferencesVM.update {
                                            $0.indicatorCapsLockGlassStyle = selected
                                        }
                                        previewCapsLockAnimation()
                                    }
                                )
                                .fixedSize()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                            SettingsRowDivider()

                            HStack(alignment: .top, spacing: 12) {
                                Text("Glass Tint".i18n())
                                    .padding(.top, 3)

                                Spacer(minLength: 12)

                                HStack(alignment: .top, spacing: 10) {
                                    TickedSlider(
                                        value: glassTintSliderBinding,
                                        range: 0 ... 100,
                                        ticks: [
                                            SliderTickPoint(value: 0, label: "Clear".i18n()),
                                            SliderTickPoint(value: 50, label: "Balanced".i18n()),
                                            SliderTickPoint(value: 100, label: "Tinted".i18n()),
                                        ],
                                        accessibilityLabelText: "Glass Tint".i18n()
                                    )
                                    .frame(width: 190)

                                    EditableSliderValueBadge(
                                        value: currentGlassTintPercent,
                                        range: 0 ... 100,
                                        unit: "%",
                                        accessibilityLabelText: "Glass Tint".i18n(),
                                        minWidth: 54
                                    ) { newValue in
                                        preferencesVM.update {
                                            $0.indicatorGlassTint = newValue / 100.0
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                            SettingsRowDivider()

                            SettingsToggleRow(
                                title: "Always Active Glass".i18n(),
                                isOn: preferencesVM.binding(\.isIndicatorAlwaysActiveGlass)
                            ) {
                                ExperimentalBadge(description: "Always Active Glass Description".i18n())
                            }
                        }
                    }
                }

                SettingsSection(title: "Animation") {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Text("Indicator Animation".i18n())

                            Spacer(minLength: 12)

                            Button {
                                replayPreviewAnimation(for: preferencesVM.preferences.indicatorAnimationStyle ?? .pop)
                            } label: {
                                SwiftUI.Image(systemName: "play.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .offset(x: 0.5)
                            }
                            .buttonStyle(QuestionButtonStyle())
                            .accessibilityLabel("Indicator Animation".i18n())
                            .help("Indicator Animation".i18n())

                            PopUpButtonPicker<IndicatorAnimationStyle>(
                                accessibilityLabel: "Indicator Animation".i18n(),
                                items: IndicatorAnimationStyle.allCases,
                                width: indicatorPickerWidth,
                                isItemSelected: { $0 == (preferencesVM.preferences.indicatorAnimationStyle ?? .pop) },
                                getTitle: { $0.name },
                                getToolTip: { _ in nil },
                                onSelect: { selected in
                                    preferencesVM.update {
                                        $0.indicatorAnimationStyle = selected
                                    }
                                    replayPreviewAnimation(for: selected)
                                }
                            )
                            .fixedSize()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        SettingsRowDivider()

                        HStack(alignment: .top, spacing: 12) {
                            Text("Animation Speed".i18n())
                                .padding(.top, 3)

                            Spacer(minLength: 12)

                            HStack(alignment: .top, spacing: 10) {
                                TickedSlider(
                                    value: animationSpeedSliderBinding,
                                    range: Preferences.indicatorAnimationSpeedRange,
                                    ticks: [
                                        SliderTickPoint(value: 0.5, label: "0.5x"),
                                        SliderTickPoint(value: 1.0, label: "1x"),
                                        SliderTickPoint(value: 1.5, label: "1.5x"),
                                        SliderTickPoint(value: 2.0, label: "2x"),
                                    ],
                                    accessibilityLabelText: "Animation Speed".i18n()
                                )
                                .frame(width: 190)

                                EditableSliderValueBadge(
                                    value: currentAnimationSpeed,
                                    range: Preferences.indicatorAnimationSpeedRange,
                                    unit: "x",
                                    accessibilityLabelText: "Animation Speed".i18n(),
                                    decimalPlaces: 1,
                                    minWidth: 54
                                ) { newValue in
                                    let rounded = (newValue * 10).rounded() / 10.0
                                    preferencesVM.update {
                                        $0.indicatorAnimationSpeed = Preferences.clampedIndicatorAnimationSpeed(rounded)
                                    }
                                }
                            }
                        }
                        .disabled(isAnimationDisabled)
                        .opacity(isAnimationDisabled ? 0.5 : 1.0)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        SettingsRowDivider()

                        HStack(alignment: .top, spacing: 12) {
                            Text("Hide Delay".i18n())
                                .padding(.top, 3)

                            Spacer(minLength: 12)

                            HStack(alignment: .top, spacing: 10) {
                                TickedSlider(
                                    value: hideDelaySliderBinding,
                                    range: Preferences.indicatorHideDelayRange,
                                    ticks: [
                                        SliderTickPoint(value: 0.5, label: "0.5s"),
                                        SliderTickPoint(value: 1.0, label: "1s"),
                                        SliderTickPoint(value: 1.5, label: "1.5s"),
                                        SliderTickPoint(value: 2.0, label: "2s"),
                                        SliderTickPoint(value: 2.5, label: "2.5s"),
                                        SliderTickPoint(value: 3.0, label: "3s"),
                                    ],
                                    accessibilityLabelText: "Hide Delay".i18n()
                                )
                                .frame(width: 190)

                                EditableSliderValueBadge(
                                    value: currentHideDelay,
                                    range: Preferences.indicatorHideDelayRange,
                                    unit: "s",
                                    accessibilityLabelText: "Hide Delay".i18n(),
                                    decimalPlaces: 1,
                                    minWidth: 54
                                ) { newValue in
                                    let rounded = (newValue * 10).rounded() / 10.0
                                    preferencesVM.update {
                                        $0.indicatorHideDelay = Preferences.clampedIndicatorHideDelay(rounded)
                                    }
                                }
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
                            isOn: Self.syncAppearanceBinding(for: preferencesVM, colorScheme: colorScheme)
                        )
                        SettingsRowDivider()

                        SystemColorSchemeRow(
                            background: preferencesVM.binding(\.indicatorBackgroundColor),
                            foreground: preferencesVM.binding(\.indicatorForgegroundColor),
                            defaultBackground: defaultBackgroundColor,
                            defaultForeground: defaultForegroundColor,
                            onSelect: { background, foreground in
                                preferencesVM.update {
                                    $0.indicatorBackgroundColor = background
                                    $0.indicatorForgegroundColor = foreground
                                }
                            },
                            onSwap: {
                                preferencesVM.update {
                                    let background = $0.indicatorBackgroundColor
                                    $0.indicatorBackgroundColor = $0.indicatorForgegroundColor
                                    $0.indicatorForgegroundColor = background
                                }
                            }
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
                                    let toggle = {
                                        expandedInputSourceID = isExpanded ? nil : inputSource.persistentIdentifier
                                    }
                                    if reduceMotion {
                                        toggle()
                                    } else {
                                        withAnimation(.easeInOut(duration: 0.2), toggle)
                                    }
                                }) {
                                    HStack(spacing: 12) {
                                        Text(inputSource.name)
                                            .foregroundColor(.primary)

                                        Spacer()

                                        CustomizedIndicatorView(inputSource: inputSource)
                                            .allowsHitTesting(false)

                                        SwiftUI.Image(systemName: "chevron.right")
                                            .fixedSize()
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
    }

    private var indicatorPreview: some View {
        IndicatorView(previewCapsLockOverride: previewCapsLockOverride)
            .opacity(previewOpacity)
            .scaleEffect(previewScale)
            .offset(y: previewOffsetY)
            .modifier(CapsLockPreviewAlignment(isReplaying: previewCapsLockOverride != nil))
            .frame(height: 116)
            .itemSectionStyle()
            .environment(\.colorScheme, preferencesVM.preferences.appearanceMode == .dark ? .dark : .light)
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

    private func previewCapsLockAnimation() {
        previewCapsLockGeneration += 1
        let generation = previewCapsLockGeneration

        previewCapsLockOverride = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            guard previewCapsLockGeneration == generation else { return }
            previewCapsLockOverride = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard previewCapsLockGeneration == generation else { return }
            previewCapsLockOverride = false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            guard previewCapsLockGeneration == generation else { return }
            previewCapsLockOverride = nil
        }
    }

    static func previewSlideOffsetY(for preferences: Preferences) -> CGFloat {
        let usesCaret = preferences.isAlwaysDisplayIndicatorNearMouseEnabled
            ? preferences.isAlwaysOnIndicatorEnabled
            : preferences.isEnhancedModeEnabled && preferences.tryToDisplayIndicatorNearCursor
        let position: IndicatorActuallyPositionKind
        if usesCaret {
            position = .inputCursor
        } else {
            switch preferences.indicatorPosition ?? .nearMouse {
            case .nearMouse: position = .nearMouse
            case .windowCorner: position = .windowCorner
            case .screenCorner: position = .screenCorner
            }
        }
        return -IndicatorWindowController.slideOffsetY(for: position, preferences: preferences)
    }

    private func replayPreviewAnimation(for style: IndicatorAnimationStyle) {
        previewReplayGeneration += 1
        let generation = previewReplayGeneration

        guard !reduceMotion, style != .none else {
            previewOpacity = 1.0
            previewScale = 1.0
            previewOffsetY = 0
            return
        }

        switch style {
        case .none:
            previewOpacity = 1.0
            previewScale = 1.0
            previewOffsetY = 0
        case .fade:
            previewOpacity = 0
            previewScale = 1.0
            previewOffsetY = 0
        case .pop:
            previewOpacity = 0
            previewScale = 0.86
            previewOffsetY = 0
        case .slide:
            previewOpacity = 0
            previewScale = 1.0
            previewOffsetY = Self.previewSlideOffsetY(for: preferencesVM.preferences)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            guard previewReplayGeneration == generation else { return }
            let speed = preferencesVM.preferences.effectiveIndicatorAnimationSpeed
            let animation: Animation
            switch style {
            case .pop:
                animation = .spring(response: 0.30 / speed, dampingFraction: 0.72)
            case .slide:
                animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.24 / speed)
            case .fade, .none:
                animation = .easeInOut(duration: 0.18 / speed)
            }
            withAnimation(animation) {
                previewOpacity = 1.0
                previewScale = 1.0
                previewOffsetY = 0
            }
        }
    }
}

struct CapsLockPreviewAlignment: ViewModifier {
    let isReplaying: Bool
    @State private var previewBaseWidth: CGFloat? = nil

    func body(content: Content) -> some View {
        GeometryReader { container in
            let baseWidth = previewBaseWidth ?? container.size.width
            let inset = max(0, (container.size.width - baseWidth) / 2)
            content
                .background(
                    GeometryReader { proxy in
                        if !isReplaying {
                            Color.clear
                                .onAppear { previewBaseWidth = proxy.size.width }
                                .onChange(of: proxy.size.width) { previewBaseWidth = $0 }
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isReplaying ? .leading : .center)
                .padding(.leading, isReplaying ? inset : 0)
        }
    }
}
