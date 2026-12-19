import AppKit
import AXSwift
import Carbon
import Combine
import CombineExt
import SnapKit

@MainActor
class IndicatorWindowController: FloatWindowController {
    let permissionsVM: PermissionsVM
    let preferencesVM: PreferencesVM
    let indicatorVM: IndicatorVM
    let applicationVM: ApplicationVM
    let inputSourceVM: InputSourceVM

    let indicatorVC = IndicatorViewController()
    let alwaysOnIndicator = AlwaysOnIndicatorWindowController()

    private var visibility = DefaultIndicatorVisibility()

    var isActive: Bool {
        get { visibility.isActive }
        set {
            let oldValue = visibility.isActive
            visibility.setActive(newValue)
            IndicatorDiagnostics.record("indicator.active old=\(oldValue) requested=\(newValue) new=\(isActive) suppressed=\(visibility.isSuppressed) frame=\(String(describing: window?.frame))")
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if isActive {
                alwaysOnIndicator.isDefaultIndicatorVisible = true
                if reduceMotion {
                    indicatorVC.view.alphaValue = 1
                } else {
                    indicatorVC.view.animator().alphaValue = 1
                }
                window?.displayIfNeeded()
                active()
            } else {
                stopMouseFollowSmoothing(resetPosition: true)
                if reduceMotion {
                    indicatorVC.view.alphaValue = 0
                } else {
                    indicatorVC.view.animator().alphaValue = 0
                }
                deactive()
                alwaysOnIndicator.isDefaultIndicatorVisible = false
            }
        }
    }

    var mouseSmoother = AlwaysNearMouse.MouseFollowSmoother()
    var mouseFollowTimer: Foundation.Timer?
    var lastMouseSmoothTimestamp: CFTimeInterval = 0

    func updateDefaultIndicatorSuppression(alwaysOnPosition: CGPoint?) {
        visibility.update(
            alwaysOnPosition: alwaysOnPosition,
            preferCaret: preferencesVM.preferences.tryToDisplayIndicatorNearCursor
        )
        if visibility.isSuppressed {
            isActive = false
        }
    }

    var cancelBag = CancelBag()

    init(
        permissionsVM: PermissionsVM,
        preferencesVM: PreferencesVM,
        indicatorVM: IndicatorVM,
        applicationVM: ApplicationVM,
        inputSourceVM: InputSourceVM
    ) {
        self.permissionsVM = permissionsVM
        self.preferencesVM = preferencesVM
        self.indicatorVM = indicatorVM
        self.applicationVM = applicationVM
        self.inputSourceVM = inputSourceVM

        super.init()

        contentViewController = indicatorVC

        IndicatorDiagnostics.record("indicator.init screens=\(NSScreen.screens.map { "frame=\($0.frame) visible=\($0.visibleFrame) scale=\($0.backingScaleFactor)" })")

        let indicatorVM = self.indicatorVM
        let indicatorPublisher = indicatorVM.activateEventPublisher
            .receive(on: DispatchQueue.main)
            .map { (event: $0, inputSource: indicatorVM.state.inputSource) }
            .flatMapLatest { [weak self] params -> AnyPublisher<Void, Never> in
                let event = params.event
                let inputSource = params.inputSource
                IndicatorDiagnostics.record("activation.received event=\(event.diagnosticDescription) renderedSource=\(inputSource.persistentIdentifier) frontPID=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)")

                guard let self = self else { return Empty().eraseToAnyPublisher() }
                return self.activationPublisher(event: event, inputSource: inputSource)
            }
            .eraseToAnyPublisher()

        // While the indicator is pinned to the mouse (see watchAlwaysNearMouse),
        // that pipeline owns visibility and position, so this one stays idle.
        let isAlwaysNearMouse = preferencesVM.$preferences
            .map(\.isAlwaysDisplayIndicatorNearMouseEnabled)
            .removeDuplicates()

        Publishers.CombineLatest(indicatorVM.indicatorIsSuspendedPublisher, isAlwaysNearMouse)
            .map { isSuspended, isAlwaysNearMouse in isSuspended || isAlwaysNearMouse }
            .removeDuplicates()
            .flatMapLatest { [weak self] isIdle -> AnyPublisher<Void, Never> in
                IndicatorDiagnostics.record("activation.pipeline idle=\(isIdle)")
                if isIdle { return self?.justHidePublisher() ?? Empty().eraseToAnyPublisher() }
                return indicatorPublisher
            }
            .sink { _ in }
            .store(in: cancelBag)

        watchAlwaysNearMouse()
        watchAlwaysOnIndicator()

        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isActive else { return }
                self.active()
            }
            .store(in: cancelBag)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func activationPublisher(
        event: IndicatorVM.ActivateEvent,
        inputSource: InputSource
    ) -> AnyPublisher<Void, Never> {
        guard let appKind = applicationVM.appKind,
              !preferencesVM.isHideIndicator(appKind)
        else {
            IndicatorDiagnostics.record("activation.hide reason=missing-or-excluded-app")
            return justHidePublisher()
        }

        let app = appKind.getApp()

        let mode = Self.activationMode(
            event: event,
            focusedField: preferencesVM.needDetectFocusedFieldChanges(app: app)
        )
        IndicatorDiagnostics.record("activation.mode mode=\(mode) app=\(app.bundleIdentifier ?? "?") pid=\(app.processIdentifier)")
        // A caret lookup now would target the temporary input window, not the app it took focus from.
        // Mouse and screen positions don't look one up; the always-on indicator's suppression check does.
        // The caret helper's sample from before the focus steal needs no lookup and places it right away.
        if mode != .hide, InputSourceSwitcher.isTemporaryInputWindowInProgress,
           preferencesVM.positionsNearCaret(app: app) || preferencesVM.preferences.isAlwaysOnIndicatorEnabled,
           CaretPalette.shared.point(for: app) == nil
        {
            IndicatorDiagnostics.record("activation.deferred reason=temporary-input-window")
            return InputSourceSwitcher.temporaryInputWindowRestored
                .first()
                .receive(on: DispatchQueue.main)
                .flatMap { [weak self] _ -> AnyPublisher<Void, Never> in
                    self?.activationPublisher(event: event, inputSource: inputSource) ?? Empty().eraseToAnyPublisher()
                }
                .eraseToAnyPublisher()
        }
        switch mode {
        case .hide:
            return justHidePublisher()
        case .autoShow:
            return autoShowPublisher(event: event, inputSource: inputSource, appKind: appKind)
        case .autoHide:
            return autoHidePublisher(event: event, inputSource: inputSource, appKind: appKind)
        }
    }
}

extension IndicatorWindowController {
    struct DefaultIndicatorVisibility {
        private(set) var isActive = false
        private(set) var isSuppressed = false

        mutating func update(alwaysOnPosition: CGPoint?, preferCaret: Bool) {
            isSuppressed = !preferCaret && alwaysOnPosition != nil
            if isSuppressed { isActive = false }
        }

        mutating func setActive(_ active: Bool) {
            isActive = active && !isSuppressed
        }
    }

    enum ActivationMode {
        case hide, autoHide, autoShow
    }

    static func activationMode(
        event: IndicatorVM.ActivateEvent,
        focusedField: Bool
    ) -> ActivationMode {
        if event.isJustHide {
            return .hide
        }

        if focusedField {
            return .autoShow
        }

        return event.isAppChangesWithUnchangedInputSource ? .hide : .autoHide
    }
}
