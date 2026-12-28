import AppKit
import AXSwift
import Combine
import CombineExt

extension IndicatorPosition {
    struct CaretLayout: Equatable {
        let position: CaretPosition
        let height: CGFloat
    }
}

/// Accessibility caret lookups: one at a time per app, and repeated ones less often in an app that answers slowly.
/// Main queue only. Every request gets a result.
final class CaretLookups {
    /// Not the indicator's point: that depends on the indicator asking, and lookups are shared.
    typealias Position = CursorRectInfo
    typealias Completion = (_ position: Position?, _ startedAt: TimeInterval, _ endedAt: TimeInterval) -> Void

    static let typingPause: TimeInterval = 0.3
    /// How much longer than the pause the indicator may lag behind the caret while typing never pauses.
    static let longestLag: TimeInterval = 3

    private let now: () -> TimeInterval
    private let secondsSinceInput: () -> TimeInterval
    private let frontmostPID: () -> pid_t?
    private let delay: (TimeInterval) -> AnyPublisher<Void, Never>
    private let run: (@escaping () -> Position?, @escaping Completion) -> Void
    private var backoff = CaretQueryBackoff()
    private var running: [pid_t: Future<Position?, Never>] = [:]
    private var last: [pid_t: (startedAt: TimeInterval, position: Position?)] = [:]
    private var focusChanges: [pid_t: TimeInterval] = [:]

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        secondsSinceInput: @escaping () -> TimeInterval = CaretLookups.secondsSinceInput,
        frontmostPID: @escaping () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier },
        delay: @escaping (TimeInterval) -> AnyPublisher<Void, Never> = { Timer.delay(seconds: $0).mapToVoid().eraseToAnyPublisher() },
        run: @escaping (@escaping () -> Position?, @escaping Completion) -> Void = CaretLookups.runInBackground
    ) {
        self.now = now
        self.secondsSinceInput = secondsSinceInput
        self.frontmostPID = frontmostPID
        self.delay = delay
        self.run = run
    }

    func position(in pid: pid_t, repeated: Bool, lookup: @escaping () -> Position?) -> AnyPublisher<Position?, Never> {
        Deferred { [self] () -> AnyPublisher<Position?, Never> in
            if let running = running[pid] {
                // Another lookup would only queue up in the app. The caret may move meanwhile, so decide again afterwards.
                return running
                    .flatMap { _ in self.position(in: pid, repeated: repeated, lookup: lookup) }
                    .eraseToAnyPublisher()
            }
            if repeated, let postponed = postponed(in: pid, lookup: lookup) { return postponed }

            let front = frontmostPID()
            let result = Future<Position?, Never> { promise in
                self.run(lookup) { position, startedAt, endedAt in
                    guard self.frontmostPID() == front else {
                        // The lookup follows the focus, so another app may have answered. Not this one's time or caret.
                        self.running[pid] = nil
                        return promise(.success(nil))
                    }
                    self.backoff.noteAnswer(from: pid, startedAt: startedAt, endedAt: endedAt)
                    self.last[pid] = (startedAt, position)
                    self.running[pid] = nil
                    promise(.success(position))
                }
            }
            running[pid] = result
            return result.eraseToAnyPublisher()
        }
        .eraseToAnyPublisher()
    }

    /// The last position belongs to another field from now on. The pause goes on: it protects the app, not the field.
    func noteFocusChange(in pid: pid_t) {
        focusChanges[pid] = now()
    }

    private func postponed(in pid: pid_t, lookup: @escaping () -> Position?) -> AnyPublisher<Position?, Never>? {
        guard let pauseEnd = backoff.pauseEnd(for: pid) else { return nil }
        let time = now()
        let lastInputAt = time - secondsSinceInput()
        // A lookup between two key presses delays the second one. If typing never pauses, ask now and then anyway.
        let wait = max(pauseEnd, min(lastInputAt + Self.typingPause, pauseEnd + Self.longestLag)) - time
        guard wait > 0 else { return nil }

        IndicatorDiagnostics.record("AX.postponed pid=\(pid) wait=\(wait)")
        // Without input or another field since the last lookup, the caret is taken to be where it was.
        if let last = last[pid], last.startedAt >= max(lastInputAt, focusChanges[pid] ?? 0) { return Just(last.position).eraseToAnyPublisher() }
        guard wait <= Self.longestLag else { return Just(nil).eraseToAnyPublisher() }
        // No result yet: the indicator stays where it is until then.
        return delay(wait)
            .flatMap { self.position(in: pid, repeated: true, lookup: lookup) }
            .eraseToAnyPublisher()
    }

    /// Input that can move the caret.
    private static func secondsSinceInput() -> TimeInterval {
        let types: [CGEventType] = [
            .keyDown, .scrollWheel,
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp,
        ]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    private static func runInBackground(_ lookup: @escaping () -> Position?, completion: @escaping Completion) {
        DispatchQueue.global().async {
            let startedAt = ProcessInfo.processInfo.systemUptime
            let position = lookup()
            let endedAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { completion(position, startedAt, endedAt) }
        }
    }
}

