import AppKit
import AXSwift
import Combine
import CombineExt

// MARK: - Default indicator: auto hide

extension IndicatorWindowController {
    var standaloneCaretHeight: CGFloat? {
        indicatorVC.config?.badge == nil ? indicatorVC.alwaysOnIndicatorHeight : alwaysOnIndicator.indicatorHeight
    }

    func autoHidePublisher(
        event: IndicatorVM.ActivateEvent,
        inputSource: InputSource,
        appKind: AppKind
    ) -> AnyPublisher<Void, Never> {
        let traceID = UUID().uuidString
        IndicatorDiagnostics.record("show.begin id=\(traceID) event=\(event.diagnosticDescription) source=\(inputSource.persistentIdentifier) pid=\(appKind.getApp().processIdentifier)")
        return Just(event)
            .tap { [weak self] in self?.updateIndicator(event: $0, inputSource: inputSource) }
            .flatMapLatest { [weak self] _ -> AnyPublisher<Bool, Never> in
                guard let self = self,
                      let appSize = self.getAppSize()
                else {
                    IndicatorDiagnostics.record("show.skipped id=\(traceID) reason=missing-controller-or-size")
                    return Empty().eraseToAnyPublisher()
                }

                return self.preferencesVM
                    .getIndicatorPositionPublisher(
                        appSize: appSize, app: appKind.getApp(), event: event,
                        alwaysOnHeight: { [weak self] in self?.standaloneCaretHeight },
                        isAlwaysOnVisible: { [weak self] in self?.alwaysOnIndicator.position != nil },
                        traceID: traceID
                    )
                    .compactMap { $0 }
                    .first()
                    .tap {
                        IndicatorDiagnostics.record("show.position id=\(traceID) kind=\($0.kind) point=\($0.point)")
                        self.moveIndicator(position: $0)
                    }
                    .flatMapLatest { _ -> AnyPublisher<Bool, Never> in
                        let hidden = Self.autoHideSignalPublisher(
                            hideDelay: self.preferencesVM.preferences.effectiveIndicatorHideDelay,
                            traceID: traceID,
                            hoverPublisher: self.indicatorVC.hoverableView.hoverdPublisher
                        )
                        .share()
                        let visibility = hidden
                            .mapTo(false)
                            .prepend(true)
                            .eraseToAnyPublisher()
                        let app = appKind.getApp()
                        // Only where the indicator is set to show at the caret: elsewhere it stays where it was put.
                        guard self.preferencesVM.terminalPanel == app,
                              self.preferencesVM.positionsNearCaret(app: app)
                        else { return visibility }

                        let followed = Self.panelCaretPublisher(
                            changes: CaretPalette.shared.changes,
                            point: {
                                CaretPalette.shared.point(
                                    for: app, layout: self.preferencesVM.caretLayout(indicatorHeight: appSize.height)
                                )
                            },
                            until: hidden.eraseToAnyPublisher()
                        )
                        .tap { point in
                            IndicatorDiagnostics.record("show.follow id=\(traceID) point=\(point)")
                            self.moveIndicator(position: (.inputCursor, point))
                        }
                        .ignoreOutput()
                        .map { _ in true }
                        return visibility.merge(with: followed).eraseToAnyPublisher()
                    }
                    .eraseToAnyPublisher()
            }
            .replaceEmpty(with: false)
            .tap { [weak self] isActive in
                IndicatorDiagnostics.record("show.visibility id=\(traceID) active=\(isActive)")
                self?.isActive = isActive
            }
            .mapToVoid()
            .handleEvents(
                receiveCompletion: { _ in IndicatorDiagnostics.record("show.complete id=\(traceID)") },
                receiveCancel: { IndicatorDiagnostics.record("show.cancel id=\(traceID)") }
            )
            .eraseToAnyPublisher()
    }

    static func autoHideSignalPublisher(
        hideDelay: TimeInterval,
        traceID: String = "",
        hoverPublisher: AnyPublisher<Bool, Never>,
        delay: @escaping (TimeInterval) -> AnyPublisher<Void, Never> = {
            Timer.delay(seconds: $0).mapToVoid().eraseToAnyPublisher()
        }
    ) -> AnyPublisher<Void, Never> {
        Publishers.Merge(
            delay(hideDelay)
                .handleEvents(receiveOutput: { _ in
                    IndicatorDiagnostics.record("show.hide id=\(traceID) reason=timeout")
                }),
            hoverPublisher
                .filter { $0 }
                .first()
                .flatMapLatest { _ in
                    delay(0.15)
                        .handleEvents(receiveOutput: { _ in
                            IndicatorDiagnostics.record("show.hide id=\(traceID) reason=hover")
                        })
                }
        )
        .first()
        .eraseToAnyPublisher()
    }
}

// MARK: - Default indicator: auto show

