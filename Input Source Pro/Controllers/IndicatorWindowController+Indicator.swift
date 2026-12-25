import AppKit
import Foundation

extension IndicatorWindowController {
    func getAppSize() -> CGSize? {
        return indicatorVC.fittingSize.map { CGSize(width: ceil($0.width), height: ceil($0.height)) }
    }

    func updateIndicator(event: IndicatorVM.ActivateEvent, inputSource: InputSource) {
        let preferences = preferencesVM.preferences
        let explicitAppearanceMode: Preferences.AppearanceMode? = preferences.isAutoAppearanceMode ? nil : preferences.appearanceMode
        window?.appearance = explicitAppearanceMode.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        (window as? FloatWindow)?.forcesActiveGlassAppearance = preferences.isIndicatorAlwaysActiveGlass
        IndicatorDiagnostics.record("indicator.content event=\(event.diagnosticDescription) source=\(inputSource.persistentIdentifier) kind=\(preferences.indicatorKind) capsLock=\(indicatorVM.isCapsLockOn) showCapsLock=\(preferences.isShowCapsLockStatus) active=\(isActive)")

        if let badge = Self.statusBadge(for: event) {
            indicatorVC.prepare(config: IndicatorViewConfig(
                inputSource: inputSource,
                kind: preferences.indicatorKind,
                size: preferences.indicatorSize ?? .medium,
                bgColor: preferencesVM.defaultIndicatorBgNSColor,
                textColor: preferencesVM.defaultIndicatorTextNSColor,
                badge: badge,
                appearanceMode: explicitAppearanceMode,
                customSize: CGFloat(preferences.effectiveIndicatorSizeHeight),
                opacity: preferences.indicatorOpacity,
                glassStyle: preferences.indicatorGlassStyle ?? .clear,
                glassTint: preferences.indicatorGlassTint,
                glassCornerRoundness: preferences.effectiveIndicatorGlassCornerRoundness,
                alwaysActiveGlass: preferences.isIndicatorAlwaysActiveGlass
            ))

            return
        }

        indicatorVC.prepare(config: IndicatorViewConfig(
            inputSource: inputSource,
            kind: preferences.indicatorKind,
            size: preferences.indicatorSize ?? .medium,
            bgColor: preferencesVM.getBgNSColor(inputSource),
            textColor: preferencesVM.getTextNSColor(inputSource),
            showsCapsLock: preferences.isShowCapsLockStatus && indicatorVM.isCapsLockOn,
            appearanceMode: explicitAppearanceMode,
            customSize: CGFloat(preferences.effectiveIndicatorSizeHeight),
            opacity: preferences.indicatorOpacity,
            glassStyle: preferences.indicatorGlassStyle ?? .clear,
            glassTint: preferences.indicatorGlassTint,
            glassCornerRoundness: preferences.effectiveIndicatorGlassCornerRoundness,
            alwaysActiveGlass: preferences.isIndicatorAlwaysActiveGlass,
            capsLockGlassStyle: preferences.indicatorCapsLockGlassStyle ?? .connected
        ))
    }

    static func statusBadge(for event: IndicatorVM.ActivateEvent) -> IndicatorViewConfig.Badge? {
        guard case let .functionKeyModeChanges(mode) = event else { return nil }
        return .init(glyph: mode.badgeGlyph, title: mode.displayName)
    }

    func moveIndicator(
        position: PreferencesVM.IndicatorPositionInfo,
        displayMode: IndicatorViewController.DisplayMode = .normal
    ) {
        lastMovePositionKind = position.kind
        IndicatorDiagnostics.record("indicator.move kind=\(position.kind) point=\(position.point) before=\(String(describing: window?.frame)) fitting=\(String(describing: getAppSize()))")
        indicatorVC.refresh(at: position.point, displayMode: displayMode)
        IndicatorDiagnostics.record("indicator.moved frame=\(String(describing: window?.frame))")
    }
}
