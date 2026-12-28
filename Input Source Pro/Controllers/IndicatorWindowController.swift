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
    var displayEvent = IndicatorVM.ActivateEvent.justHide {
        didSet { updateDefaultIndicatorSuppression(alwaysOnPosition: alwaysOnIndicator.position) }
    }
    var lastMovePositionKind: IndicatorActuallyPositionKind?
    private var visibilityAnimationGeneration = 0

    var isActive: Bool {
        get { visibility.isActive }
        set {
            let oldValue = visibility.isActive
            visibility.setActive(newValue)
            IndicatorDiagnostics.record("indicator.active old=\(oldValue) requested=\(newValue) new=\(isActive) suppressed=\(visibility.isSuppressed) frame=\(String(describing: window?.frame))")
            visibilityAnimationGeneration += 1
            let generation = visibilityAnimationGeneration
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let effectiveStyle: IndicatorAnimationStyle = reduceMotion
                ? .none
                : (preferencesVM.preferences.indicatorAnimationStyle ?? .pop)
            let animationSpeed = preferencesVM.preferences.effectiveIndicatorAnimationSpeed
            let contentView = indicatorVC.view
            contentView.wantsLayer = true

            if isActive {
                alwaysOnIndicator.isDefaultIndicatorVisible = true
                if effectiveStyle == .none {
                    contentView.layer?.removeAnimation(forKey: "indicatorTransform")
                    contentView.layer?.transform = CATransform3DIdentity
                    contentView.alphaValue = 1
                    window?.displayIfNeeded()
                    active()
                } else {
                    let startTransform = animationTransform(for: effectiveStyle, isPresenting: true, in: contentView)
                    if !oldValue {
                        contentView.layer?.removeAnimation(forKey: "indicatorTransform")
                        contentView.alphaValue = 0
                        contentView.layer?.transform = startTransform
                    }
                    window?.displayIfNeeded()
                    active()

                    let alphaDuration: TimeInterval
                    let alphaCurve: CAMediaTimingFunction
                    switch effectiveStyle {
                    case .fade:
                        alphaDuration = 0.18
                        alphaCurve = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1.0)
                    case .pop:
                        alphaDuration = 0.18
                        alphaCurve = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    case .slide:
                        alphaDuration = 0.20
                        alphaCurve = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    case .none:
                        alphaDuration = 0
                        alphaCurve = CAMediaTimingFunction(name: .linear)
                    }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = Self.scaledAnimationDuration(alphaDuration, speed: animationSpeed)
                        context.timingFunction = alphaCurve
                        contentView.animator().alphaValue = 1
                    }
                    if (effectiveStyle == .pop || effectiveStyle == .slide), let layer = contentView.layer {
                        let baseStiffness: CGFloat = effectiveStyle == .pop ? 420 : 380
                        let baseDamping: CGFloat = effectiveStyle == .pop ? 28 : 30
                        let springParams = Self.scaledSpringParameters(
                            stiffness: baseStiffness,
                            damping: baseDamping,
                            speed: animationSpeed
                        )
                        let spring = CASpringAnimation(keyPath: "transform")
                        spring.mass = 1.0
                        spring.stiffness = springParams.stiffness
                        spring.damping = springParams.damping
                        spring.initialVelocity = (effectiveStyle == .pop ? 2.0 : 1.5) * CGFloat(animationSpeed)
                        spring.fromValue = oldValue ? (layer.presentation()?.transform ?? layer.transform) : startTransform
                        spring.toValue = CATransform3DIdentity
                        spring.duration = spring.settlingDuration
                        layer.transform = CATransform3DIdentity
                        layer.add(spring, forKey: "indicatorTransform")
                    }
                }
            } else {
                stopMouseFollowSmoothing(resetPosition: true)
                if effectiveStyle == .none || !oldValue {
                    contentView.layer?.removeAnimation(forKey: "indicatorTransform")
                    contentView.layer?.transform = CATransform3DIdentity
                    contentView.alphaValue = 0
                    deactive()
                    alwaysOnIndicator.isDefaultIndicatorVisible = false
                } else {
                    let endTransform = animationTransform(for: effectiveStyle, isPresenting: false, in: contentView)
                    let duration = Self.scaledAnimationDuration(0.16, speed: animationSpeed)
                    let hideCurve = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 1.0, 1.0)
                    if (effectiveStyle == .pop || effectiveStyle == .slide), let layer = contentView.layer {
                        let animation = CABasicAnimation(keyPath: "transform")
                        animation.fromValue = layer.presentation()?.transform ?? layer.transform
                        animation.toValue = endTransform
                        animation.duration = duration
                        animation.timingFunction = hideCurve
                        layer.transform = endTransform
                        layer.add(animation, forKey: "indicatorTransform")
                    }
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = duration
                        context.timingFunction = hideCurve
                        contentView.animator().alphaValue = 0
                    }, completionHandler: { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self, self.visibilityAnimationGeneration == generation, !self.isActive else { return }
                            self.indicatorVC.view.layer?.removeAnimation(forKey: "indicatorTransform")
                            self.indicatorVC.view.layer?.transform = CATransform3DIdentity
                            self.deactive()
                            self.alwaysOnIndicator.isDefaultIndicatorVisible = false
                        }
                    })
                }
            }
        }
    }

    static func scaledAnimationDuration(_ baseDuration: TimeInterval, speed: Double) -> TimeInterval {
        let effectiveSpeed = Preferences.clampedIndicatorAnimationSpeed(speed)
        return baseDuration / effectiveSpeed
    }

    static func scaledSpringParameters(
        stiffness: CGFloat,
        damping: CGFloat,
        speed: Double
    ) -> (stiffness: CGFloat, damping: CGFloat) {
        let s = CGFloat(Preferences.clampedIndicatorAnimationSpeed(speed))
        return (stiffness * s * s, damping * s)
    }

    private func animationTransform(
        for style: IndicatorAnimationStyle,
        isPresenting: Bool,
        in view: NSView
    ) -> CATransform3D {
        switch style {
        case .none, .fade:
            return CATransform3DIdentity
        case .pop:
            return centeredScaleTransform(isPresenting ? 0.88 : 0.90, in: view)
        case .slide:
            let offset = Self.slideOffsetY(for: lastMovePositionKind, preferences: preferencesVM.preferences)
            return CATransform3DMakeTranslation(0, offset, 0)
        }
    }

    static func slideOffsetY(for position: IndicatorActuallyPositionKind?, preferences: Preferences) -> CGFloat {
        switch position {
        case .inputCursor, .inputRect:
            return preferences.indicatorCaretPosition == .below ? 6 : -6
        case .nearMouse:
            return 5
        case .windowCorner, .screenCorner:
            switch preferences.indicatorPositionAlignment ?? .bottomRight {
            case .topLeft, .topCenter, .topRight:
                return 6
            default:
                return -6
            }
        case .floatingApp, nil:
            return -6
        }
    }

    private func centeredScaleTransform(_ scale: CGFloat, in view: NSView) -> CATransform3D {
        let midX = view.bounds.midX
        let midY = view.bounds.midY
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, midX, midY, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -midX, -midY, 0)
        return transform
    }

    struct PinnedPlacementRequest {
        let placed: Future<Void, Never>.Promise
        private(set) var needsLookup = true

        mutating func takeLookup() -> Bool {
            defer { needsLookup = false }
            return needsLookup
        }
    }

    var pendingPinnedPlacement: PinnedPlacementRequest?
    var mouseSmoother = AlwaysNearMouse.MouseFollowSmoother()
    var mouseFollowTimer: Foundation.Timer?
    var lastMouseSmoothTimestamp: CFTimeInterval = 0

    func updateDefaultIndicatorSuppression(alwaysOnPosition: CGPoint?) {
        visibility.update(
            alwaysOnPosition: preferencesVM.prefersStandaloneDot(for: displayEvent) ? alwaysOnPosition : nil,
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
           preferencesVM.positionsNearCaret(app: app) || preferencesVM.prefersStandaloneDot(for: event),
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