extension IndicatorWindowController {
    func focusedInputChanges() -> AnyPublisher<Void, Never> {
        let apps = applicationVM.$appKind
            .combineLatest(preferencesVM.$preferences.map(\.isActiveWhenFocusedElementChangesEnabled).removeDuplicates())
            .map { [preferencesVM] context, enabled -> NSRunningApplication? in
                guard enabled, let context, !preferencesVM.isHideIndicator(context),
                      preferencesVM.isAbleToQueryLocation(context.getApp()) else { return nil }
                return context.getApp()
            }
            .eraseToAnyPublisher()
        return Self.focusedInputChanges(apps: apps) { [preferencesVM] app in
            let terminal = Terminal(app)
            IndicatorDiagnostics.record("focus.watch pid=\(app.processIdentifier)")
            return app.watchAX([.focusedUIElementChanged], [.application, .window], attachImmediately: true)
                .compactMap { event -> FocusedField<UIElement>? in
                    guard let element = app.focusedUIElement(preferencesVM: preferencesVM) else { return nil }
                    let role = try? element.role()
                    let secondary = terminal != nil && Self.isSecondaryTerminalField(
                        terminal: terminal, role: role, subrole: try? element.subrole(),
                        description: try? element.attribute(.description)
                    )
                    var inTerminalPanel: Bool?
                    if terminal == .ghostty, preferencesVM.isTerminalEnabled(.ghostty),
                       let window: UIElement = try? element.attribute(.window) {
                        let subrole: String? = try? window.attribute(.subrole)
                        inTerminalPanel = TerminalPanelFocus.Attributes(
                            isFrontmost: true, focusedWindowSubrole: subrole
                        ).focus.map { $0 == .panel }
                    }
                    return FocusedField(
                        element: element, isInput: role == .textArea || role == .textField || role == .comboBox,
                        secondary: secondary, attached: event.notification == nil, inTerminalPanel: inTerminalPanel
                    )
                }
                .eraseToAnyPublisher()
        } shouldShow: { [applicationVM] app, secondary, returning in
            applicationVM.shouldShowFieldImmediately(in: app, secondary: secondary, returning: returning)
        }
    }

    struct FocusedField<Element: Equatable> {
        let element: Element
        let isInput: Bool
        let secondary: Bool
        let attached: Bool
        var inTerminalPanel: Bool? = nil
    }

    static func isSecondaryTerminalField(
        terminal: Terminal?, role: Role?, subrole: @autoclosure () -> Subrole?,
        description: @autoclosure () -> String?
    ) -> Bool {
        // Rex exposes its palette as a text area, just like a terminal pane.
        role == .textField || role == .comboBox || role == .textArea &&
            (subrole() == .searchField || terminal == .rex && description() == "Command Palette Search")
    }

