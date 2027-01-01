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

extension CursorRectInfo {
    func position(
        for layout: IndicatorPosition.CaretLayout, screens: [CGRect] = NSScreen.screens.map(\.frame)
    ) -> PreferencesVM.CursorPosition? {
        guard let point = indicatorPoint(
            on: screens, caretPosition: layout.position, indicatorHeight: layout.height
        ) else { return nil }
        return (point, isContainer)
    }
}

/// Accessibility caret lookups: one at a time per app, and repeated ones less often in an app that answers slowly.
/// Main queue only. Every request gets a result.
final class CaretLookups {
    enum Purpose {
        case tracking, pinnedShortcut, placement, shortcutPlacement

        var isTracking: Bool { self == .tracking || self == .pinnedShortcut }

        @MainActor
        static func placement(for event: IndicatorVM.ActivateEvent) -> Self {
            switch event {
            case .showCurrentInputSource, .functionKeyModeChanges, .inputSourceChanges(_, .shortcut),
                 .capsLockChanges, .longMouseDown:
                return .shortcutPlacement
            default:
                return .placement
            }
        }
    }

    // A dot and an expanded label can share the same read, but their heights
    // can put them on opposite sides of the caret. Cache the field geometry.
    typealias Position = CursorRectInfo
    typealias Lookup = () throws -> Position?
    typealias Completion = (_ result: Result<Position?, Error>, _ startedAt: TimeInterval, _ endedAt: TimeInterval) -> Void

    // A floating terminal can own the focused field while the helper observes
    // another app. Keep changes with the pending or cached read they affect.
    private final class ReadState {
        var sameField = true
        var canTrack = true
        var confirmedFocusAt: TimeInterval = -.infinity
        private var selectionChangedAt: TimeInterval = -.infinity

        func noteSelection(at time: TimeInterval) {
            selectionChangedAt = max(selectionChangedAt, time)
        }

        func selectionUnchanged(since startedAt: TimeInterval) -> Bool {
            startedAt >= selectionChangedAt
        }

        func isCurrent(_ startedAt: TimeInterval, lastInputAt: TimeInterval) -> Bool {
            selectionUnchanged(since: startedAt) && startedAt >= lastInputAt
        }
    }

    private struct Running {
        let state: ReadState
        let activationID: String?
        let result: Future<Position?, Never>
        var superseded = false
    }

    static let shared = CaretLookups()
    static let typingPause: TimeInterval = 0.3
    /// How long the indicator may lag behind the caret in a slow app.
    static let longestLag: TimeInterval = 3

