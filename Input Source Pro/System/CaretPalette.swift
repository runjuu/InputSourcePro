import AppKit
import Carbon
import Combine
import AXSwift

/// Optional cursor support, activated only after helper setup succeeds.
@MainActor
final class CaretPalette {
    static let shared = CaretPalette()
    private let updates = PassthroughSubject<Void, Never>()
    private let connectionUpdates = PassthroughSubject<Void, Never>()
    private let lookups: CaretLookups
    private(set) var isEnabled = false
    private(set) var connection = Connection.disconnected
    var isConnected: Bool { connection != .disconnected }
    var isSuspended: Bool { suspension.isSuspended }

    var changes: AnyPublisher<Void, Never> { updates.eraseToAnyPublisher() }
    var connectionChecks: AnyPublisher<Void, Never> { connectionUpdates.eraseToAnyPublisher() }

    private let sourceID = "com.runjuu.Input-Source-Pro.inputmethod.PaletteControl"
    private var sample: Sample?
    private var paneChange: PaneChange?
    private var pendingConfirmation: Confirmation?
    private var focus = FocusReadiness()
    private var focusID: String?
    private var focusObserver: CaretFocusObserver?
    private var focusGeneration = 0
    private var focusApplication: NSRunningApplication?
    private var textFocus: TextFocus { focus.state }
    private var focusedAt = ProcessInfo.processInfo.systemUptime
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var activitySubscription: AnyCancellable?
    private var restorationSubscription: AnyCancellable?
    private var channel: CaretChannel?
    private var channelGeneration = UUID()
    private var suspension = Suspension()

    init(lookups: CaretLookups = .shared) {
        self.lookups = lookups
    }

    enum Connection {
        case disconnected, ready, verified

        func fallback(enabled: Bool, secureInput: @autoclosure () -> Bool, focus: () -> Fallback) -> Fallback {
            guard enabled else { return .available }
            if secureInput() { return .suppressed }
            guard self == .verified else { return .available }
            return focus()
        }
    }

    enum TextFocus {
        case input, nonInput, unknown, pending, unavailable

        init(role: Role?, subrole: String? = nil) {
            if subrole == "AXSecureTextField" { self = .nonInput; return }
            switch role {
            case .textArea, .textField, .comboBox:
                self = .input
            case .webArea, .button, .checkBox, .radioButton, .popUpButton,
                 .menuItem, .toolbar, .staticText, .image, .link:
                self = .nonInput
            default:
                // Custom editors such as Zed expose only a window or group.
                self = .unknown
            }
        }

        var permitsCaret: Bool { self == .input || self == .unknown }
    }

    struct Confirmation {
        let pid: pid_t
        let uptime: TimeInterval

        func isCurrent(for pid: pid_t, now: TimeInterval, focusedAt: TimeInterval) -> Bool {
            self.pid == pid && uptime >= focusedAt && now >= uptime && now - uptime < 0.75
        }
    }

    struct FocusReadiness {
        private(set) var state: TextFocus = .unknown
        private(set) var needsRefresh = false
        var confirmation: Confirmation?

        mutating func begin(pid: pid_t?, at uptime: TimeInterval) {
            state = .pending
            needsRefresh = false
            confirmation = pid.map { Confirmation(pid: $0, uptime: uptime) }
        }

        mutating func receive(
            _ update: CaretFocusObserver.Update,
            generation: Int,
            pid: pid_t?,
            since uptime: TimeInterval,
            frontmostPID: pid_t?
        ) -> Bool {
            guard update.isCurrent(generation: generation, pid: pid, since: uptime) else { return false }
            guard frontmostPID == update.pid else {
                // The observer caches this result even when temporary focus prevents us from using it.
                needsRefresh = true
                return false
            }
            resolve(update.state, pid: update.pid, at: update.uptime)
            return true
        }

        mutating func resolve(_ state: TextFocus, pid: pid_t?, at uptime: TimeInterval) {
            self.state = state
            confirmation = state.permitsCaret ? pid.map { Confirmation(pid: $0, uptime: uptime) } : nil
        }