    static func focusedInputChanges<Element: Equatable>(
        apps: AnyPublisher<NSRunningApplication?, Never>,
        watch: @escaping (NSRunningApplication) -> AnyPublisher<FocusedField<Element>, Never>,
        shouldShow: @escaping (NSRunningApplication, Bool, Bool) -> Bool
    ) -> AnyPublisher<Void, Never> {
        apps.removeDuplicates()
            .flatMapLatest { app -> AnyPublisher<Void, Never> in
                guard let app else { return Empty().eraseToAnyPublisher() }
                return watch(app)
                    .removeDuplicates { $0.element == $1.element && $0.secondary == $1.secondary }
                    .filter(\.isInput)
                    .withPrevious()
                    .filter { previous, current in
                        // Immediate attachment samples the current field. Only a
                        // subsequent focus change should produce a hint.
                        guard !current.attached else { return false }
                        // Ghostty's panel observer already handles the transition
                        // between a window and its panel. Ordinary windows still
                        // need field hints when Automation cannot read the pane.
                        if let old = previous?.inTerminalPanel, let new = current.inTerminalPanel, old != new {
                            return false
                        }
                        return shouldShow(app, current.secondary, previous?.secondary == true)
                    }
                    .handleEvents(receiveOutput: { _ in IndicatorDiagnostics.record("focus.inputChanged pid=\(app.processIdentifier)") })
                    .mapToVoid()
                    .eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    static func focusTriggeredIndicatorPublisher(
        activations: AnyPublisher<IndicatorVM.ActivateEvent, Never> = Empty().eraseToAnyPublisher(),
        inputSource: @autoclosure @escaping () -> InputSource,
        focusedInputs: AnyPublisher<Void, Never>,
        hasKeyboardFocus: @escaping () -> Bool = { true },
        show: @escaping (IndicatorVM.ActivateEvent) -> AnyPublisher<Void, Never>
    ) -> AnyPublisher<Void, Never> {
        let fields = focusedInputs
            // A delayed pane or field update can arrive while a panel still owns the keyboard.
            .filter { hasKeyboardFocus() }
            // Focus changes show the current source, never replay a previous status badge.
            .map { _ in IndicatorVM.ActivateEvent.inputSourceChanges(inputSource(), .noChanges) }
        return activations.merge(with: fields)
            .flatMapLatest { show($0) }
            .eraseToAnyPublisher()
    }
}

extension IndicatorWindowController {
    /// Each new caret point while the indicator shows over a terminal's floating panel: the panel
    /// (Ghostty's quick terminal) slides in after taking focus, so the first point is mid-slide.
    static func panelCaretPublisher(
        changes: AnyPublisher<Void, Never>,
        point: @escaping () -> CGPoint?,
        until hidden: AnyPublisher<Void, Never>
    ) -> AnyPublisher<CGPoint, Never> {
        changes
            .compactMap { point() }
            .removeDuplicates()
            .prefix(untilOutputFrom: hidden)
            .eraseToAnyPublisher()
    }
}

// MARK: - Just hide indicator

extension IndicatorWindowController {
    func justHidePublisher() -> AnyPublisher<Void, Never> {
        Just(true)
            .tap { [weak self] _ in self?.isActive = false }
            .mapToVoid()
            .eraseToAnyPublisher()
    }
}

// MARK: - Always-on indicator

extension IndicatorWindowController {
    func watchAlwaysOnIndicator() {
        let configs = Publishers.CombineLatest4(
            indicatorVM.$state.map(\.inputSource),
            preferencesVM.$preferences,
            preferencesVM.$keyboardConfigs,
            indicatorVM.$isCapsLockOn
        )
        .receive(on: DispatchQueue.main)
        .compactMap { [weak self] inputSource, preferences, _, isCapsLockOn -> IndicatorViewConfig? in
            guard let self = self else { return nil }

            return IndicatorViewConfig(
                inputSource: inputSource,
                kind: .alwaysOn,
                size: preferences.indicatorSize ?? .medium,
                bgColor: self.preferencesVM.getBgNSColor(inputSource),
                textColor: self.preferencesVM.getTextNSColor(inputSource),
                showsCapsLock: preferences.isShowCapsLockStatus && isCapsLockOn,
                appearanceMode: preferences.isAutoAppearanceMode ? nil : preferences.appearanceMode,
                customSize: CGFloat(preferences.effectiveIndicatorSizeHeight),
                opacity: preferences.indicatorOpacity,
                glassStyle: preferences.indicatorGlassStyle ?? .clear,
                glassTint: preferences.indicatorGlassTint,
                glassCornerRoundness: preferences.effectiveIndicatorGlassCornerRoundness(for: .alwaysOn),
                alwaysActiveGlass: preferences.isIndicatorAlwaysActiveGlass,
                capsLockGlassStyle: preferences.indicatorCapsLockGlassStyle ?? .connected
            )
        }
        .eraseToAnyPublisher()

        let positions = Self.alwaysOnPositionPublisher(
            apps: applicationVM.$appKind.eraseToAnyPublisher(),
            context: Publishers.CombineLatest3(
                preferencesVM.$preferences,
                indicatorVM.indicatorIsSuspendedPublisher,
                indicatorVM.$isCapsLockOn
            ).eraseToAnyPublisher(),
            isAppAllowed: { [weak self] appKind in
                guard let self = self else { return false }
                return self.preferencesVM.isAbleToQueryLocation(appKind.getApp()) &&
                    !self.preferencesVM.isHideIndicator(appKind)
            },
            getPosition: { [weak self] app in
                guard let self else { return Just(.hidden).eraseToAnyPublisher() }
                let preferences = self.preferencesVM
                let layouts = self.alwaysOnIndicator.$indicatorHeight
                    .compactMap { $0 }
                    .map { preferences.caretLayout(indicatorHeight: $0) }
                    .eraseToAnyPublisher()
                return Self.caretPlacementPublisher(states: self.caretTrackingPublisher(app: app), layouts: layouts)
                    .removeDuplicates()
                    .eraseToAnyPublisher()
            }
        )

        let suppressDefault = preferencesVM.$preferences
            .map { $0.isAlwaysOnIndicatorEnabled && !$0.tryToDisplayIndicatorNearCursor }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
        let coordinatedPositions = positions
            .combineLatest(suppressDefault)
            .map(\.0)
            .handleEvents(receiveOutput: { [weak self] position in
                // Clear the label before placing the dot, including when their frames overlap.
                self?.updateDefaultIndicatorSuppression(alwaysOnPosition: position)
            })
            .eraseToAnyPublisher()

        alwaysOnIndicator.observe(configs: configs, positions: coordinatedPositions)

        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.alwaysOnIndicator.reorderOnActiveSpace() }
            .store(in: cancelBag)
    }

    static func alwaysOnPositionPublisher(
        context: AnyPublisher<(AppKind?, Preferences, Bool), Never>,
        isAppAllowed: @escaping (AppKind) -> Bool,
        getPosition: @escaping (NSRunningApplication) -> AnyPublisher<AlwaysNearMouse.Placement, Never>
    ) -> AnyPublisher<CGPoint?, Never> {
        context
            .flatMapLatest { appKind, preferences, isSuspended in
                alwaysOnPositionPublisher(
                    apps: Just(appKind).eraseToAnyPublisher(),
                    context: Just((preferences, isSuspended, false)).eraseToAnyPublisher(),
                    isAppAllowed: isAppAllowed,
                    getPosition: getPosition
                )
            }
            .eraseToAnyPublisher()
    }

    static func alwaysOnPositionPublisher(
        apps: AnyPublisher<AppKind?, Never>,
        context: AnyPublisher<(Preferences, Bool, Bool), Never>,
        isAppAllowed: @escaping (AppKind) -> Bool,
        getPosition: @escaping (NSRunningApplication) -> AnyPublisher<AlwaysNearMouse.Placement, Never>
    ) -> AnyPublisher<CGPoint?, Never> {
        // Each app event starts a new watch. Within it, content and layout changes
        // reuse the current geometry unless they change whether tracking is needed.
        apps.flatMapLatest { appKind in
            context
                .receive(on: DispatchQueue.main)
                .map { preferences, isSuspended, isCapsLockOn -> NSRunningApplication? in
                    let shouldShowCapsLock = preferences.isEnhancedModeEnabled
                        && preferences.isShowCapsLockStatus
                        && preferences.isKeepCapsLockIndicatorVisible
                        && isCapsLockOn
                    guard let appKind, !isSuspended,
                          preferences.isAlwaysOnIndicatorEnabled || shouldShowCapsLock,
                          !preferences.isAlwaysDisplayIndicatorNearMouseEnabled,
                          isAppAllowed(appKind)
                    else { return nil }
                    return appKind.getApp()
                }
                .removeDuplicates()
                .flatMapLatest { app -> AnyPublisher<CGPoint?, Never> in
                    guard let app else { return Just(nil).eraseToAnyPublisher() }
                    return getPosition(app)
                        .map { placement -> CGPoint? in
                            if case let .caret(point) = placement { return point }
                            return nil
                        }
                        .prepend(nil)
                        .eraseToAnyPublisher()
                }
        }
        .eraseToAnyPublisher()
    }

    private func caretTrackingEvents(app: NSRunningApplication) -> AnyPublisher<AlwaysNearMouse.Trigger, Never> {
        // Polling may be seconds apart in a slow app, so a focus change right after activation must not be missed.
        CaretLookups.shared.trackingStarted()
        return app.watchAX(
            [.selectedTextChanged] + CaretFocusObserver.focusNotifications,
            [.application, .window] + Role.validInputElms,
            attachImmediately: true
        )
        .map { AlwaysNearMouse.trigger(for: $0.notification, pid: app.processIdentifier, lookups: .shared) }
        .replaceEmpty(with: .refresh)
        .merge(with: applicationVM.terminalPaneFocusChanges(for: app).mapTo(.focus))
        .merge(with: Timer.interval(seconds: 1).mapTo(.poll))
        .merge(with: CaretPalette.shared.changes.mapTo(.helper))
        .handleEvents(receiveOutput: { IndicatorDiagnostics.record("caret.trigger pid=\(app.processIdentifier) reason=\($0)") })
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }
}

// MARK: - Always near mouse

extension IndicatorWindowController {
    enum AlwaysNearMouse {
        enum Placement: Equatable {
            case hidden
            case caret(CGPoint)
            case mouse
        }