    private let now: () -> TimeInterval
    private let secondsSinceInput: () -> TimeInterval
    private let frontmostPID: () -> pid_t?
    private let delay: (TimeInterval) -> AnyPublisher<Void, Never>
    private let run: (@escaping Lookup, @escaping Completion) -> Void
    private var backoff = CaretQueryBackoff()
    private var running: [pid_t: Running] = [:]
    // A failed focus read counts as an attempt for shortcut placement,
    // but it says nothing about the cost of a geometry query.
    private var lastAttempt: (pid: pid_t, startedAt: TimeInterval)?
    private var answers: [pid_t: (startedAt: TimeInterval, duration: TimeInterval, position: Position?, state: ReadState)] = [:]
    // A one-time label can replace the cached answer while the tracker still
    // displays an earlier read. Keep the dot's own selection and input history.
    private var tracked: (pid: pid_t, startedAt: TimeInterval, state: ReadState, position: Position?, shownAt: TimeInterval)?

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        secondsSinceInput: @escaping () -> TimeInterval = CaretLookups.secondsSinceInput,
        frontmostPID: @escaping () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier },
        delay: @escaping (TimeInterval) -> AnyPublisher<Void, Never> = { Timer.delay(seconds: $0).mapToVoid().eraseToAnyPublisher() },
        run: @escaping (@escaping Lookup, @escaping Completion) -> Void = CaretLookups.runInBackground
    ) {
        self.now = now
        self.secondsSinceInput = secondsSinceInput
        self.frontmostPID = frontmostPID
        self.delay = delay
        self.run = run
    }

    /// Preferences can restart tracking without moving focus away from a one-time activation.
    func trackingStarted(in pid: pid_t? = nil) {
        for (owner, request) in running where pid == nil || pid == owner {
            request.state.canTrack = false
        }
        if pid == nil || lastAttempt?.pid == pid { lastAttempt = nil }
        if let pid { answers[pid] = nil } else { answers.removeAll() }
        if pid == nil || tracked?.pid == pid { tracked = nil }
    }

    func focusChanged(in pid: pid_t? = nil, confirmedAt: TimeInterval? = nil) {
        for (owner, request) in running where pid == nil || pid == owner {
            request.state.sameField = false
            if let confirmedAt {
                request.state.confirmedFocusAt = max(request.state.confirmedFocusAt, confirmedAt)
            }
        }
        trackingStarted(in: pid)
    }

    func hasTrackableRead(in pid: pid_t) -> Bool {
        guard let read = running[pid] else { return false }
        return read.state.canTrack && !read.superseded
    }

    /// A pending tracker can replace its timer when a label has cleared
    /// the app pause and there is no actual read to wait for.
    func canResumeAfterQuickReply(in pid: pid_t) -> Bool {
        running[pid] == nil && backoff.pauseEnd(for: pid) == nil
    }

    func hasLongPauseRemaining(in pid: pid_t) -> Bool {
        guard let end = backoff.pauseEnd(for: pid) else { return false }
        return end > now() + Self.longestLag
    }

    /// The typing debounce must not extend this app's recovery window.
    /// Leave a gap between retries if a focus read fails after the pause.
    func typingDeadline(in pid: pid_t) -> TimeInterval? {
        guard let end = backoff.pauseEnd(for: pid) else { return nil }
        return max(end, lastAttemptStart(in: pid) ?? end) + Self.longestLag
    }

    func lastAttemptStart(in pid: pid_t) -> TimeInterval? {
        guard let lastAttempt, lastAttempt.pid == pid else { return nil }
        return lastAttempt.startedAt
    }

    /// Only time spent asking the app counts toward its next polling interval.
    func lastQueryTiming(in pid: pid_t) -> (startedAt: TimeInterval, duration: TimeInterval)? {
        guard let last = answers[pid] else { return nil }
        return (last.startedAt, last.duration)
    }

    /// Editors can move the caret without generating any keyboard or mouse events.
    func selectionChanged(in pid: pid_t, at uptime: TimeInterval? = nil) {
        let time = uptime ?? now()
        running[pid]?.state.noteSelection(at: time)
        if let last = answers[pid] { last.state.noteSelection(at: time) }
        if let tracked, tracked.pid == pid, tracked.state !== answers[pid]?.state {
            tracked.state.noteSelection(at: time)
        }
    }

    func isDisplayedPositionCurrent(in pid: pid_t) -> Bool {
        guard let tracked, tracked.pid == pid, tracked.position != nil else { return false }
        return tracked.state.isCurrent(tracked.startedAt, lastInputAt: now() - secondsSinceInput())
    }

    /// A one-time label can read a new point between polls. Use it once
    /// for the same field, even when the last tracking read found no caret.
    func canReuseNewerPosition(in pid: pid_t) -> Bool {
        guard let tracked, tracked.pid == pid, tracked.state.selectionUnchanged(since: tracked.startedAt),
              let last = answers[pid], last.startedAt > tracked.startedAt, running[pid] == nil else { return false }
        let time = now()
        guard last.duration >= CaretQueryLimit.slowReply,
              time - last.startedAt < CaretQueryLimit.pollInterval(for: last.duration) else { return false }
        let input = time - secondsSinceInput()
        guard last.state.isCurrent(last.startedAt, lastInputAt: input) else { return false }
        // A confirmed missing caret supersedes an older point. A failed focus
        // read does not update last, so it cannot retire a valid position.
        guard let position = last.position else { return tracked.position != nil }
        guard let previous = tracked.position, tracked.startedAt >= input else { return true }
        // A modifier shortcut can reveal movement without a key-down event.
        return previous.rect != position.rect || previous.kind != position.kind
    }

    private func isCurrent(_ startedAt: TimeInterval, in pid: pid_t, lastInputAt: TimeInterval? = nil) -> Bool {
        guard let last = answers[pid] else { return false }
        return last.state.isCurrent(startedAt, lastInputAt: lastInputAt ?? now() - secondsSinceInput())
    }

    /// The helper can observe programmatic movement with no matching keyboard or mouse event.
    func helperProvidedPosition(in pid: pid_t) {
        if lastAttempt?.pid == pid { lastAttempt = nil }
        answers[pid] = nil
        if tracked?.pid == pid { tracked = nil }
        running[pid]?.superseded = true
    }

    func geometry(
        in pid: pid_t, purpose: Purpose, activationID: String? = nil,
        stillNeedsAccessibility: @escaping () -> Bool = { true }, lookup: @escaping Lookup
    ) -> AnyPublisher<Position?, Never> {
        return Deferred { [self] () -> AnyPublisher<Position?, Never> in
            func resume() -> AnyPublisher<Position?, Never> {
                // The helper may have supplied a position or suppressed AX while this request waited.
                guard stillNeedsAccessibility() else { return Just(nil).eraseToAnyPublisher() }
                return self.geometry(in: pid, purpose: purpose, activationID: activationID,
                                     stillNeedsAccessibility: stillNeedsAccessibility, lookup: lookup)
            }
            // A tracker with no point can still acknowledge a selection
            // change during backoff. A later shortcut may find the caret.
            if purpose.isTracking, tracked?.pid != pid || (tracked?.position == nil && answers[pid] == nil) {
                let time = now()
                tracked = (pid, time, ReadState(), nil, time)
            }
            if let running = running[pid] {
                // A helper heartbeat can resubscribe the same activation while its AX fallback is still running.
                if let activationID, running.activationID == activationID, running.state.sameField {
                    return running.result.eraseToAnyPublisher()
                }
                // A tracker waiting for a one-time check can place its fresh answer
                // before the label decides whether to suppress itself.
                return running.result
                    .flatMap { [self] position -> AnyPublisher<Position?, Never> in
                        if purpose.isTracking, running.activationID != nil, let position,
                           running.state.sameField, let last = answers[pid], last.state === running.state,
                           isCurrent(last.startedAt, in: pid), stillNeedsAccessibility() {
                            return Just(position).eraseToAnyPublisher()
                        }
                        return resume()
                    }
                    .eraseToAnyPublisher()
            }
            if purpose == .tracking {
                switch trackingDecision(in: pid) {
                case .query: break
                case .hide: return Just(nil).eraseToAnyPublisher()
                case let .reuse(position): return Just(position).eraseToAnyPublisher()
                case let .wait(seconds):
                    return delay(seconds)
                        .flatMap { resume() }
                        .eraseToAnyPublisher()
                }
            }

            let state = ReadState()
            // A floating panel may own the field while another app stays frontmost.
            let front = frontmostPID()
            let result = Future<Position?, Never> { promise in
                self.run(lookup) { result, startedAt, endedAt in
                    let superseded = self.running.removeValue(forKey: pid)?.superseded == true
                    guard self.frontmostPID() == front else {
                        self.trackingStarted(in: pid)
                        return promise(.success(nil))
                    }
                    if state.canTrack, !superseded {
                        self.lastAttempt = (pid, startedAt)
                    }
                    // The focused element may now belong to a different process. No geometry was queried.
                    guard case let .success(position) = result else { return promise(.success(nil)) }
                    self.backoff.noteAnswer(from: pid, startedAt: startedAt, endedAt: endedAt)
                    // A resolved helper focus supersedes even a one-time read of the previous field.
                    guard !superseded, startedAt >= state.confirmedFocusAt else { return promise(.success(nil)) }
                    // An explicit shortcut has no matching focus activation to replace its old field.
                    if purpose == .shortcutPlacement, !state.sameField { return promise(.success(nil)) }
                    // The activation observer may have started this lookup for the new field before
                    // the tracking observer heard about it. Superseded activations cancel their own subscription.
                    if state.canTrack {
                        self.answers[pid] = (startedAt, endedAt - startedAt, position, state)
                    } else if purpose.isTracking {
                        return promise(.success(nil))
                    }
                    // Heartbeats share one activation lookup. If the selection moved during
                    // the read, fall back to the configured position instead of querying again.
                    if activationID != nil, !state.isCurrent(startedAt, lastInputAt: self.now() - self.secondsSinceInput()) {
                        return promise(.success(nil))
                    }
                    promise(.success(position))
                }
            }
            running[pid] = Running(state: state, activationID: activationID, result: result)
            return result.eraseToAnyPublisher()
        }
        .handleEvents(receiveOutput: { [self] position in
            // Completing a cancelled lookup must not extend the life of the position still on screen.
            guard purpose.isTracking else { return }
            if let last = answers[pid] {
                let time = now()
                // Keep field identity when the caret is missing. A focus
                // change or a helper handoff clears the whole record.
                tracked = (pid, position == nil ? time : last.startedAt, last.state, position, time)
            } else if tracked?.pid == pid, tracked?.position != nil {
                tracked = nil
            }
        })
        .eraseToAnyPublisher()
    }

    private enum TrackingDecision {
        case query, hide, reuse(Position?), wait(TimeInterval)
    }

    private func trackingDecision(in pid: pid_t) -> TrackingDecision {
        // Poll spacing starts at 25 ms, before per-app backoff starts at 50 ms.
        if canReuseNewerPosition(in: pid) { return .reuse(answers[pid]?.position) }
        guard let pauseEnd = backoff.pauseEnd(for: pid) else { return .query }
        let time = now()
        let lastInputAt = time - secondsSinceInput()
        // A lookup between two key presses delays the second one. If typing never pauses, ask now and then anyway.
        let wait = max(pauseEnd, min(lastInputAt + Self.typingPause, pauseEnd + Self.longestLag)) - time
        guard wait > 0 else { return .query }

        IndicatorDiagnostics.record("AX.postponed pid=\(pid) wait=\(wait)")
        if let last = answers[pid], isCurrent(last.startedAt, in: pid, lastInputAt: lastInputAt) {
            return .reuse(last.position)
        }
        guard let tracked, tracked.pid == pid, tracked.position != nil,
              time + wait <= tracked.shownAt + Self.longestLag else {
            // Hide stale geometry now. The next input or poll will retry once the pause ends.
            return .hide
        }
        return .wait(wait)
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

    private static func runInBackground(_ lookup: @escaping Lookup, completion: @escaping Completion) {
        DispatchQueue.global().async {
            let startedAt = ProcessInfo.processInfo.systemUptime
            let result = Result(catching: lookup)
            let endedAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { completion(result, startedAt, endedAt) }
        }
    }
}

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
        isAlwaysOnVisible: (() -> Bool)? = nil,
        traceID: String = UUID().uuidString,
        query: ((IndicatorPosition.CaretLayout) -> AnyPublisher<CursorPosition?, Never>)? = nil
    ) -> AnyPublisher<IndicatorPositionInfo?, Never> {
        let purpose = CaretLookups.Purpose.placement(for: event)
        let fallback = {
            self.getDefaultIndicatorPositionPublisher(appSize: appSize, app: app, traceID: traceID, purpose: purpose)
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
        let query = query ?? { self.getPositionAroundInputCursor(app: app, traceID: traceID, layout: $0, purpose: purpose) }
        let layout = { alwaysOnHeight().map { self.caretLayout(indicatorHeight: $0) } }
        let ready = Self.caretPositionWhenReadyPublisher(
            query: {
                guard let layout = layout() else { return Just(nil).eraseToAnyPublisher() }
                return query(layout)
            },
            changes: CaretPalette.shared.changes,
            awaitingConfirmation: { CaretPalette.shared.isAwaitingConfirmation(for: app) }
        )
        let caret = isAlwaysOnVisible.map { isVisible in
            Self.visibleCaretPublisher(
                ready,
                palette: { layout().flatMap { CaretPalette.shared.point(for: app, layout: $0) } },
                isVisible: isVisible
            )
        }
        return Self.positionUnlessCaretAvailablePublisher(caret: caret ?? ready, fallback: fallback)
    }

    static func visibleCaretPublisher(
        _ ready: AnyPublisher<CursorPosition?, Never>,
        palette: @escaping () -> CGPoint? = { nil },
        isVisible: @escaping () -> Bool
    ) -> AnyPublisher<CursorPosition?, Never> {
        // Finish listening for helper updates before giving the tracker a turn
        // to place the AX answer. A heartbeat must not restart the completed read.
        ready.first()
            .receive(on: DispatchQueue.main)
            .map { position -> CursorPosition? in
                if let point = palette() { return (point, false) }
                return isVisible() ? position : nil
            }
            .eraseToAnyPublisher()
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
        traceID: String,
        purpose: CaretLookups.Purpose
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
                                        layout: self.caretLayout(indicatorHeight: appSize.height),
                                        purpose: purpose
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

    func getAlwaysOnCaretPublisher(
        app: NSRunningApplication, purpose: CaretLookups.Purpose = .tracking
    ) -> AnyPublisher<CursorRectInfo?, Never> {
        guard preferences.isEnhancedModeEnabled,
              isAbleToQueryLocation(app),
              !NSApplication.isSpotlightLikeApp(app.bundleIdentifier)
        else { return Just(nil).eraseToAnyPublisher() }

        let traceID = UUID().uuidString
        IndicatorDiagnostics.record("position.alwaysOn id=\(traceID) pid=\(app.processIdentifier)")
        return getCaretGeometry(app: app, traceID: traceID, purpose: purpose)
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
        purpose: CaretLookups.Purpose
    ) -> AnyPublisher<CursorPosition?, Never> {
        Self.preferredCaretPositionPublisher(
            palette: { CaretPalette.shared.point(for: app, layout: layout) },
            accessibility: {
                self.getCaretGeometry(app: app, traceID: traceID, purpose: purpose)
                    .map { $0?.position(for: layout) }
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

    func getCaretGeometry(
        app: NSRunningApplication, traceID: String, purpose: CaretLookups.Purpose
    ) -> AnyPublisher<CursorRectInfo?, Never> {
        let pid = app.processIdentifier
        return CaretLookups.shared.geometry(
            in: pid, purpose: purpose, activationID: purpose.isTracking ? nil : traceID,
            stillNeedsAccessibility: {
                CaretPalette.shared.point(for: app) == nil &&
                    !CaretPalette.shared.suppressesAccessibilityFallback(for: app)
            }
        ) {
            let started = ProcessInfo.processInfo.systemUptime
            IndicatorDiagnostics.record("AX.begin id=\(traceID) expectedPID=\(pid)")
            defer { IndicatorDiagnostics.record("AX.end id=\(traceID) elapsedMs=\((ProcessInfo.processInfo.systemUptime - started) * 1000)") }
            return try systemWideElement.getCursorRectInfo(expectedPID: pid, traceID: traceID)
        }
        .map { rectInfo in
            guard let rectInfo, let screen = NSScreen.getScreenInclude(rect: rectInfo.rect) else {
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
            return rectInfo
        }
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