        /// Handles a helper report without a caret; returns whether it is current.
        /// The report's session is not checked: an app getting focus back, for example after a floating
        /// panel such as Raycast closes, starts a new helper session whose first report is this one.
        mutating func receiveMissingCaret(
            at uptime: TimeInterval,
            after lastUptime: TimeInterval,
            focusedAt: TimeInterval,
            isTemporaryInputWindowInProgress: Bool,
            pid: pid_t?
        ) -> Bool {
            // A report from before the current focus would replace its wait with one that is never current.
            guard uptime >= lastUptime, uptime >= focusedAt, !isTemporaryInputWindowInProgress else { return false }
            // Wait for the helper's next sample rather than falling back to the mouse. Custom editors
            // such as Zed expose no text field to Accessibility, so `unknown` focus waits too.
            if state.permitsCaret, let pid { confirmation = Confirmation(pid: pid, uptime: uptime) }
            return true
        }

        /// Stops waiting for a helper that paused its queries, so Accessibility is used at once;
        /// returns whether the report is current.
        mutating func receivePause(
            from reporter: pid_t, at uptime: TimeInterval, focusedAt: TimeInterval, pid: pid_t?
        ) -> Bool {
            guard state.permitsCaret, reporter == pid, uptime >= focusedAt else { return false }
            confirmation = nil
            return true
        }

        func isAwaitingConfirmation(for pid: pid_t, now: TimeInterval, focusedAt: TimeInterval) -> Bool {
            (state == .pending || state.permitsCaret)
                && confirmation?.isCurrent(for: pid, now: now, focusedAt: focusedAt) == true
        }
    }

    struct Suspension {
        enum Reason: Hashable { case systemSleep, displaySleep, inactiveSession }
        private var reasons: Set<Reason> = []
        var isSuspended: Bool { !reasons.isEmpty }

        mutating func set(_ reason: Reason, suspended: Bool) {
            if suspended { reasons.insert(reason) } else { reasons.remove(reason) }
        }
    }

    struct PaneChange {
        // After the grace period AX can try, but a point from the previous pane is still stale.
        static let grace: TimeInterval = 0.1
        let pid: pid_t
        let uptime: TimeInterval

        func rejects(_ pid: pid_t, at time: TimeInterval) -> Bool {
            self.pid == pid && time < uptime
        }

        func isWaiting(for pid: pid_t, now: TimeInterval) -> Bool {
            self.pid == pid && now - uptime < Self.grace
        }
    }

    struct Sample {
        let rect: CGRect
        let pid: pid_t
        let uptime: TimeInterval

        func point(
            for pid: pid_t,
            now: TimeInterval,
            focusedAt: TimeInterval,
            screens: [CGRect],
            paneChange: PaneChange? = nil,
            caretPosition: IndicatorPosition.CaretPosition = .above,
            indicatorHeight: CGFloat = 0
        ) -> CGPoint? {
            guard self.pid == pid, uptime >= focusedAt, now >= uptime, now - uptime < 0.75,
                  paneChange?.rejects(pid, at: uptime) != true,
                  [rect.origin.x, rect.origin.y, rect.width, rect.height].allSatisfy(\.isFinite),
                  rect.width >= 0, rect.width <= 10, rect.height > 0, rect.height <= 200,
                  screens.contains(where: { $0.intersects(rect.insetBy(dx: -1, dy: 0)) })
            else { return nil }
            // IMK returns AppKit screen coordinates, already bottom-left based.
            // A window sliding in from above (Ghostty's quick terminal) can show the caret's foot while its top is still off screen.
            return CursorRectInfo(rect: rect, kind: .caret).indicatorPoint(
                on: screens,
                caretPosition: caretPosition,
                indicatorHeight: indicatorHeight
            )
        }
    }

    private func source() -> TISInputSource? {
        CaretInputSource.find(sourceID, bundleIdentifier: sourceID)
    }