let caretLookups = CaretLookups()

extension PreferencesVM {
    func caretLayout(indicatorHeight: CGFloat) -> IndicatorPosition.CaretLayout {
        .init(position: preferences.indicatorCaretPosition ?? .above, height: indicatorHeight)
    }

    func calcSpacing(minLength: CGFloat) -> CGFloat {
        minLength * preferences.effectiveIndicatorSpacingRatio
    }

    typealias IndicatorPositionInfo = (kind: IndicatorActuallyPositionKind, point: CGPoint)
    typealias CursorPosition = (point: CGPoint, isContainer: Bool)

    static func preferredCaretPositionPublisher(
        palette: @escaping () -> CGPoint?,
        accessibility: @escaping () -> AnyPublisher<CursorPosition?, Never>,
        awaitingConfirmation: @escaping () -> Bool = { false },
        traceID: String = UUID().uuidString
    ) -> AnyPublisher<CursorPosition?, Never> {
        Deferred {
            if let point = palette() {
                IndicatorDiagnostics.record("caret.chosen id=\(traceID) provider=helper point=\(point)")
                return Just<CursorPosition?>((point, false)).eraseToAnyPublisher()
            }
            if awaitingConfirmation() {
                IndicatorDiagnostics.record("caret.chosen id=\(traceID) provider=none reason=helper-suppresses-AX")
                return Just<CursorPosition?>(nil).eraseToAnyPublisher()
            }
            IndicatorDiagnostics.record("caret.query id=\(traceID) provider=AX")
            return accessibility()
                .map { position in
                    // The helper may have connected while the Accessibility query was running.
                    if let point = palette() {
                        IndicatorDiagnostics.record("caret.chosen id=\(traceID) provider=helper-after-AX point=\(point)")
                        return (point: point, isContainer: false)
                    }
                    let suppressed = awaitingConfirmation()
                    IndicatorDiagnostics.record("caret.chosen id=\(traceID) provider=AX suppressed=\(suppressed) result=\(String(describing: position))")
                    return suppressed ? nil : position
                }
                .eraseToAnyPublisher()
        }
        .eraseToAnyPublisher()
    }


    static func caretPositionWhenReadyPublisher(
        query: @escaping () -> AnyPublisher<CursorPosition?, Never>,
        changes: AnyPublisher<Void, Never>,
        awaitingConfirmation: @escaping () -> Bool,
        deadline: @escaping () -> AnyPublisher<Void, Never> = {
            Timer.delay(seconds: 0.75).mapToVoid().eraseToAnyPublisher()
        }
    ) -> AnyPublisher<CursorPosition?, Never> {
        Deferred {
            query().flatMapLatest { position -> AnyPublisher<CursorPosition?, Never> in
                guard position == nil, awaitingConfirmation() else {
                    return Just(position).eraseToAnyPublisher()
                }

                // A pending helper sample is not a missing caret. Keep the default
                // indicator unplaced until confirmation resolves, without delaying
                // apps that already have a position or are not in an input field.
                let confirmed = changes
                    .prepend(())
                    .flatMapLatest { query() }
                    .filter { $0 != nil || !awaitingConfirmation() }
                    .eraseToAnyPublisher()

                return Publishers.Merge(
                    confirmed,
                    deadline().map { _ -> CursorPosition? in nil }
                )
                .first()
                .eraseToAnyPublisher()
            }
            .first()
        }
        .eraseToAnyPublisher()
    }

