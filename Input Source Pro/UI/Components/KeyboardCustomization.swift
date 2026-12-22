import SwiftUI

struct KeyboardCustomization: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    let inputSource: InputSource

    let columns = [
        GridItem(.fixed(100), alignment: .trailing),
        GridItem(.flexible(minimum: 50, maximum: .infinity), alignment: .leading),
    ]

    let indicatorColumns = [
        GridItem(.flexible(minimum: 50, maximum: .infinity), alignment: .center),
        GridItem(.flexible(minimum: 50, maximum: .infinity), alignment: .center),
    ]

    var body: some View {
        VStack(alignment: .leading) {
            ZStack {
                LazyVGrid(columns: indicatorColumns) {
                    DumpIndicatorView(config: IndicatorViewConfig(
                        inputSource: inputSource,
                        kind: .alwaysOn,
                        size: preferencesVM.preferences.indicatorSize ?? .medium,
                        bgColor: NSColor(bgColor.wrappedValue),
                        textColor: NSColor(textColor.wrappedValue),
                        appearanceMode: preferencesVM.preferences.appearanceMode,
                        customSize: CGFloat(preferencesVM.preferences.effectiveIndicatorSizeHeight),
                        opacity: preferencesVM.preferences.indicatorOpacity,
                        glassStyle: preferencesVM.preferences.indicatorGlassStyle ?? .clear,
                        glassTint: preferencesVM.preferences.indicatorGlassTint,
                        glassCornerRoundness: preferencesVM.preferences.effectiveIndicatorGlassCornerRoundness(for: .alwaysOn),
                        alwaysActiveGlass: preferencesVM.preferences.isIndicatorAlwaysActiveGlass
                    ))
                    .fixedSize()

                    DumpIndicatorView(config: IndicatorViewConfig(
                        inputSource: inputSource,
                        kind: preferencesVM.preferences.indicatorKind,
                        size: preferencesVM.preferences.indicatorSize ?? .medium,
                        bgColor: NSColor(bgColor.wrappedValue),
                        textColor: NSColor(textColor.wrappedValue),
                        appearanceMode: preferencesVM.preferences.appearanceMode,
                        customSize: CGFloat(preferencesVM.preferences.effectiveIndicatorSizeHeight),
                        opacity: preferencesVM.preferences.indicatorOpacity,
                        glassStyle: preferencesVM.preferences.indicatorGlassStyle ?? .clear,
                        glassTint: preferencesVM.preferences.indicatorGlassTint,
                        glassCornerRoundness: preferencesVM.preferences.effectiveIndicatorGlassCornerRoundness,
                        alwaysActiveGlass: preferencesVM.preferences.isIndicatorAlwaysActiveGlass
                    ))
                    .fixedSize()

                    Text("Always-On Indicator Style")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                        .shadow(color: .black.opacity(0.55), radius: 2, y: 1)

                    Text("Keyboard Indicator Style")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                        .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                }
                .padding()
                .itemSectionStyle()

                VStack {
                    Spacer()

                    HStack {
                        Spacer()
                        Button(action: { preferencesVM.resetKeyboardColors(inputSource) }) {
                            Text("Use Global Colors")
                        }
                        .buttonStyle(GhostButton(icon: Image(systemName: "arrow.clockwise")))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    }
                }
                .padding(.trailing, 4)
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 14)
            .environment(\.colorScheme, preferencesVM.preferences.appearanceMode == .dark ? .dark : .light)

            SystemColorSchemeRow(
                background: bgColor,
                foreground: textColor,
                defaultBackground: preferencesVM.preferences.appearanceMode == .dark
                    ? IndicatorColor.background.dark
                    : IndicatorColor.background.light,
                defaultForeground: preferencesVM.preferences.appearanceMode == .dark
                    ? IndicatorColor.forgeground.dark
                    : IndicatorColor.forgeground.light,
                isDefaultOverride: isUsingGlobalColors,
                onSelectDefault: { preferencesVM.resetKeyboardColors(inputSource) }
            )
        }
        .padding(.vertical, 8)
        .onDisappear {
            NSColorPanel.shared.close()
        }
    }

    static func customColorPickerView(
        for inputSource: InputSource,
        preferencesVM: PreferencesVM
    ) -> some View {
        let bindings = makeBindings(for: inputSource, preferencesVM: preferencesVM)
        return SystemColorSchemeCustomPickerContent(
            background: bindings.background,
            foreground: bindings.foreground
        )
    }

    private static func makeBindings(
        for inputSource: InputSource,
        preferencesVM: PreferencesVM
    ) -> (background: Binding<Color>, foreground: Binding<Color>) {
        let background = Binding(
            get: { preferencesVM.getBgColor(inputSource) },
            set: { color in
                preferencesVM.updateKeyboardConfig(inputSource) { $0.bgColor = color }
            }
        )
        let foreground = Binding(
            get: { preferencesVM.getTextColor(inputSource) },
            set: { color in
                preferencesVM.updateKeyboardConfig(inputSource) { $0.textColor = color }
            }
        )
        return (background, foreground)
    }

    private var isUsingGlobalColors: Bool {
        guard let config = preferencesVM.getKeyboardConfig(inputSource) else { return true }
        return config.bgColor == nil && config.textColor == nil
    }

    private var textColor: Binding<Color> {
        Self.makeBindings(for: inputSource, preferencesVM: preferencesVM).foreground
    }

    private var bgColor: Binding<Color> {
        Self.makeBindings(for: inputSource, preferencesVM: preferencesVM).background
    }
}
