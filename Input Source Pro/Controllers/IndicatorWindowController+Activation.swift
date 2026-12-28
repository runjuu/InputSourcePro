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
                        alwaysOnHeight: { self.standaloneCaretHeight }, traceID: traceID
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
    func autoShowPublisher(
        event: IndicatorVM.ActivateEvent,
        inputSource: InputSource,
        appKind: AppKind
    ) -> AnyPublisher<Void, Never> {
        let app = appKind.getApp()
        let application = app.getApplication(preferencesVM: preferencesVM)

        let needActivateAtFirstTime = event.shouldActivateInitially(
            onAppSwitch: preferencesVM.preferences.isActiveWhenSwitchApp,
            onInputFocus: preferencesVM.preferences.isActiveWhenFocusedElementChangesEnabled,
            // A terminal with Terminal Rules on is always typing into its focused pane.
            isInputFocused: Terminal(app).map(preferencesVM.isTerminalEnabled) == true
                || UIElement.isInputContainer(app.focuedUIElement(application: application))
        )

        IndicatorDiagnostics.record("focus.watch pid=\(app.processIdentifier) activateInitially=\(needActivateAtFirstTime)")
        if !needActivateAtFirstTime, isActive {
            isActive = false
        }

        let focusedInputs = app
            .watchAX([.focusedUIElementChanged], [.application, .window])
            .compactMap { _ in app.focuedUIElement(application: application) }
            .removeDuplicates()
            .filter { UIElement.isInputContainer($0) }
            .handleEvents(receiveOutput: { _ in IndicatorDiagnostics.record("focus.inputChanged pid=\(app.processIdentifier)") })
            .mapToVoid()
            // Another terminal pane taking focus counts as another field.
            .merge(with: applicationVM.terminalPaneFocusChanges.filter { $0 == Terminal(app) }.mapToVoid())
            .eraseToAnyPublisher()

        return Self.focusTriggeredIndicatorPublisher(
            initialEvent: needActivateAtFirstTime ? event : nil,
            inputSource: inputSource,
            focusedInputs: focusedInputs
        ) { [weak self] event in
            self?.autoHidePublisher(event: event, inputSource: inputSource, appKind: appKind)
                ?? Empty().eraseToAnyPublisher()
        }
    }

    static func focusTriggeredIndicatorPublisher(
        initialEvent: IndicatorVM.ActivateEvent?,
        inputSource: InputSource,
        focusedInputs: AnyPublisher<Void, Never>,
        show: @escaping (IndicatorVM.ActivateEvent) -> AnyPublisher<Void, Never>
    ) -> AnyPublisher<Void, Never> {
        focusedInputs
            // Focus changes show the input source, never replay a previous status badge.
            .map { _ -> IndicatorVM.ActivateEvent? in .inputSourceChanges(inputSource, .noChanges) }
            .prepend(initialEvent)
            .compactMap { $0 }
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
            context: Publishers.CombineLatest4(
                applicationVM.$appKind,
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
                return Self.caretPlacementPublisher(
                    isScrolling: Self.caretTrackingEvents(app: app),
                    layouts: layouts
                ) { preferences.getAlwaysOnIndicatorPositionPublisher(app: app, layout: $0) }
                .removeDuplicates()
                .eraseToAnyPublisher()
            }
        )

        let coordinatedPositions = positions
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
        let expandedContext = context
            .map { appKind, preferences, isSuspended in
                (appKind, preferences, isSuspended, false)
            }
            .eraseToAnyPublisher()
        return alwaysOnPositionPublisher(
            context: expandedContext,
            isAppAllowed: isAppAllowed,
            getPosition: getPosition
        )
    }

    static func alwaysOnPositionPublisher(
        context: AnyPublisher<(AppKind?, Preferences, Bool, Bool), Never>,
        isAppAllowed: @escaping (AppKind) -> Bool,
        getPosition: @escaping (NSRunningApplication) -> AnyPublisher<AlwaysNearMouse.Placement, Never>
    ) -> AnyPublisher<CGPoint?, Never> {
        context
            .receive(on: DispatchQueue.main)
            .flatMapLatest { appKind, preferences, isSuspended, isCapsLockOn -> AnyPublisher<CGPoint?, Never> in
                let shouldShowCapsLock = preferences.isEnhancedModeEnabled
                    && preferences.isShowCapsLockStatus
                    && preferences.isKeepCapsLockIndicatorVisible
                    && isCapsLockOn
                guard let appKind = appKind,
                      !isSuspended,
                      preferences.isAlwaysOnIndicatorEnabled || shouldShowCapsLock,
                      !preferences.isAlwaysDisplayIndicatorNearMouseEnabled,
                      isAppAllowed(appKind)
                else { return Just(nil).eraseToAnyPublisher() }

                return getPosition(appKind.getApp())
                    .map { placement -> CGPoint? in
                        if case let .caret(point) = placement { return point }
                        return nil
                    }
                    .prepend(nil)
                    .eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    private static func caretTrackingEvents(app: NSRunningApplication) -> AnyPublisher<Bool, Never> {
        let cursorMoved = app.watchAX(
            [.selectedTextChanged, .focusedUIElementChanged],
            [.application, .window] + Role.validInputElms
        )
        .handleEvents(receiveOutput: {
            IndicatorDiagnostics.record("caret.trigger pid=\(app.processIdentifier) reason=AX")
            if $0.notification == .focusedUIElementChanged { caretLookups.noteFocusChange(in: app.processIdentifier) }
        })
        .mapToVoid()
        .merge(with: Timer.interval(seconds: 1)
            .handleEvents(receiveOutput: { _ in IndicatorDiagnostics.record("caret.trigger pid=\(app.processIdentifier) reason=poll") }).mapToVoid())
        .merge(with: CaretPalette.shared.changes
            .handleEvents(receiveOutput: { IndicatorDiagnostics.record("caret.trigger pid=\(app.processIdentifier) reason=helper-or-expiry") }))

        let isScrolling = NSEvent.watch(matching: [.scrollWheel])
            .flatMapLatest { _ in
                Timer.delay(seconds: 0.3).mapTo(false).prepend(true)
            }
            .prepend(false)
            .removeDuplicates()

        return Publishers.CombineLatest(cursorMoved.prepend(()), isScrolling)
            .map { _, isScrolling in isScrolling }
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
                Future<Void, Never> {
                    self?.pendingPinnedPlacement = $0
                    self?.hasUnusedPinnedLookup = true
                }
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

        return Publishers.CombineLatest(applicationVM.$appKind, caretTrackingPreferred)
            .receive(on: DispatchQueue.main)
            .flatMapLatest { [weak self] appKind, caretTrackingPreferred -> AnyPublisher<Void, Never> in
                guard let self = self else { return Empty().eraseToAnyPublisher() }

                if let appKind = appKind, self.preferencesVM.isHideIndicator(appKind) {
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
                        refresh: refresh, isScrolling: Self.caretTrackingEvents(app: app)
                    ) { [weak self, preferencesVM = self.preferencesVM] in
                        // Only once: the updates that arrive before it is placed must not keep asking a slow app.
                        let isFirst = self?.pendingPinnedPlacement != nil && self?.hasUnusedPinnedLookup == true
                        self?.hasUnusedPinnedLookup = false
                        return preferencesVM.getAlwaysOnIndicatorPositionPublisher(app: app, layout: $0, isRepeated: !isFirst)
                    }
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

    func pinnedCaretPlacementPublisher(
        refresh: AnyPublisher<Void, Never>,
        isScrolling: AnyPublisher<Bool, Never>,
        getPosition: @escaping (IndicatorPosition.CaretLayout) -> AnyPublisher<PreferencesVM.IndicatorPositionInfo?, Never>
    ) -> AnyPublisher<AlwaysNearMouse.Placement, Never> {
        let layouts = refresh
            .compactMap { [weak self] in self?.pinnedCaretHeight }
            .map { [preferencesVM] in preferencesVM.caretLayout(indicatorHeight: $0) }
            .eraseToAnyPublisher()
        return Self.caretPlacementPublisher(isScrolling: isScrolling, layouts: layouts, getPosition: getPosition)
            .prepend(.hidden)
            .eraseToAnyPublisher()
    }

    static func caretPlacementPublisher(
        isScrolling: AnyPublisher<Bool, Never>,
        layouts: AnyPublisher<IndicatorPosition.CaretLayout, Never>,
        getPosition: @escaping (IndicatorPosition.CaretLayout) -> AnyPublisher<PreferencesVM.IndicatorPositionInfo?, Never>
    ) -> AnyPublisher<AlwaysNearMouse.Placement, Never> {
        Deferred {
            var lastPosition: PreferencesVM.IndicatorPositionInfo?
            let refresh = layouts.enumerated().share(replay: 1)
            let layoutChanges = refresh.map(\.element).removeDuplicates()

            return Publishers.CombineLatest(isScrolling, layoutChanges)
                .flatMapLatest { scrolling, layout in
                    let placement: AnyPublisher<AlwaysNearMouse.Placement, Never>
                    if scrolling {
                        placement = Just(AlwaysNearMouse.placement(isScrolling: true, position: lastPosition))
                            .eraseToAnyPublisher()
                    } else {
                        placement = getPosition(layout)
                            .map { position in
                                lastPosition = position
                                return AlwaysNearMouse.placement(isScrolling: false, position: position)
                            }
                            .eraseToAnyPublisher()
                    }
                    return placement.combineLatest(refresh)
                        .filter { _, current in current.element == layout }
                        .map { placement, current in (placement, current.index) }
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
        guard isActive, let placed = pendingPinnedPlacement else { return }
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