        struct MouseFollowSmoother {
            private(set) var current: CGPoint?
            private(set) var target: CGPoint?
            let timeConstant: TimeInterval
            let snapThreshold: CGFloat
            let teleportDistance: CGFloat

            init(
                timeConstant: TimeInterval = 0.032,
                snapThreshold: CGFloat = 0.35,
                teleportDistance: CGFloat = 600
            ) {
                self.timeConstant = timeConstant
                self.snapThreshold = snapThreshold
                self.teleportDistance = teleportDistance
            }

            mutating func updateTarget(
                _ frame: CGRect,
                within visibleFrame: CGRect,
                immediate: Bool,
                contentChanged: Bool = false
            ) -> CGPoint? {
                let point = frame.origin
                target = point
                guard !immediate, !contentChanged, let current,
                      visibleFrame.contains(CGRect(origin: current, size: frame.size)),
                      hypot(point.x - current.x, point.y - current.y) <= teleportDistance
                else {
                    self.current = point
                    return point
                }
                return nil
            }

            mutating func step(dt: TimeInterval) -> (point: CGPoint, finished: Bool)? {
                guard let current, let target else { return nil }

                let clampedDt = min(max(dt, 1.0 / 240.0), 1.0 / 20.0)
                let alpha = CGFloat(1.0 - exp(-clampedDt / timeConstant))
                let next = CGPoint(
                    x: current.x + (target.x - current.x) * alpha,
                    y: current.y + (target.y - current.y) * alpha
                )
                let remaining = hypot(target.x - next.x, target.y - next.y)
                if remaining < snapThreshold {
                    self.current = target
                    return (target, true)
                }

                self.current = next
                return (next, false)
            }

            mutating func reset() {
                current = nil
                target = nil
            }
        }

        /// Caret first: pin to a text caret when one was found, otherwise follow
        /// the mouse. While scrolling the caret moves with the content, so hide
        /// for that moment, as the always-on indicator does.
        static func placement(isScrolling: Bool, position: PreferencesVM.IndicatorPositionInfo?) -> Placement {
            guard let position = position, position.kind.isInputArea else { return .mouse }

            if isScrolling {
                return .hidden
            }

            return .caret(position.point)
        }

        typealias Position = (IndicatorPosition.CaretLayout) -> AnyPublisher<PreferencesVM.IndicatorPositionInfo?, Never>

        // Keep a single observer and query gate alive across layout changes. A
        // badge or a larger label can reuse the same geometry as the dot.
        enum TrackingState {
            typealias LayoutChange = (_ shortcut: Bool) -> Void

            case scrolling
            case waiting(onLayout: LayoutChange)
            case selectionChanged(onLayout: LayoutChange)
            case ready(Position)
            case accessibility(CursorRectInfo?, onLayout: LayoutChange? = nil)

