import AppKit
import Foundation

extension IndicatorWindowController {
    func getAppSize() -> CGSize? {
        return indicatorVC.fittingSize.map { CGSize(width: ceil($0.width), height: ceil($0.height)) }
    }

    func updateIndicator(event: IndicatorVM.ActivateEvent, inputSource: InputSource) {
        displayEvent = event
        let preferences = preferencesVM.preferences
        let config = preferencesVM.indicatorConfig(
            for: inputSource, badge: Self.statusBadge(for: event), isCapsLockOn: indicatorVM.isCapsLockOn
        )
        window?.appearance = config.appearance
        (window as? FloatWindow)?.forcesActiveGlassAppearance = config.alwaysActiveGlass
        IndicatorDiagnostics.record("indicator.content event=\(event.diagnosticDescription) source=\(inputSource.persistentIdentifier) kind=\(preferences.indicatorKind) capsLock=\(indicatorVM.isCapsLockOn) showCapsLock=\(preferences.isShowCapsLockStatus) active=\(isActive)")

        indicatorVC.prepare(config: config)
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
        var point = position.point
        if position.kind.isInputArea, displayMode == .normal || indicatorVC.config?.badge != nil,
           let width = getAppSize()?.width
        {
            let screens = NSScreen.screens
            let screen = screens.first { $0.frame.contains(point) }
                ?? screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
            if let frame = screen?.frame {
                point.x = max(frame.minX, min(point.x, frame.maxX - width))
            }
        }
        indicatorVC.refresh(at: point, displayMode: displayMode)
        IndicatorDiagnostics.record("indicator.moved frame=\(String(describing: window?.frame))")
    }
}

extension IndicatorViewController {
    var alwaysOnIndicatorHeight: CGFloat? {
        if config?.badge != nil { return fittingSize?.height }
        return (nextAlwaysOnView ?? alwaysOnView)?.fittingSize.height
    }
}