    func start() {
        guard !isEnabled,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        else { return }
        let generation = UUID()
        channelGeneration = generation
        do {
            let channel = try CaretChannel(role: .application, onMessage: { [weak self] message in
                MainActor.assumeIsolated {
                    guard let self = self, self.channelGeneration == generation else { return }
                    self.receive(message)
                }
            }, onConnectionChange: { [weak self] connected in
                MainActor.assumeIsolated {
                    guard let self, self.channelGeneration == generation, !connected else { return }
                    self.disconnect()
                }
            })
            try channel.start()
            self.channel = channel
        } catch {
            NSLog("Could not start the private cursor-helper connection: %@", String(describing: error))
            return
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                // The temporary input window briefly activates this app, and the previous app's reactivation
                // can arrive while frontmostApplication still reports this app; rebind once restoration completes.
                // That reactivation can also arrive after restoration completed: keep the bound app's state,
                // as the restoration subscriber does.
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if InputSourceSwitcher.isTemporaryInputWindowInProgress { return }
                if let app, InputSourceSwitcher.isHandlingTemporaryInputWindowActivation,
                   InputSourceSwitcher.isTemporaryInputWindowApplicationActivation(app)
                    || app.processIdentifier == self?.focusApplication?.processIdentifier
                { return }
                self?.watchTextFocus()
            }
        })
        restorationSubscription = InputSourceSwitcher.temporaryInputWindowRestored
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self = self,
                      !InputSourceSwitcher.isTemporaryInputWindowInProgress,
                      self.focus.needsRefresh ||
                        NSWorkspace.shared.frontmostApplication?.processIdentifier != self.focusApplication?.processIdentifier
                else { return }
                self.watchTextFocus()
            }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } })
        isEnabled = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heartbeat() }
        }
        if suspension.isSuspended {
            timer?.fireDate = .distantFuture
        }
        let activityEvents: NSEvent.EventTypeMask = [
            .keyDown, .flagsChanged, .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]
        activitySubscription = NSEvent.watch(matching: activityEvents)
            .merge(with: NSEvent.watchLocal(matching: activityEvents))
            .map { _ in () }
            .throttle(for: .milliseconds(16), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.sendActivity() }
    }

    func startAndWaitForConnection() async -> Bool {
        start()
        let generation = channelGeneration
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while isEnabled, generation == channelGeneration {
            if isConnected { return true }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            do { try await Task.sleep(nanoseconds: 50_000_000) }
            catch { return false }
        }
        return false
    }

    func receive(_ message: CaretMessage) {
        switch message {
        case .ready:
            guard !isConnected else { return }
            // A running helper can connect even when its input source is deselected.
            connection = .ready
            connectionUpdates.send(())
        case let .position(position):
            receive(position)
        case .activity: break
        }
    }

    func disconnect() {
        guard isConnected else { return }
        let wasTracking = connection == .verified
        connection = .disconnected
        sample = nil
        paneChange = nil
        pendingConfirmation = nil
        focusID = nil
        focusApplication = nil
        focusGeneration += 1
        focusObserver?.watch(pid: nil, generation: focusGeneration)
        connectionUpdates.send(())
        if wasTracking { updates.send(()) }
    }

    func heartbeat() {
        guard isConnected, !suspension.isSuspended else { return }
        // An unverified socket can earn a stability check without disturbing AX lookups.
        guard connection == .verified else {
            connectionUpdates.send(())
            return
        }
        sendActivity(isInputEvent: false)
        updates.send(()) // Expire a stale sample even if the helper stops sending.
    }

    func confirmConnection() {
        guard connection == .ready, !suspension.isSuspended else { return }
        connection = .verified
        watchTextFocus()
    }

    private func sendActivity(isInputEvent: Bool = true) {
        guard connection == .verified else { return }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let permitsTracking = !suspension.isSuspended && !IsSecureEventInputEnabled()
            && pid != ProcessInfo.processInfo.processIdentifier && pid == focusApplication?.processIdentifier
            && textFocus.permitsCaret
        channel?.send(.activity(CaretActivity(pid: pid, uptime: ProcessInfo.processInfo.systemUptime,
                                             focusID: focusID ?? "", permitsTracking: permitsTracking,
                                             isInputEvent: isInputEvent)))
    }

    private func watchTextFocus() {
        guard connection == .verified else { return }
        focusGeneration += 1
        sample = nil
        pendingConfirmation = nil
        focusID = nil
        focusedAt = ProcessInfo.processInfo.systemUptime
        lookups.focusChanged(confirmedAt: focusedAt)
        focusApplication = NSWorkspace.shared.frontmostApplication
        paneChange = nil
        focus.begin(pid: focusApplication?.processIdentifier, at: focusedAt)
        guard !suspension.isSuspended,
              focusApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            focusApplication = nil
            focusObserver?.watch(pid: nil, generation: focusGeneration)
            focus.resolve(.nonInput, pid: nil, at: focusedAt)
            updates.send(())
            return
        }
        sendActivity(isInputEvent: false)
        if focusObserver == nil {
            focusObserver = CaretFocusObserver(onSelectionChange: { [lookups] pid, observedAt in
                lookups.selectionChanged(in: pid, at: observedAt)
            }) { [weak self] update in
                Task { @MainActor in self?.receiveFocus(update) }
            }
        }
        focusObserver?.watch(pid: focusApplication?.processIdentifier, generation: focusGeneration)
        updates.send(())
    }

    private func receiveFocus(_ update: CaretFocusObserver.Update) {
        guard connection == .verified, !suspension.isSuspended,
              focus.receive(update, generation: focusGeneration, pid: focusApplication?.processIdentifier,
                            since: focusedAt, frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        else { return }
        focusedAt = update.uptime
        lookups.focusChanged(in: update.pid, confirmedAt: focusedAt)
        IndicatorDiagnostics.record("helper.focus pid=\(update.pid) kind=\(textFocus) focusedAt=\(focusedAt)")
        sample = nil
        pendingConfirmation = nil
        // Wait for geometry belonging to this field, not an AX fallback or the old field.
        focusID = textFocus == .input ? UUID().uuidString : nil
        updates.send(())
        sendActivity()
    }

    func handleLifecycleEvent(reason: Suspension.Reason, suspended: Bool) {
        suspension.set(reason, suspended: suspended)
        guard isEnabled else { return }
        timer?.fireDate = suspension.isSuspended ? .distantFuture : Date(timeIntervalSinceNow: 0.25)
        guard suspension.isSuspended, connection == .verified else { return }
        sample = nil
        paneChange = nil
        pendingConfirmation = nil
        focus.confirmation = nil
        focusID = nil
        focusedAt = ProcessInfo.processInfo.systemUptime
        lookups.focusChanged(confirmedAt: focusedAt)
        focusGeneration += 1
        focusObserver?.watch(pid: nil, generation: focusGeneration)
        sendActivity(isInputEvent: false)
        // The manager rechecks selection on wake, even when the same socket survived sleep.
        connection = .ready
        updates.send(())
    }

    func stop() {
        guard isEnabled else { return }
        let wasTracking = connection == .verified
        isEnabled = false
        connection = .disconnected
        channelGeneration = UUID()
        channel?.stop()
        channel = nil
        activitySubscription?.cancel()
        activitySubscription = nil
        restorationSubscription = nil
        timer?.invalidate()
        timer = nil
        sample = nil
        paneChange = nil
        pendingConfirmation = nil
        focusID = nil
        focusGeneration += 1
        // During a reconnect, a new AX read can already be placing a shortcut.
        // Stopping a listener or an unverified socket does not change that field.
        if wasTracking {
            focusedAt = ProcessInfo.processInfo.systemUptime
            lookups.focusChanged(confirmedAt: focusedAt)
        }
        focusObserver = nil
        focusApplication = nil
        focus = FocusReadiness()
        if let source = source() { TISDeselectInputSource(source) }
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        connectionUpdates.send(())
        if wasTracking { updates.send(()) }
    }

    private func receive(_ position: CaretPosition) {
        guard connection == .verified, !suspension.isSuspended, !IsSecureEventInputEnabled() else { return }
        let rectString = position.rect
        let pid = Int(position.pid)
        let uptime = position.uptime
        let pending = position.pending
        let now = ProcessInfo.processInfo.systemUptime
        IndicatorDiagnostics.record("helper.receive pid=\(pid) rect=\(NSRectFromString(rectString)) empty=\(rectString.isEmpty) pending=\(pending) paused=\(position.paused == true) sampleUptime=\(uptime) focus=\(textFocus) focusedAt=\(focusedAt) session=\(position.session.prefix(8))")
        let lastUptime = max(sample?.uptime ?? 0, pendingConfirmation?.uptime ?? 0)
        if let focusID = focusID, position.focusID != focusID {
            IndicatorDiagnostics.record("helper.rejected reason=focus-token-mismatch pid=\(pid)")
            // The helper may have activated after the focus notification was sent.
            if Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0) == pid {
                sendActivity()
            }
            return
        }
        // A previous pane's reply can arrive after the terminal probe.
        guard paneChange?.rejects(position.pid, at: uptime) != true else { return }
        if position.paused == true {
            if focus.receivePause(from: position.pid, at: uptime, focusedAt: focusedAt,
                                  pid: focusApplication?.processIdentifier) {
                sample = nil
                paneChange = nil
                pendingConfirmation = nil
            }
        } else if rectString.isEmpty && !pending {
            // The temporary input window's focus steal makes the helper report focus loss;
            // the sample stays valid for the app that gets focus back. A floating panel such as Raycast
            // taking key focus also leaves the caret where it was, so the sample is kept and serves the app
            // while fresh; a field change within the app clears it through the focus update.
            if focus.receiveMissingCaret(
                at: uptime, after: lastUptime, focusedAt: focusedAt,
                isTemporaryInputWindowInProgress: InputSourceSwitcher.isTemporaryInputWindowInProgress,
                pid: focusApplication?.processIdentifier
            ) {
                pendingConfirmation = nil
            }
        } else if textFocus.permitsCaret, let owner = pid_t(exactly: pid),
                  // The temporary input window may hold focus while the helper reports the app it took it from.
                  Self.holdsFocus(owner),
                  uptime >= focusedAt, uptime <= now,
                  uptime >= lastUptime {
            if pending {
                pendingConfirmation = Confirmation(pid: owner, uptime: uptime)
            } else {
                pendingConfirmation = nil
                sample = Sample(rect: NSRectFromString(rectString), pid: owner, uptime: uptime)
                paneChange = nil
                if sample?.point(for: owner, now: now, focusedAt: focusedAt,
                                 screens: NSScreen.screens.map(\.frame)) != nil {
                    focus.confirmation = nil
                    lookups.helperProvidedPosition(in: owner)
                }
            }
        } else {
            IndicatorDiagnostics.record("helper.rejected reason=focus-pid-or-time pid=\(pid) lastUptime=\(lastUptime) frontPID=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)")
        }
        updates.send(())
    }

    /// Whether `pid` is the app the user is typing in: frontmost, or the app the
    /// temporary input window took focus from while it holds it.
    private static func holdsFocus(_ pid: pid_t) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            || InputSourceSwitcher.temporaryInputWindowPreviousPID == pid
    }

    func point(
        for app: NSRunningApplication,
        layout: IndicatorPosition.CaretLayout = .init(position: .above, height: 0)
    ) -> CGPoint? {
        guard connection == .verified, !suspension.isSuspended, !IsSecureEventInputEnabled(), textFocus.permitsCaret,
              focusApplication?.processIdentifier == app.processIdentifier,
              Self.holdsFocus(app.processIdentifier)
        else {
            IndicatorDiagnostics.record("helper.unavailable pid=\(app.processIdentifier) enabled=\(isEnabled) suspended=\(suspension.isSuspended) focus=\(textFocus) frontPID=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)")
            return nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        let point = sample?.point(
            for: app.processIdentifier, now: now,
            focusedAt: focusedAt, screens: NSScreen.screens.map(\.frame),
            paneChange: paneChange, caretPosition: layout.position,
            indicatorHeight: layout.height
        )
        IndicatorDiagnostics.record("helper.lookup pid=\(app.processIdentifier) point=\(String(describing: point)) samplePID=\(sample?.pid ?? 0) ageMs=\(sample.map { (now - $0.uptime) * 1000 } ?? -1) sampleRect=\(String(describing: sample?.rect)) focusedAt=\(focusedAt)")
        return point
    }

    /// Watcher signals can be speculative. A probe with a PID confirms the pane changed.
    func markSampleStale(in pid: pid_t? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        lookups.focusChanged(in: pid, confirmedAt: pid == nil ? nil : now)
        guard connection == .verified, let owner = pid ?? sample?.pid,
              focusApplication?.processIdentifier == owner else { return }
        if pid == nil, paneChange?.isWaiting(for: owner, now: now) == true { return }
        paneChange = PaneChange(pid: owner, uptime: now)
        pendingConfirmation = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + PaneChange.grace) { [weak self] in
            guard self?.paneChange?.uptime == now else { return }
            self?.updates.send(())
        }
    }

    enum Fallback { case available, waiting, suppressed }

    private func fallback(for app: NSRunningApplication) -> Fallback {
        let pid = app.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier else { return .suppressed }
        return connection.fallback(enabled: isEnabled, secureInput: IsSecureEventInputEnabled()) {
            guard !suspension.isSuspended, Self.holdsFocus(pid) else { return .available }
            // The indicator may receive an activation before our workspace observer.
            guard focusApplication?.processIdentifier == pid else { return .waiting }
            let now = ProcessInfo.processInfo.systemUptime
            if focus.isAwaitingConfirmation(for: pid, now: now, focusedAt: focusedAt)
                || paneChange?.isWaiting(for: pid, now: now) == true { return .waiting }
            guard textFocus.permitsCaret else { return .suppressed }
            return pendingConfirmation?.isCurrent(for: pid, now: now, focusedAt: focusedAt) == true
                ? .waiting : .available
        }
    }

    func suppressesAccessibilityFallback(for app: NSRunningApplication) -> Bool {
        fallback(for: app) != .available
    }

    func isAwaitingConfirmation(for app: NSRunningApplication) -> Bool {
        fallback(for: app) == .waiting
    }
}