            func prepareForLayoutChange(requestingBadge: Bool) {
                switch self {
                case let .waiting(note), let .selectionChanged(note): note(requestingBadge)
                case let .accessibility(geometry, update):
                    if geometry != nil || requestingBadge { update?(requestingBadge) }
                case .ready, .scrolling: break
                }
            }

            static func resolved(
                _ position: @escaping (IndicatorPosition.CaretLayout) -> PreferencesVM.IndicatorPositionInfo?
            ) -> Self {
                .ready { Just(position($0)).eraseToAnyPublisher() }
            }
        }

        typealias Trigger = CaretQueryGate<TrackingState>.Trigger

        static func trigger(for notification: AXNotification?, pid: pid_t, lookups: CaretLookups) -> Trigger {
            guard let notification else { return .refresh }
            if notification == .selectedTextChanged { return .text }
            lookups.focusChanged(in: pid)
            return .focus
        }

        static func trackingPublisher(
            isScrolling: AnyPublisher<Bool, Never>,
            changes: AnyPublisher<Trigger, Never>,
            tracking: CaretQueryGate<TrackingState>.Tracking? = nil,
            now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
            helper: @escaping () -> TrackingState? = { nil },
            query: @escaping (CaretLookups.Purpose) -> AnyPublisher<TrackingState, Never>
        ) -> AnyPublisher<TrackingState, Never> {
            AnyPublisher.create { subscriber in
                var scrolling = false
                enum LayoutRequest {
                    case pending(since: TimeInterval, shortcut: Bool)
                    case checking
                }
                var layoutRequest: LayoutRequest?
                let rechecks = PassthroughSubject<Trigger, Never>()
                // Only a new shortcut can move the cutoff or grant another immediate lookup.
                let rememberLayout: TrackingState.LayoutChange = { shortcut in
                    if shortcut || layoutRequest == nil {
                        layoutRequest = .pending(since: now(), shortcut: shortcut)
                    }
                    if shortcut { rechecks.send(.shortcut) }
                }
                func replaceStaleCaret(shortcut: Bool) {
                    subscriber.send(.selectionChanged(onLayout: rememberLayout))
                    rememberLayout(shortcut)
                    if !shortcut { rechecks.send(.layout) }
                }
                // Keep the pointer available while a shortcut checks for a
                // newly focused field. The gate shares any read in progress.
                let mouse = TrackingState.accessibility(nil, onLayout: rememberLayout)
                let gate = CaretQueryGate<TrackingState>(
                    now: now,
                    tracking: tracking,
                    delay: { Timer.delay(seconds: $0) },
                    helper: helper,
                    query: {
                        let purpose: CaretLookups.Purpose
                        if case .pending(_, true) = layoutRequest {
                            purpose = .pinnedShortcut
                        } else {
                            purpose = .tracking
                        }
                        if layoutRequest != nil { layoutRequest = .checking }
                        return query(purpose)
                    },
                    stalePollFallback: mouse,
                    send: { state in
                        // A skipped poll can signal waiting while a read is still in
                        // flight. Only a resolved answer consumes the layout request.
                        guard let state else {
                            subscriber.send(scrolling ? .scrolling : .waiting(onLayout: rememberLayout))
                            return
                        }
                        let request = layoutRequest
                        layoutRequest = nil
                        // A skipped poll already supplied the mouse fallback.
                        // Only a raw AX reply can require another read.
                        guard case let .accessibility(geometry, nil) = state, let tracking else {
                            subscriber.send(state)
                            return
                        }
                        // A click during a skipped poll can invalidate the dot too,
                        // even when the indicator did not change size or content.
                        if !tracking.lookups.isDisplayedPositionCurrent(in: tracking.pid) {
                            // Even a missing caret can describe the field before
                            // the click. Allow one read for the new layout.
                            if case let .pending(requestedAt, shortcut) = request,
                               let start = tracking.lookups.lastAttemptStart(in: tracking.pid), start < requestedAt {
                                replaceStaleCaret(shortcut: shortcut)
                            } else {
                                subscriber.send(mouse)
                            }
                            return
                        }
                        guard let geometry else {
                            subscriber.send(mouse)
                            return
                        }
                        subscriber.send(.accessibility(geometry) { shortcut in
                            guard !tracking.lookups.isDisplayedPositionCurrent(in: tracking.pid) else { return }
                            replaceStaleCaret(shortcut: shortcut)
                        })
                    }
                )
                let events = isScrolling
                    .map { $0 ? Trigger.scrolling : .resumed }
                    .merge(with: changes, rechecks)
                    .prepend(.activated)
                    .sink { trigger in
                        if trigger == .scrolling { scrolling = true }
                        if trigger == .resumed, scrolling {
                            scrolling = false
                            subscriber.send(.waiting(onLayout: rememberLayout))
                        }
                        if !scrolling, trigger == .text {
                            subscriber.send(.selectionChanged(onLayout: rememberLayout))
                        }
                        gate.receive(trigger)
                    }

                return AnyCancellable {
                    gate.cancel()
                    events.cancel()
                }
            }
        }
    }

    private static let mouseMoveEvents: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
    ]