    /// Whether the default indicator for `app` goes at the text caret when one is found.
    func positionsNearCaret(app: NSRunningApplication) -> Bool {
        preferences.isEnhancedModeEnabled && preferences.tryToDisplayIndicatorNearCursor && isAbleToQueryLocation(app)
    }

    func prefersStandaloneDot(for event: IndicatorVM.ActivateEvent) -> Bool {
        if case .showCurrentInputSource = event { return false }
        return preferences.isAlwaysOnIndicatorEnabled && !preferences.isAlwaysDisplayIndicatorNearMouseEnabled
    }

    func getIndicatorPositionPublisher(
        appSize: CGSize,
        app: NSRunningApplication,
        event: IndicatorVM.ActivateEvent,
        alwaysOnHeight: @escaping () -> CGFloat? = { nil },
        traceID: String = UUID().uuidString,
        query: ((IndicatorPosition.CaretLayout) -> AnyPublisher<CursorPosition?, Never>)? = nil
    ) -> AnyPublisher<IndicatorPositionInfo?, Never> {
        let fallback = {
            self.getDefaultIndicatorPositionPublisher(appSize: appSize, app: app, traceID: traceID)
        }
        if case .showCurrentInputSource = event {
            return fallback()
                .map { $0 ?? self.screenCornerPosition(size: appSize) }
                .eraseToAnyPublisher()
        }
        guard prefersStandaloneDot(for: event),
              !preferences.tryToDisplayIndicatorNearCursor,
              isAbleToQueryLocation(app),
              !NSApplication.isSpotlightLikeApp(app.bundleIdentifier)
        else { return fallback() }

        IndicatorDiagnostics.record("position.waitForAlwaysOn id=\(traceID) pid=\(app.processIdentifier)")
        let query = query ?? { self.getPositionAroundInputCursor(app: app, traceID: traceID, layout: $0) }
        return Self.positionUnlessCaretAvailablePublisher(
            caret: Self.caretPositionWhenReadyPublisher(
                query: {
                    guard let height = alwaysOnHeight() else { return Just(nil).eraseToAnyPublisher() }
                    return query(self.caretLayout(indicatorHeight: height))
                },
                changes: CaretPalette.shared.changes,
                awaitingConfirmation: { CaretPalette.shared.isAwaitingConfirmation(for: app) }
            ),
            fallback: fallback
        )
    }

    static func positionUnlessCaretAvailablePublisher(
        caret: AnyPublisher<CursorPosition?, Never>,
        fallback: @escaping () -> AnyPublisher<IndicatorPositionInfo?, Never>
    ) -> AnyPublisher<IndicatorPositionInfo?, Never> {
        caret.first()
            .flatMapLatest { position -> AnyPublisher<IndicatorPositionInfo?, Never> in
                guard position == nil else {
                    IndicatorDiagnostics.record("position.suppressed reason=always-on-caret-available")
                    return Just(nil).eraseToAnyPublisher()
                }
                return fallback()
            }
            .eraseToAnyPublisher()
    }

