import SwiftUI

struct IndicatorView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var indicatorVM: IndicatorVM

    var previewCapsLockOverride: Bool? = nil

    var body: some View {
        DumpIndicatorView(config: IndicatorViewConfig(
            inputSource: indicatorVM.state.inputSource,
            kind: preferencesVM.preferences.indicatorKind,
            size: preferencesVM.preferences.indicatorSize ?? .medium,
            bgColor: NSColor(preferencesVM.preferences.indicatorBackgroundColor),
            textColor: NSColor(preferencesVM.preferences.indicatorForgegroundColor),
            showsCapsLock: previewCapsLockOverride ?? (preferencesVM.preferences.isShowCapsLockStatus && indicatorVM.isCapsLockOn),
            appearanceMode: preferencesVM.preferences.appearanceMode,
            customSize: CGFloat(preferencesVM.preferences.effectiveIndicatorSizeHeight),
            opacity: preferencesVM.preferences.indicatorOpacity,
            glassStyle: preferencesVM.preferences.indicatorGlassStyle ?? .clear,
            glassTint: preferencesVM.preferences.indicatorGlassTint,
            glassCornerRoundness: preferencesVM.preferences.effectiveIndicatorGlassCornerRoundness,
            alwaysActiveGlass: preferencesVM.preferences.isIndicatorAlwaysActiveGlass,
            capsLockGlassStyle: preferencesVM.preferences.indicatorCapsLockGlassStyle ?? .connected
        ))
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

    @available(macOS 13.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: IndicatorViewController, context: Context) -> CGSize? {
        let size = nsViewController.view.intrinsicContentSize
        return CGSize(width: min(proposal.width ?? size.width, size.width), height: size.height)
    }

    func updateNSViewController(_ indicatorViewController: IndicatorViewController, context _: Context) {
        indicatorViewController.view.appearance = config.appearance
        indicatorViewController.prepare(config: config)
        indicatorViewController.refresh()
    }
}