    /// While "always display near mouse" is on, this pipeline owns the indicator:
    /// it keeps it visible, pins it to the text caret when the always-on indicator
    /// can find one and otherwise moves it with the pointer, and refreshes its
    /// content itself. The activate-event pipeline is idle in that mode.
    func watchAlwaysNearMouse() {
        Publishers.CombineLatest(
            preferencesVM.$preferences.map(\.isAlwaysDisplayIndicatorNearMouseEnabled).removeDuplicates(),
            indicatorVM.indicatorIsSuspendedPublisher.removeDuplicates()
        )
        .flatMapLatest { [weak self] isEnabled, isSuspended -> AnyPublisher<Void, Never> in
            guard let self = self, isEnabled, !isSuspended else { return Empty().eraseToAnyPublisher() }

            return self.alwaysNearMousePublisher()
        }
        .sink { _ in }
        .store(in: cancelBag)
    }

    func pinnedContentPublisher(
        delay: @escaping (TimeInterval) -> AnyPublisher<Void, Never> = {
            Timer.delay(seconds: $0).mapToVoid().eraseToAnyPublisher()
        }
    ) -> AnyPublisher<Void, Never> {
        let temporaryEvent = indicatorVM.functionKeyModeChangesPublisher()
            .merge(with: indicatorVM.showCurrentInputSourcePublisher())
            .flatMapLatest { [weak self, preferencesVM] event -> AnyPublisher<IndicatorVM.ActivateEvent?, Never> in
                Future<Void, Never> { self?.pendingPinnedPlacement = .init(placed: $0) }
                    .flatMap { _ in delay(preferencesVM.preferences.effectiveIndicatorHideDelay) }
                    .map { _ -> IndicatorVM.ActivateEvent? in nil }
                    .prepend(.some(event))
                    .eraseToAnyPublisher()
            }
            .prepend(nil)
            .handleEvents(receiveCancel: { [weak self] in self?.pendingPinnedPlacement = nil })
            .eraseToAnyPublisher()

        // @Published emits before assignment. Schedule one refresh on the main
        // queue even when an enabled layout change also updates shortcut owners.
        let styleChanged = Publishers.Merge4(
            preferencesVM.enabledInputSourceChanges,
            preferencesVM.$preferences.dropFirst().mapToVoid().eraseToAnyPublisher(),
            preferencesVM.$keyboardConfigs.dropFirst().mapToVoid().eraseToAnyPublisher(),
            indicatorVM.$isCapsLockOn.dropFirst().mapToVoid().eraseToAnyPublisher()
        )
        .throttle(for: .zero, scheduler: DispatchQueue.main, latest: true)
        .prepend(())

        // Take the input source from the emitted state for the same reason:
        // reading indicatorVM.state here would lag one change behind.
        return Publishers.CombineLatest3(indicatorVM.$state.map(\.inputSource), temporaryEvent, styleChanged)
            .tap { [weak self] inputSource, event, _ in
                self?.stopMouseFollowSmoothing(resetPosition: false)
                self?.updateIndicator(event: event ?? .inputSourceChanges(inputSource, .noChanges), inputSource: inputSource)
            }
            .mapToVoid()
            .eraseToAnyPublisher()
    }

    static func pinnedContexts(
        apps: AnyPublisher<AppKind?, Never>, isHidden: @escaping (AppKind) -> Bool
    ) -> AnyPublisher<(kind: AppKind?, hidden: Bool), Never> {
        apps.map { app in (kind: app, hidden: app.map(isHidden) ?? false) }
            .removeDuplicates { earlier, next in
                earlier.hidden == next.hidden &&
                    next.kind?.isSameAppOrWebsite(with: earlier.kind, detectAddressBar: true) == true
            }
            .eraseToAnyPublisher()
    }

    private func alwaysNearMousePublisher() -> AnyPublisher<Void, Never> {
        let caretTrackingPreferred = preferencesVM.$preferences
            .map(\.isAlwaysOnIndicatorEnabled)
            .removeDuplicates()

        // The global monitor never sees events delivered to this app, so also
        // watch locally to keep following over our own windows.
        let mouseMoved = Publishers.Merge(
            NSEvent.watch(matching: Self.mouseMoveEvents),
            NSEvent.watchLocal(matching: Self.mouseMoveEvents)
        )
        .throttle(for: .milliseconds(8), scheduler: DispatchQueue.main, latest: true)
        .mapToVoid()
        .eraseToAnyPublisher()

        // Local event monitors miss AppKit's menu, control and window-dragging
        // loops. Sample directly in that mode; the main dispatch queue can stall.
        let mouseMovedDuringTracking = Foundation.Timer.publish(every: 1.0 / 120, on: .main, in: .eventTracking)
            .autoconnect()
            .map { _ in NSEvent.mouseLocation }
            .removeDuplicates()
            .mapToVoid()
            .eraseToAnyPublisher()

        let spaceChanged = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .tap { [weak self] _ in
                guard let self = self, self.isActive else { return }

                self.active()
            }
            .mapToVoid()
            .eraseToAnyPublisher()

        let contexts = Self.pinnedContexts(apps: applicationVM.$appKind.eraseToAnyPublisher()) { [weak self] app in
            self?.preferencesVM.isHideIndicator(app) == true
        }
        return Publishers.CombineLatest(contexts, caretTrackingPreferred)
            .receive(on: DispatchQueue.main)
            .flatMapLatest { [weak self] context, caretTrackingPreferred -> AnyPublisher<Void, Never> in
                guard let self = self else { return Empty().eraseToAnyPublisher() }
                let appKind = context.kind
                if context.hidden {
                    self.isActive = false
                    return Empty().eraseToAnyPublisher()
                }

                let refresh = Publishers.Merge(self.pinnedContentPublisher(), spaceChanged)
                    .eraseToAnyPublisher()

                let placement: AnyPublisher<AlwaysNearMouse.Placement, Never>
                if caretTrackingPreferred,
                   let app = appKind?.getApp(),
                   self.preferencesVM.isAbleToQueryLocation(app)
                {
                    placement = self.pinnedCaretPlacementPublisher(
                        refresh: refresh, states: self.caretTrackingPublisher(app: app)
                    )
                } else {
                    placement = refresh.map { .mouse }.eraseToAnyPublisher()
                }

                let sharedPlacement = placement.share(replay: 1)
                let applied = sharedPlacement
                    .tap { [weak self] in self?.apply(placement: $0) }
                    .mapToVoid()
                    .eraseToAnyPublisher()

                // Pointer moves only matter while following the mouse.
                let followed = Publishers.Merge(mouseMoved, mouseMovedDuringTracking)
                    .withLatestFrom(sharedPlacement)
                    .filter { $0 == .mouse }
                    .tap { [weak self] _ in self?.moveNearMouse() }
                    .mapToVoid()
                    .eraseToAnyPublisher()

                return Publishers.Merge(applied, followed).eraseToAnyPublisher()
            }
            .handleEvents(receiveCancel: { [weak self] in
                self?.stopMouseFollowSmoothing(resetPosition: true)
                self?.isActive = false
            })
            .eraseToAnyPublisher()
    }

