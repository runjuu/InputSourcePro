import SwiftUI

struct IndicatorView: NSViewControllerRepresentable {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var indicatorVM: IndicatorVM
    @EnvironmentObject var inputSourceVM: InputSourceVM

    var previewCapsLockOverride: Bool? = nil

    func makeNSViewController(context _: Context) -> IndicatorViewController {
        return IndicatorViewController(layout: .preview)
    }

    func updateNSViewController(_ indicatorViewController: IndicatorViewController, context _: Context) {
        let mode = preferencesVM.preferences.appearanceMode
        indicatorViewController.view.appearance = NSAppearance(
            named: mode == .dark ? .darkAqua : .aqua
        )
        indicatorViewController.prepare(config: IndicatorViewConfig(
            inputSource: indicatorVM.state.inputSource,
            kind: preferencesVM.preferences.indicatorKind,
            size: preferencesVM.preferences.indicatorSize ?? .medium,
            bgColor: NSColor(preferencesVM.preferences.indicatorBackgroundColor),
            textColor: NSColor(preferencesVM.preferences.indicatorForgegroundColor),
            showsCapsLock: previewCapsLockOverride ?? (preferencesVM.preferences.isShowCapsLockStatus && indicatorVM.isCapsLockOn),
            appearanceMode: mode,
            customSize: CGFloat(preferencesVM.preferences.effectiveIndicatorSizeHeight),
            opacity: preferencesVM.preferences.indicatorOpacity,
            glassStyle: preferencesVM.preferences.indicatorGlassStyle ?? .clear,
            glassTint: preferencesVM.preferences.indicatorGlassTint,
            glassCornerRoundness: preferencesVM.preferences.effectiveIndicatorGlassCornerRoundness,
            alwaysActiveGlass: preferencesVM.preferences.isIndicatorAlwaysActiveGlass,
            capsLockGlassStyle: preferencesVM.preferences.indicatorCapsLockGlassStyle ?? .connected
        ))

        indicatorViewController.refresh()
    }
}

struct DumpIndicatorView: NSViewControllerRepresentable {
    let config: IndicatorViewConfig

    init(config: IndicatorViewConfig) {
        self.config = config
    }

    func makeNSViewController(context _: Context) -> IndicatorViewController {
        return IndicatorViewController(layout: .preview)
    }

    func updateNSViewController(_ indicatorViewController: IndicatorViewController, context _: Context) {
        if let mode = config.appearanceMode {
            indicatorViewController.view.appearance = NSAppearance(
                named: mode == .dark ? .darkAqua : .aqua
            )
        }
        indicatorViewController.prepare(config: config)
        indicatorViewController.refresh()
    }
}