    private func getDefaultIndicatorPositionPublisher(
        appSize: CGSize,
        app: NSRunningApplication,
        traceID: String
    ) -> AnyPublisher<IndicatorPositionInfo?, Never> {
        IndicatorDiagnostics.record("position.begin id=\(traceID) pid=\(app.processIdentifier) size=\(appSize) base=\(String(describing: preferences.indicatorPosition)) enhanced=\(preferences.isEnhancedModeEnabled) nearCursor=\(String(describing: preferences.tryToDisplayIndicatorNearCursor)) alwaysOn=\(preferences.isAlwaysOnIndicatorEnabled) alwaysNearMouse=\(preferences.isAlwaysDisplayIndicatorNearMouseEnabled)")
        return Just(preferences.indicatorPosition)
            .compactMap { $0 }
            .flatMapLatest { [weak self] position -> AnyPublisher<IndicatorPositionInfo?, Never> in
                let DEFAULT = self?.getIndicatorBasePosition(
                    appSize: appSize,
                    app: app,
                    position: position
                ).handleEvents(receiveOutput: {
                    IndicatorDiagnostics.record("position.fallback id=\(traceID) result=\(String(describing: $0))")
                }).eraseToAnyPublisher() ?? Empty(completeImmediately: true).eraseToAnyPublisher()

                guard let self = self
                else { return DEFAULT }

                if SpotlightIndicatorPosition.usesSearchFieldBounds(bundleIdentifier: app.bundleIdentifier) {
                    return self.getPositionAroundSpotlightSearchField(app, size: appSize)
                        .flatMapLatest { point -> AnyPublisher<IndicatorPositionInfo?, Never> in
                            if let point = point {
                                return Just((.floatingApp, point)).eraseToAnyPublisher()
                            }

                            // Never fall back to the screen-sized Siri host window.
                            return self.getPositionNearMouse(size: appSize)
                                .map { $0.map { (.nearMouse, $0) } }
                                .eraseToAnyPublisher()
                        }
                        .eraseToAnyPublisher()
                }

                return self.getPositionAroundFloatingWindow(app, size: appSize)
                    .flatMapLatest { positionForFloatingWindow -> AnyPublisher<IndicatorPositionInfo?, Never> in
                        if let positionForFloatingWindow = positionForFloatingWindow {
                            return Just((.floatingApp, positionForFloatingWindow)).eraseToAnyPublisher()
                        }

                        if self.positionsNearCaret(app: app) {
                            return Self.caretPositionWhenReadyPublisher(
                                query: {
                                    self.getPositionAroundInputCursor(
                                        app: app,
                                        traceID: traceID,
                                        layout: self.caretLayout(indicatorHeight: appSize.height)
                                    )
                                },
                                changes: CaretPalette.shared.changes,
                                awaitingConfirmation: { CaretPalette.shared.isAwaitingConfirmation(for: app) }
                            )
                                .map { cursorPosition -> AnyPublisher<IndicatorPositionInfo?, Never> in
                                    guard let cursorPosition = cursorPosition else { return DEFAULT }

                                    return Just((cursorPosition.isContainer ? .inputRect : .inputCursor, cursorPosition.point))
                                        .eraseToAnyPublisher()
                                }
                                .switchToLatest()
                                .eraseToAnyPublisher()
                        }

                        return DEFAULT
                    }
                    .eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    func getAlwaysOnIndicatorPositionPublisher(
        app: NSRunningApplication,
        layout: IndicatorPosition.CaretLayout,
        isRepeated: Bool = true
    ) -> AnyPublisher<IndicatorPositionInfo?, Never> {
        guard preferences.isEnhancedModeEnabled,
              isAbleToQueryLocation(app),
              !NSApplication.isSpotlightLikeApp(app.bundleIdentifier)
        else { return Just(nil).eraseToAnyPublisher() }

        let traceID = UUID().uuidString
        IndicatorDiagnostics.record("position.alwaysOn id=\(traceID) pid=\(app.processIdentifier)")
        return getPositionAroundInputCursor(app: app, traceID: traceID, layout: layout, isRepeated: isRepeated)
            .map { position in
                position.map { ($0.isContainer ? .inputRect : .inputCursor, $0.point) }
            }
            .eraseToAnyPublisher()
    }

    func windowCornerPosition(size: CGSize, windowBounds: CGRect) -> IndicatorPositionInfo? {
        guard let windowScreen = NSScreen.getScreenInclude(rect: windowBounds) else { return nil }
        let point = getPositionWithin(
            rect: windowBounds, size: size,
            alignment: preferences.indicatorPositionAlignment ?? .bottomRight
        )
        let label = CGRect(origin: point, size: size)
        let screen = NSScreen.getScreenInclude(rect: label) ?? windowScreen
        if screen.frame.contains(label) { return (.windowCorner, point) }

        let frame = screen.visibleFrame
        return (.windowCorner, CGPoint(
            x: max(frame.minX, min(point.x, frame.maxX - size.width)),
            y: max(frame.minY, min(point.y, frame.maxY - size.height))
        ))
    }

    func getIndicatorBasePosition(
        appSize: CGSize,
        app: NSRunningApplication,
        position: IndicatorPosition
    ) -> AnyPublisher<IndicatorPositionInfo?, Never> {
        Just(position)
            .flatMapLatest { [weak self] _ -> AnyPublisher<IndicatorPositionInfo?, Never> in
                guard let self = self else { return Just(nil).eraseToAnyPublisher() }

                switch position {
                case .nearMouse:
                    return self.getPositionNearMouse(size: appSize)
                        .map {
                            guard let position = $0 else { return nil }
                            return (.nearMouse, position)
                        }
                        .eraseToAnyPublisher()
                case .windowCorner:
                    return app.getWindowInfoPublisher()
                        .map { [weak self] window in
                            guard let window else { return nil }
                            return self?.windowCornerPosition(size: appSize, windowBounds: window.bounds)
                        }
                        .eraseToAnyPublisher()
                case .screenCorner:
                    return app.getWindowInfoPublisher()
                        .map { [weak self] window in
                            guard let window else { return nil }
                            return self?.screenCornerPosition(size: appSize, windowBounds: window.bounds)
                        }
                        .eraseToAnyPublisher()
                }
            }
            .eraseToAnyPublisher()
    }
}

private extension PreferencesVM {
    func getPositionAroundSpotlightSearchField(
        _ app: NSRunningApplication, size: CGSize
    ) -> AnyPublisher<CGPoint?, Never> {
        Future<CGRect?, Never> { promise in
            DispatchQueue.global().async {
                let bounds = Application(app).flatMap { SpotlightIndicatorPosition.searchFieldBounds(in: $0) }
                promise(.success(bounds))
            }
        }
        .receive(on: DispatchQueue.main)
        .map { bounds in
            guard let bounds = bounds,
                  let screen = NSScreen.getScreenInclude(rect: bounds)
            else { return nil }

            return SpotlightIndicatorPosition.point(
                searchFieldBounds: bounds,
                indicatorSize: size,
                visibleFrame: screen.visibleFrame
            )
        }
        .eraseToAnyPublisher()
    }

    func getPositionAroundInputCursor(
        app: NSRunningApplication,
        traceID: String,
        layout: IndicatorPosition.CaretLayout,
        isRepeated: Bool = false
    ) -> AnyPublisher<CursorPosition?, Never> {
        Self.preferredCaretPositionPublisher(
            palette: { CaretPalette.shared.point(for: app, layout: layout) },
            accessibility: {
                caretLookups.position(in: app.processIdentifier, repeated: isRepeated) {
                    let started = ProcessInfo.processInfo.systemUptime
                    IndicatorDiagnostics.record("AX.begin id=\(traceID) expectedPID=\(app.processIdentifier)")
                    defer { IndicatorDiagnostics.record("AX.end id=\(traceID) elapsedMs=\((ProcessInfo.processInfo.systemUptime - started) * 1000)") }
                    return systemWideElement.getCursorRectInfo(traceID: traceID)
                }
                .map { rectInfo -> CursorPosition? in
                    // Checked for every request: the screens may have changed since a shared rectangle was found.
                    guard let rectInfo = rectInfo,
                          let screen = NSScreen.getScreenInclude(rect: rectInfo.rect)
                    else {
                        IndicatorDiagnostics.record("AX.missing id=\(traceID) reason=no-rect-or-screen")
                        return nil
                    }
                    IndicatorDiagnostics.record("AX.geometry id=\(traceID) rect=\(rectInfo.rect) container=\(rectInfo.isContainer) screen=\(screen.frame)")

                    if rectInfo.isContainer,
                       rectInfo.rect.width / screen.frame.width > 0.7 &&
                       rectInfo.rect.height / screen.frame.height > 0.7
                    {
                        IndicatorDiagnostics.record("AX.rejected id=\(traceID) reason=oversized-container")
                        return nil
                    }

                    guard let point = rectInfo.indicatorPoint(
                        on: NSScreen.screens.map(\.frame),
                        caretPosition: layout.position,
                        indicatorHeight: layout.height
                    ) else {
                        IndicatorDiagnostics.record("AX.rejected id=\(traceID) reason=offscreen-point point=\(rectInfo.indicatorPoint)")
                        return nil
                    }

                    return (point, rectInfo.isContainer)
                }
                .eraseToAnyPublisher()
            },
            awaitingConfirmation: { CaretPalette.shared.suppressesAccessibilityFallback(for: app) },
            traceID: traceID
        )
        .handleEvents(
            receiveOutput: { IndicatorDiagnostics.record("caret.delivered id=\(traceID) result=\(String(describing: $0)) frontPID=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)") },
            receiveCancel: { IndicatorDiagnostics.record("caret.cancel id=\(traceID)") }
        )
        .eraseToAnyPublisher()
    }

    func getPositionNearMouse(size: CGSize) -> AnyPublisher<CGPoint?, Never> {
        AnyPublisher.create { observer in
            guard let screen = NSScreen.getScreenWithMouse() else { return AnyCancellable {} }

            observer.send(IndicatorPosition.pointNearMouse(
                mouseLocation: NSEvent.mouseLocation,
                size: size,
                visibleFrame: screen.visibleFrame
            ))
            observer.send(completion: .finished)

            return AnyCancellable {}
        }
    }

    func screenCornerPosition(
        size: CGSize,
        windowBounds: CGRect? = nil
    ) -> IndicatorPositionInfo? {
        guard let screen = windowBounds.flatMap({ NSScreen.getScreenInclude(rect: $0) }) ??
            NSScreen.getScreenWithMouse() ?? NSScreen.main
        else { return nil }

        let point = getPositionWithin(
            rect: screen.visibleFrame,
            size: size,
            alignment: preferences.indicatorPositionAlignment ?? .bottomRight
        )
        return (.screenCorner, point)
    }

    func getPositionAround(rect: CGRect) -> (NSScreen, CGPoint)? {
        guard let screen = NSScreen.getScreenInclude(rect: rect) else { return nil }

        return (screen, rect.origin)
    }

    func getPositionAroundFloatingWindow(
        _ app: NSRunningApplication, size: CGSize
    ) -> AnyPublisher<CGPoint?, Never> {
        guard NSApplication.isSpotlightLikeApp(app.bundleIdentifier) else { return Just(nil).eraseToAnyPublisher() }

        return app.getWindowInfoPublisher()
            .map { [weak self] windowInfo -> CGPoint? in
                guard let self = self,
                      let rect = windowInfo?.bounds,
                      let (screen, point) = self.getPositionAround(rect: rect)
                else { return nil }

                let offset: CGFloat = 6

                let position = CGPoint(
                    x: point.x,
                    y: point.y + rect.height + offset
                )

                if screen.frame.contains(CGRect(origin: position, size: size)) {
                    return position
                } else {
                    return nil
                }
            }
            .eraseToAnyPublisher()
    }

    func getPositionWithin(
        rect: NSRect,
        size: CGSize,
        alignment: IndicatorPosition.Alignment
    ) -> CGPoint {
        let spacing = calcSpacing(minLength: min(rect.width, rect.height))

        switch alignment {
        case .topLeft:
            return CGPoint(
                x: rect.minX + spacing,
                y: rect.maxY - size.height - spacing
            )
        case .topCenter:
            return CGPoint(
                x: rect.midX - size.width / 2,
                y: rect.maxY - size.height - spacing
            )
        case .topRight:
            return CGPoint(
                x: rect.maxX - size.width - spacing,
                y: rect.maxY - size.height - spacing
            )
        case .center:
            return CGPoint(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2
            )
        case .centerLeft:
            return CGPoint(
                x: rect.minX + spacing,
                y: rect.midY - size.height / 2
            )
        case .centerRight:
            return CGPoint(
                x: rect.maxX - size.width - spacing,
                y: rect.midY - size.height / 2
            )
        case .bottomLeft:
            return CGPoint(
                x: rect.minX + spacing,
                y: rect.minY + spacing
            )
        case .bottomCenter:
            return CGPoint(
                x: rect.midX - size.width / 2,
                y: rect.minY + spacing
            )
        case .bottomRight:
            return CGPoint(
                x: rect.maxX - size.width - spacing,
                y: rect.minY + spacing
            )
        }
    }
}