    private func caretTrackingPublisher(
        app: NSRunningApplication
    ) -> AnyPublisher<AlwaysNearMouse.TrackingState, Never> {
        let isScrolling = NSEvent.watch(matching: [.scrollWheel])
            .flatMapLatest { _ in
                Timer.delay(seconds: 0.3).mapTo(false).prepend(true)
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()

        let helper = { () -> AlwaysNearMouse.TrackingState? in
            guard !NSApplication.isSpotlightLikeApp(app.bundleIdentifier) else { return nil }
            if CaretPalette.shared.isEnabled, CaretPalette.shared.point(for: app) != nil {
                return .resolved { layout in
                    CaretPalette.shared.point(for: app, layout: layout).map { (.inputCursor, $0) }
                }
            }
            return CaretPalette.shared.suppressesAccessibilityFallback(for: app) ? .resolved { _ in nil } : nil
        }
        return AlwaysNearMouse.trackingPublisher(
            isScrolling: isScrolling, changes: caretTrackingEvents(app: app),
            tracking: (.shared, app.processIdentifier), helper: helper
        ) { [preferencesVM] purpose in
            preferencesVM.getAlwaysOnCaretPublisher(app: app, purpose: purpose)
                .map { geometry -> AlwaysNearMouse.TrackingState in
                    // The helper can connect while Accessibility is answering.
                    return helper() ?? .accessibility(geometry)
                }
                .eraseToAnyPublisher()
        }
    }

    func pinnedCaretPlacementPublisher(
        refresh: AnyPublisher<Void, Never>,
        states: AnyPublisher<AlwaysNearMouse.TrackingState, Never>
    ) -> AnyPublisher<AlwaysNearMouse.Placement, Never> {
        let layouts = refresh
            .compactMap { [weak self] in self?.pinnedCaretHeight }
            .map { [preferencesVM] in preferencesVM.caretLayout(indicatorHeight: $0) }
            .eraseToAnyPublisher()
        return Self.caretPlacementPublisher(
            states: states, layouts: layouts,
            badgeRequested: { [weak self] in self?.pendingPinnedPlacement?.takeLookup() == true },
            badgeVisible: { [weak self] in
                self?.indicatorVC.config?.badge != nil || self?.pinnedCaretDisplayMode == .normal
            }
        )
        .prepend(.hidden)
        .eraseToAnyPublisher()
    }

    static func caretPlacementPublisher(
        states: AnyPublisher<AlwaysNearMouse.TrackingState, Never>,
        layouts: AnyPublisher<IndicatorPosition.CaretLayout, Never>,
        badgeRequested: @escaping () -> Bool = { false },
        badgeVisible: @escaping () -> Bool = { false }
    ) -> AnyPublisher<AlwaysNearMouse.Placement, Never> {
        Deferred {
            var lastPlacement = AlwaysNearMouse.Placement.mouse
            var renderedLayout: IndicatorPosition.CaretLayout?
            var latestState: AlwaysNearMouse.TrackingState?
            var latestRefresh: (index: Int, element: IndicatorPosition.CaretLayout)?
            let tracking = states.handleEvents(receiveOutput: { latestState = $0 })
            let refresh = layouts.enumerated()
                .handleEvents(receiveOutput: { current in
                    // Validate before projecting the new content. The gate may
                    // synchronously replace an old AX point with a waiting state.
                    let previous = latestRefresh?.element
                    latestRefresh = current
                    let visible = badgeVisible()
                    if visible || (previous != nil && previous != current.element) {
                        latestState?.prepareForLayoutChange(requestingBadge: visible && badgeRequested())
                    }
                })
                .share(replay: 1)
            let layoutChanges = refresh.map(\.element).removeDuplicates()

            return Publishers.CombineLatest(tracking, layoutChanges)
                .flatMapLatest { state, layout in
                    let placement: AnyPublisher<AlwaysNearMouse.Placement, Never>
                    switch state {
                    case .selectionChanged:
                        // A pinned label can wait to render. The standalone marker
                        // has already resized and could cover text at its old origin.
                        if case .caret = lastPlacement, layout != renderedLayout, !badgeVisible() {
                            placement = Just(.hidden).eraseToAnyPublisher()
                        } else {
                            placement = Empty().eraseToAnyPublisher()
                        }
                    case .scrolling, .waiting:
                        // Hide stale carets immediately. Pointer tracking can continue.
                        placement = Just(lastPlacement == .mouse ? .mouse : .hidden).eraseToAnyPublisher()
                    case let .ready(getPosition):
                        placement = getPosition(layout)
                            .map { AlwaysNearMouse.placement(isScrolling: false, position: $0) }
                            .eraseToAnyPublisher()
                    case let .accessibility(geometry, _):
                        let point = geometry?.position(for: layout)?.point
                        placement = Just(point.map(AlwaysNearMouse.Placement.caret) ?? .mouse).eraseToAnyPublisher()
                    }
                    return placement.combineLatest(refresh)
                        .filter { _, current in current.element == layout && current.index == latestRefresh?.index }
                        .map { placement, current -> (AlwaysNearMouse.Placement, Int) in
                            switch state {
                            case .ready, .accessibility:
                                lastPlacement = placement
                                renderedLayout = layout
                            case .waiting where placement == .hidden && badgeVisible():
                                // Keep feedback readable during an AX pause, except while scrolling.
                                return (.mouse, current.index)
                            default: break
                            }
                            return (placement, current.index)
                        }
                }
                .removeDuplicates(by: ==)
                .map(\.0)
        }
        .eraseToAnyPublisher()
    }

    private var pinnedCaretDisplayMode: IndicatorViewController.DisplayMode {
        if case .showCurrentInputSource = displayEvent { return .normal }
        return .alwaysOn
    }

    var pinnedCaretHeight: CGFloat? {
        pinnedCaretDisplayMode == .normal ? indicatorVC.fittingSize?.height : indicatorVC.alwaysOnIndicatorHeight
    }

    func apply(placement: AlwaysNearMouse.Placement) {
        IndicatorDiagnostics.record("nearMouse.placement value=\(placement)")
        switch placement {
        case .hidden:
            stopMouseFollowSmoothing(resetPosition: true)
            isActive = false
        case let .caret(point):
            stopMouseFollowSmoothing(resetPosition: true)
            guard getAppSize() != nil else { return }

            moveIndicator(position: (.inputCursor, point), displayMode: pinnedCaretDisplayMode)

            if !isActive {
                isActive = true
            }
            didPlacePinnedIndicator()
        case .mouse:
            moveNearMouse()
        }
    }

    private func didPlacePinnedIndicator() {
        guard isActive, let placed = pendingPinnedPlacement?.placed else { return }
        pendingPinnedPlacement = nil
        placed(.success(()))
    }

    func stopMouseFollowSmoothing(resetPosition: Bool) {
        mouseFollowTimer?.invalidate()
        mouseFollowTimer = nil
        if resetPosition {
            mouseSmoother.reset()
        }
    }

    private func moveNearMouse() {
        guard let size = getAppSize(),
              let screen = NSScreen.getScreenWithMouse()
        else { return }

        let visibleFrame = screen.visibleFrame
        let point = IndicatorPosition.pointNearMouse(
            mouseLocation: NSEvent.mouseLocation,
            size: size,
            visibleFrame: visibleFrame
        )

        if let snappedPoint = mouseSmoother.updateTarget(
            CGRect(origin: point, size: size), within: visibleFrame,
            immediate: !isActive || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            contentChanged: indicatorVC.nextNormalView != nil || indicatorVC.nextAlwaysOnView != nil
        ) {
            stopMouseFollowSmoothing(resetPosition: false)
            moveIndicator(position: (.nearMouse, snappedPoint))
        } else {
            ensureMouseFollowTimerRunning()
        }

        if !isActive {
            isActive = true
        } else if window?.isVisible != true || window?.isOnActiveSpace != true {
            active()
        }
        didPlacePinnedIndicator()
    }

    private func ensureMouseFollowTimerRunning() {
        guard mouseFollowTimer == nil else { return }

        lastMouseSmoothTimestamp = CACurrentMediaTime()
        let timer = Foundation.Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else {
                    self?.stopMouseFollowSmoothing(resetPosition: true)
                    return
                }

                let now = CACurrentMediaTime()
                let dt = max(now - self.lastMouseSmoothTimestamp, 1.0 / 240.0)
                self.lastMouseSmoothTimestamp = now

                guard let step = self.mouseSmoother.step(dt: dt) else {
                    self.stopMouseFollowSmoothing(resetPosition: false)
                    return
                }

                self.indicatorVC.moveOrigin(to: step.point)
                if step.finished {
                    self.stopMouseFollowSmoothing(resetPosition: false)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        mouseFollowTimer = timer
    }
}
