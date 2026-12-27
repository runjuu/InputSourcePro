import SwiftUI

struct CustomizedIndicatorView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    let inputSource: InputSource
    var kind: IndicatorKind?

    var body: some View {
        let preferences = preferencesVM.preferences
        let previewKind = kind ?? preferences.indicatorKind
        DumpIndicatorView(config: IndicatorViewConfig(
            inputSource: inputSource,
            kind: previewKind,
            size: preferences.indicatorSize ?? .medium,
            bgColor: NSColor(preferencesVM.getBgColor(inputSource)),
            textColor: NSColor(preferencesVM.getTextColor(inputSource)),
            appearanceMode: preferences.appearanceMode,
            customSize: CGFloat(preferences.effectiveIndicatorSizeHeight),
            opacity: preferences.indicatorOpacity,
            glassStyle: preferences.indicatorGlassStyle ?? .clear,
            glassTint: preferences.indicatorGlassTint,
            glassCornerRoundness: preferences.effectiveIndicatorGlassCornerRoundness(for: previewKind),
            alwaysActiveGlass: preferences.isIndicatorAlwaysActiveGlass
        ))
    }
}
