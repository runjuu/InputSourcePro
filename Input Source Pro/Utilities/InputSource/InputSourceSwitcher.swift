import AppKit
import Carbon
import Combine
import CoreGraphics

@MainActor
enum InputSourceSwitcher {
    struct PrivateSelectionQueue<Source: Equatable> {
        private struct Activation {
            let request: PrivateInputSourceSelector.Request
            let target: Source
            let origin: InputSourceSelectionOrigin
            var baseline: Source
            var observed: Source
            var isCurrent = true
        }

        private var active: Activation?
        private var pending: (
            attempt: SourceReconciliationCore.ShortcutAttempt<Source>?,
            target: Source, previous: Source, origin: InputSourceSelectionOrigin, select: () -> Void
        )?
        private var unconfirmed: (baseline: Source, target: Source, origin: InputSourceSelectionOrigin)?
        private let observations = PassthroughSubject<Void, Never>()

        func reconcile() { observations.send() }

        var reconciliationRequested: AnyPublisher<Void, Never> { observations.eraseToAnyPublisher() }

        var isBusy: Bool { active != nil }

        var pendingShortcut: SourceReconciliationCore.ShortcutAttempt<Source>? {
            if let pending { return pending.attempt }
            guard let active, active.isCurrent, active.origin == .shortcut, active.observed != active.target else { return nil }
            return .init(target: active.target, baseline: active.baseline)
        }

        /// A cancelled activation may still land after the source was read.
        var hasSupersededSelection: Bool { active?.isCurrent == false && pending == nil }

        struct Status {
            var unconfirmedBaseline: Source?
            var unconfirmedShortcut: Source?
            var inFlightShortcut: Source?
            var hasSupersededSelection = false
            var awaitingDelivery = false
            var needsReapplication: Bool { hasSupersededSelection || awaitingDelivery }
        }

        var status: Status {
            let inFlightShortcut: Source?
            if let pending {
                inFlightShortcut = pending.origin == .shortcut ? pending.target : nil
            } else {
                inFlightShortcut = active?.isCurrent == true && active?.origin == .shortcut ? active?.target : nil
            }
            return Status(
                unconfirmedBaseline: unconfirmed?.origin == .automatic ? unconfirmed?.baseline : nil,
                unconfirmedShortcut: unconfirmed?.origin == .shortcut ? unconfirmed?.target : nil,
                inFlightShortcut: inFlightShortcut,
                hasSupersededSelection: hasSupersededSelection,
                awaitingDelivery: isBusy && unconfirmed != nil
            )
        }

        mutating func begin(
            _ request: PrivateInputSourceSelector.Request,
            target: Source,
            current: Source,
            origin: InputSourceSelectionOrigin
        ) {
            precondition(!isBusy)
            unconfirmed = nil
            active = Activation(request: request, target: target, origin: origin, baseline: current, observed: current)
        }

        mutating func enqueue(
            target: Source, current: Source, origin: InputSourceSelectionOrigin = .automatic, select: @escaping () -> Void
        ) {
            precondition(isBusy)
            pending = (
                origin == .shortcut ? SourceReconciliationCore.ShortcutAttempt(target: target, baseline: current) : nil,
                target, current, origin, select
            )
            active?.observed = current
        }

        mutating func discardPending(current: Source? = nil) {
            unconfirmed = nil
            if let current { _ = isUnexpectedSource(current) }
            pending = nil
            active?.isCurrent = false
        }

        mutating func prepareForContextChange(current: @autoclosure () -> Source) -> (pending: Bool, confirmedShortcut: Source?) {
            let shortcut = status.unconfirmedShortcut
            let actual = isBusy || shortcut != nil ? current() : nil
            discardPending(current: actual)
            return (isBusy, actual == shortcut ? shortcut : nil)
        }

        mutating func finish(
            _ request: PrivateInputSourceSelector.Request,
            current: Source,
            result: Result<Void, PrivateInputSourceSelector.Failure>?,
            waitForDelivery: @escaping () -> Void,
            fallback: @escaping (String) -> Void
        ) -> (() -> Void)? {
            guard let active, active.request === request else { return nil }
            var action: (() -> Void)?
            if active.isCurrent, pending == nil, let result {
                switch result {
                case .success:
                    if current != active.target {
                        action = { fallback("direct activation source mismatch fallback") }
                    }
                case let .failure(error):
                    if error.isReceiveTimeout, current == active.baseline, current != active.target {
                        unconfirmed = (current, active.target, active.origin)
                        return { [observations] in
                            waitForDelivery()
                            if active.origin == .shortcut { observations.send() }
                        }
                    }
                    if error.allowsTISFallback {
                        action = { fallback("direct activation failed fallback") }
                    }
                }
                if action == nil, active.origin == .shortcut, current == active.target {
                    // A timeout can already have switched the keyboard.
                    // Confirm it before another context replaces this pane.
                    action = { [observations] in observations.send() }
                }
            }
            return release(request, current: current, fallback: action)
        }

        mutating func release(
            _ request: PrivateInputSourceSelector.Request,
            current: Source,
            fallback: (() -> Void)? = nil
        ) -> (() -> Void)? {
            guard active?.request === request else { return nil }
            defer {
                active = nil
                pending = nil
            }
            // Notifications may lag behind the reply. A newer actual source
            // supersedes both the queued selection and the original fallback.
            let settled = unconfirmed?.target == current || unconfirmed?.origin == .shortcut
            guard !isUnexpectedSource(current) else { return nil }
            if let pending {
                pending.attempt?.baseline = current
                return pending.select
            }
            if settled { return { [observations] in observations.send() } }
            return active?.isCurrent == true ? fallback : nil
        }

        mutating func isUnexpectedSource(_ actual: Source) -> Bool {
            if let unconfirmed, actual != unconfirmed.baseline { self.unconfirmed = nil }
            guard let active else { return false }
            self.active?.observed = actual
            // The in-flight request can only produce its target. A different
            // transition, including back to the original source, is newer intent.
            let unexpected = actual != active.observed && actual != active.target
            if unexpected || (active.isCurrent && actual == active.target) {
                self.active?.baseline = actual
            }
            return unexpected
        }

        func sourceForReconciliation(_ actual: Source) -> Source {
            guard let active else { return actual }
            if let pending {
                // These sources can be observed before the newest request runs.
                // Neither the previous source nor a superseded activation is a
                // new user choice to remember for the current app or website.
                if actual == active.target || actual == active.baseline || actual == pending.previous {
                    return pending.target
                }
            } else if active.isCurrent, unconfirmed == nil, actual == active.baseline {
                return active.target
            } else if !active.isCurrent, actual == active.target {
                return active.baseline
            }
            return actual
        }

        /// Where another press of a group shortcut moves on from: the newest requested source still on its way,
        /// else the actual one. Unlike `sourceForReconciliation`, which decides what to remember, this counts a
        /// request still waiting for a late delivery, and ignores one that was cancelled or has expired.
        func sourceForNextPress(_ actual: Source, isLive: (PrivateInputSourceSelector.Request) -> Bool) -> Source {
            guard let active else { return actual }
            if let pending {
                let isOnTheWay = actual == active.target || actual == active.baseline || actual == pending.previous
                return isOnTheWay ? pending.target : actual
            }
            return active.isCurrent && actual == active.baseline && isLive(active.request) ? active.target : actual
        }
    }

    struct TemporarySelection<Source: Equatable> {
        private var pending: (
            id: UUID, target: Source, temporary: Source, pid: pid_t?,
            attempt: SourceReconciliationCore.ShortcutAttempt<Source>
        )?
        private var postedReturn = false
        var pendingShortcut: SourceReconciliationCore.ShortcutAttempt<Source>? {
            isPending ? pending?.attempt : nil
        }

        var isPending: Bool { pending != nil }

        func owns(_ id: UUID) -> Bool { pending?.id == id }

        mutating func begin(target: Source, temporary: Source, baseline: Source? = nil, pid: pid_t? = nil) -> UUID {
            let id = UUID()
            let attempt = SourceReconciliationCore.ShortcutAttempt(
                target: target, baseline: baseline ?? temporary, temporary: temporary
            )
            pending = (id, target, temporary, pid, attempt)
            postedReturn = false
            return id
        }

        mutating func beginReturn(_ id: UUID) {
            guard owns(id) else { return }
            if let pending { pending.attempt.baseline = pending.temporary }
            postedReturn = true
        }

        @discardableResult
        mutating func finish(_ id: UUID) -> Bool {
            guard pending?.id == id else { return false }
            pending = nil
            return true
        }

        mutating func cancel() {
            pending = nil
        }

        mutating func sourceForReconciliation(_ actual: Source, focusedPID: pid_t? = nil) -> Source {
            guard let pending else { return actual }
            // A new app must see the actual keyboard to apply its own rule.
            if let owner = pending.pid, owner != focusedPID {
                cancel()
                return actual
            }
            if !postedReturn, actual == pending.attempt.baseline { return pending.target }
            if actual != pending.temporary, actual != pending.target {
                cancel()
                return actual
            }
            // The pane can still be holding this attempt. After seeing
            // either switch, a return to the original keyboard is manual.
            pending.attempt.baseline = pending.temporary
            // Only a target observed after posting confirms the return.
            if postedReturn, actual == pending.target { finish(pending.id) }
            return actual == pending.temporary ? pending.target : actual
        }

        /// What `sourceForReconciliation` would report, without advancing or cancelling the selection.
        func sourceForNextPress(_ actual: Source, focusedPID: pid_t?) -> Source {
            guard let pending, pending.pid == nil || pending.pid == focusedPID else { return actual }
            let isOnItsWay = actual == pending.temporary || (!postedReturn && actual == pending.attempt.baseline)
            return isOnItsWay ? pending.target : actual
        }
    }

    /// Waits for focus to leave this app after the temporary input window hands it back.
    struct ApplicationRestoration {
        private(set) var remainingChecks: Int

        init(checks: Int) {
            remainingChecks = checks
        }

        /// Returns true once waiting should stop: any app but this one is frontmost, or the checks ran out.
        /// Not only the previous app: the user may have switched to another one, or the previous app quit.
        mutating func isFinished(frontPID: pid_t?, selfPID: pid_t) -> Bool {
            if let frontPID, frontPID != selfPID { return true }
            remainingChecks -= 1
            return remainingChecks <= 0
        }
    }

    struct Descriptor: CustomStringConvertible {
        let localizedName: String
        let inputSourceID: String
        let inputModeID: String?
        let isEnabled: Bool
        let isSelectable: Bool

        var description: String {
            let mode = inputModeID ?? "nil"
            return "\(localizedName) | sourceID=\(inputSourceID) | modeID=\(mode) | enabled=\(isEnabled) | selectable=\(isSelectable)"
        }
    }

    private struct SwitchTarget {
        let localizedName: String
        let sourceID: String
        let inputModeID: String?
        let isCJKV: Bool
        let origin: InputSourceSelectionOrigin

        @MainActor
        func matches(_ inputSource: InputSource) -> Bool {
            if let inputModeID {
                return inputSource.inputModeID == inputModeID
            }

            return inputSource.id == sourceID
        }
    }

    private static let logger = ISPLogger(category: String(describing: InputSourceSwitcher.self))
    static var temporarySelection = TemporarySelection<InputSource>()
    private static var pendingWindowBaseline: InputSource?
    private static var pendingWorkItems: [DispatchWorkItem] = []
    private static var pendingPrivateSelection: PrivateInputSourceSelector.Request?
    private static var privateSelectionQueue = PrivateSelectionQueue<InputSource>()
    static var privateSelectionStatus: PrivateSelectionQueue<InputSource>.Status { privateSelectionQueue.status }
    static var pendingShortcut: SourceReconciliationCore.ShortcutAttempt<InputSource>? {
        temporarySelection.pendingShortcut ?? privateSelectionQueue.pendingShortcut
    }
    static var reconciliationRequested: AnyPublisher<Void, Never> { privateSelectionQueue.reconciliationRequested }
    static var isLayoutChangeInProgress: Bool { privateSelectionQueue.isBusy || temporarySelection.isPending }
    private static var privateSelectionActivationObserver: NSObjectProtocol?
    private static var temporaryInputWindow: NSWindow?
    private static var temporaryInputWindowPreviousApplication: NSRunningApplication?
    private static let temporaryInputWindowDuration: TimeInterval = 0.08
    // App activation notifications can arrive after the hidden window has already closed.
    private static let temporaryInputWindowActivationSuppressionDuration: TimeInterval = 0.5
    private static var temporaryInputWindowActivationSuppressionEndTime: TimeInterval = 0
    private static let syntheticEventUserData: Int64 = 0x49535043534A4B56 // "ISPCSJKV"
    private static var restoration: ApplicationRestoration?
    private static var restorationTimer: AnyCancellable?
    private static let restorationCheckInterval: TimeInterval = 0.01
    private static let restorationCheckLimit = 50

    private(set) static var isShowingTemporaryInputWindow = false

    private static let restored = PassthroughSubject<Void, Never>()

    enum LayoutUpdate { case invalidate, refresh }

    private static let layoutUpdate = PassthroughSubject<LayoutUpdate, Never>()
    static var layoutUpdates: AnyPublisher<LayoutUpdate, Never> { layoutUpdate.eraseToAnyPublisher() }

    static func invalidateLayout() {
        layoutUpdate.send(.invalidate)
    }

    /// Sends once the temporary input window has closed and focus has left this app,
    /// or once waiting for that has given up.
    static var temporaryInputWindowRestored: AnyPublisher<Void, Never> { restored.eraseToAnyPublisher() }

    /// True from the moment a temporary input window is requested until `temporaryInputWindowRestored` sends.
    static var isTemporaryInputWindowInProgress: Bool {
        isShowingTemporaryInputWindow || restoration != nil
    }

    /// The app the temporary input window took focus from, until `temporaryInputWindowRestored` sends.
    static var temporaryInputWindowPreviousPID: pid_t? {
        temporaryInputWindowPreviousApplication?.processIdentifier
    }

    static var isHandlingTemporaryInputWindowActivation: Bool {
        isShowingTemporaryInputWindow ||
            ProcessInfo.processInfo.systemUptime < temporaryInputWindowActivationSuppressionEndTime
    }

    static func isTemporaryInputWindowApplicationActivation(_ application: NSRunningApplication) -> Bool {
        guard isHandlingTemporaryInputWindowActivation else { return false }
        return isSelf(application)
    }

    private static func isSelf(_ application: NSRunningApplication?) -> Bool {
        application?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// End time for the synthetic event suppression window.
    /// ShortcutTriggerManager checks this to ignore flagsChanged events generated
    /// by synthetic keyboard events during CJKV input source fix.
    static var syntheticEventEndTime: TimeInterval = 0

    static var isSuppressingSyntheticEvents: Bool {
        ProcessInfo.processInfo.systemUptime < syntheticEventEndTime
    }

    static func isSyntheticEvent(_ event: CGEvent?) -> Bool {
        guard let event else { return false }

        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventUserData {
            return true
        }

        let eventPID = event.getIntegerValueField(.eventSourceUnixProcessID)
        return isSuppressingSyntheticEvents && eventPID == Int64(ProcessInfo.processInfo.processIdentifier)
    }

    static func discoverInputSources() -> [Descriptor] {
        return inputSourceList().map { source in
            Descriptor(
                localizedName: source.name,
                inputSourceID: source.id,
                inputModeID: source.inputModeID,
                isEnabled: source.isEnabled,
                isSelectable: source.isSelectable
            )
        }
    }

    static func logAvailableInputSources() {
        let sources = discoverInputSources()
        let description = sources.map(\.description).joined(separator: "\n")
        logger.debug { "Discovered input sources (\(sources.count)):\n\(description)" }
    }

    static func inputSourceForReconciliation() -> InputSource {
        if let request = pendingPrivateSelection,
           request.deadline <= ProcessInfo.processInfo.systemUptime || PrivateInputSourceSelector.keyFocusPID() != request.pid {
            cancelPrivateSelection()
        }
        let actual = InputSource.getCurrentInputSource()
        if actual != pendingWindowBaseline { pendingWindowBaseline = nil }
        if privateSelectionQueue.isUnexpectedSource(actual) {
            // Preserve a newer external choice after an already-sent activation finishes.
            cancelPrivateSelection()
            if let pid = PrivateInputSourceSelector.keyFocusPID() {
                privateSelectionQueue.enqueue(target: actual, current: actual) {
                    guard PrivateInputSourceSelector.keyFocusPID() == pid,
                          InputSource.getCurrentInputSource() != actual else { return }
                    selectInputSource(actual.tisInputSource, reason: "newer external selection")
                }
            }
        }
        let source = privateSelectionQueue.sourceForReconciliation(actual)
        let focus = temporarySelection.isPending ? switchFocus(expectedPID: nil).pid : nil
        return temporarySelection.sourceForReconciliation(source, focusedPID: focus)
    }

    /// Only reads: a press must not cancel or requeue the selection it moves on from.
    static func sourceForNextPress() -> InputSource {
        let source = privateSelectionQueue.sourceForNextPress(InputSource.getCurrentInputSource()) {
            $0.deadline > ProcessInfo.processInfo.systemUptime && PrivateInputSourceSelector.keyFocusPID() == $0.pid
        }
        let focus = temporarySelection.isPending ? switchFocus(expectedPID: nil).pid : nil
        return temporarySelection.sourceForNextPress(source, focusedPID: focus)
    }

    static func prepareForContextChange() -> (pending: Bool, confirmedShortcut: InputSource?) {
        let change = privateSelectionQueue.prepareForContextChange(current: InputSource.getCurrentInputSource())
        clearPrivateSelectionRequest()
        // A pending window retry belongs to the old pane even when the
        // next one has the same PID and already shows its desired source.
        let windowPending = pendingWindowBaseline != nil
        pendingWindowBaseline = nil
        return (change.pending || windowPending, change.confirmedShortcut)
    }

    static func switchToInputSource(
        sourceID: String,
        cJKVFixStrategy: CJKVFixStrategy? = CJKVFixStrategy.defaultStrategy,
        expectedPID: pid_t? = nil
    ) {
        cancelPendingWorkItems()
        guard let tisTarget = resolveInputSourceBySourceID(sourceID) else {
            logger.debug { "No input source found for sourceID=\(sourceID)" }
            return
        }

        let target = SwitchTarget(
            localizedName: tisTarget.name,
            sourceID: tisTarget.id,
            inputModeID: tisTarget.inputModeID,
            isCJKV: isCJKVInputSource(tisTarget),
            origin: .automatic
        )

        switchToTarget(
            target,
            tisTarget: tisTarget,
            cJKVFixStrategy: cJKVFixStrategy,
            expectedPID: expectedPID
        )
    }

    @discardableResult
    static func switchToInputMode(
        modeID: String,
        cJKVFixStrategy: CJKVFixStrategy? = CJKVFixStrategy.defaultStrategy,
        expectedPID: pid_t? = nil,
        origin: InputSourceSelectionOrigin = .automatic
    ) -> Bool {
        cancelPendingWorkItems()
        guard let tisTarget = resolveInputSourceByModeID(modeID) else {
            logger.debug { "No input source found for modeID=\(modeID)" }
            return false
        }

        let target = SwitchTarget(
            localizedName: tisTarget.name,
            sourceID: tisTarget.id,
            inputModeID: modeID,
            isCJKV: isCJKVInputSource(tisTarget),
            origin: origin
        )

        return switchToTarget(
            target,
            tisTarget: tisTarget,
            cJKVFixStrategy: cJKVFixStrategy,
            expectedPID: expectedPID
        )
    }

    @discardableResult
    static func switchToInputSource(
        _ inputSource: InputSource,
        cJKVFixStrategy: CJKVFixStrategy?,
        expectedPID: pid_t? = nil,
        origin: InputSourceSelectionOrigin = .automatic
    ) -> Bool {
        cancelPendingWorkItems()
        let target = SwitchTarget(
            localizedName: inputSource.name,
            sourceID: inputSource.id,
            inputModeID: inputSource.inputModeID,
            isCJKV: inputSource.isCJKVR,
            origin: origin
        )

        if inputSource.isCJKVR, let modeID = inputSource.inputModeID {
            return switchToInputMode(
                modeID: modeID, cJKVFixStrategy: cJKVFixStrategy, expectedPID: expectedPID, origin: origin
            )
        }

        return switchToTarget(
            target,
            tisTarget: inputSource.tisInputSource,
            cJKVFixStrategy: cJKVFixStrategy,
            expectedPID: expectedPID
        )
    }

    @discardableResult
    private static func switchToTarget(
        _ target: SwitchTarget,
        tisTarget: TISInputSource,
        cJKVFixStrategy: CJKVFixStrategy?,
        expectedPID: pid_t?
    ) -> Bool {
        IndicatorDiagnostics.record("switch.target source=\(target.sourceID) mode=\(target.inputModeID ?? "nil") strategy=\(String(describing: cJKVFixStrategy))")
        let focus = switchFocus(expectedPID: expectedPID)
        guard focus.matchesRequest else { return false }
        // Cancelling a sent IPC cannot recall it. Keep later selections behind
        // its bounded wait; a timed-out receiver could still process it later.
        if privateSelectionQueue.isBusy {
            guard let pid = focus.pid else { return false }
            privateSelectionQueue.enqueue(
                target: InputSource(tisInputSource: tisTarget),
                current: InputSource.getCurrentInputSource(),
                origin: target.origin
            ) {
                guard PrivateInputSourceSelector.keyFocusPID() == pid else { return }
                switchToTarget(target, tisTarget: tisTarget, cJKVFixStrategy: cJKVFixStrategy, expectedPID: pid)
            }
            return true
        }
        guard target.isCJKV, let cJKVFixStrategy else {
            return selectInputSource(tisTarget, reason: "target") == noErr
        }

        switch cJKVFixStrategy {
        case .temporaryInputWindow, .previousInputSourceShortcut:
            guard focus.canUseFocusWorkarounds, let pid = focus.pid else {
                return selectInputSource(tisTarget, reason: "CJKV target") == noErr
            }
            if cJKVFixStrategy == .temporaryInputWindow {
                return switchToCJKVTargetWithTemporaryInputWindow(target, tisTarget: tisTarget, pid: pid)
            } else {
                return switchToCJKVTargetWithPreviousInputSourceShortcut(target, tisTarget: tisTarget, pid: pid)
            }
        case .directActivation:
            return switchToCJKVTargetWithDirectActivation(tisTarget, expectedPID: expectedPID, origin: target.origin)
        }
    }

    private static func switchToCJKVTargetWithDirectActivation(
        _ source: TISInputSource,
        expectedPID: pid_t?,
        origin: InputSourceSelectionOrigin
    ) -> Bool {
        let fallbackPID = expectedPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        switch PrivateInputSourceSelector.prepare(source, expectedPID: expectedPID) {
        case let .failure(error):
            logger.debug { "Direct activation could not start: \(error)" }
            IndicatorDiagnostics.record("switch.directActivation prepare=\(error)")
            guard error.allowsTISFallback,
                  let fallbackPID, NSWorkspace.shared.frontmostApplication?.processIdentifier == fallbackPID
            else { return false }
            return selectInputSource(source, reason: "direct activation unavailable fallback") == noErr

        case let .success(request):
            let target = InputSource(tisInputSource: source)
            privateSelectionQueue.begin(request, target: target, current: InputSource.getCurrentInputSource(), origin: origin)
            pendingPrivateSelection = request
            privateSelectionActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { notification in
                MainActor.assumeIsolated {
                    guard pendingPrivateSelection === request,
                          let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app.processIdentifier != request.pid
                    else { return }
                    cancelPrivateSelection()
                }
            }
            PrivateInputSourceSelector.select(request) { result in
                IndicatorDiagnostics.record("switch.directActivation pid=\(request.pid) result=\(result)")
                let actual = InputSource.getCurrentInputSource()
                let isValid = pendingPrivateSelection === request && request.validationFailure(
                    focusPID: PrivateInputSourceSelector.keyFocusPID,
                    now: { ProcessInfo.processInfo.systemUptime }
                ) == nil
                if isValid, case let .failure(error) = result {
                    logger.debug { "Direct activation failed: \(error)" }
                }
                let nextSelection = privateSelectionQueue.finish(
                    request, current: actual, result: isValid ? result : nil,
                    waitForDelivery: {
                        let remaining = max(0, request.deadline - ProcessInfo.processInfo.systemUptime)
                        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
                            let current = InputSource.getCurrentInputSource()
                            let next = privateSelectionQueue.release(request, current: current)
                            performSelectionAndRefreshLayout(next)
                        }
                    }
                ) { reason in
                    selectInputSource(source, reason: reason)
                }
                if pendingPrivateSelection === request { clearPrivateSelectionRequest() }
                performSelectionAndRefreshLayout(nextSelection)
            }
            return true
        }
    }

    // Reconciliation may already have observed a late delivery while layout
    // reads were suspended. Refresh even if release returns no further work.
    static func performSelectionAndRefreshLayout(_ selection: (() -> Void)?) {
        selection?()
        layoutUpdate.send(.refresh)
    }

    private static func cancelPrivateSelection(current: InputSource? = nil) {
        privateSelectionQueue.discardPending(current: current)
        clearPrivateSelectionRequest()
    }

    private static func clearPrivateSelectionRequest() {
        if let request = pendingPrivateSelection {
            request.cancel()
            pendingPrivateSelection = nil
        }
        if let observer = privateSelectionActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            privateSelectionActivationObserver = nil
        }
    }

    private static func canUseFocusWorkarounds(for pid: pid_t?) -> Bool {
        guard let pid else { return false }
        return switchFocus(expectedPID: pid).canUseFocusWorkarounds
    }

    private static func switchToCJKVTargetWithTemporaryInputWindow(
        _ target: SwitchTarget,
        tisTarget: TISInputSource,
        pid: pid_t
    ) -> Bool {
        logger.debug { "Applying CJKV fix using temporary input window" }
        let baseline = InputSource.getCurrentInputSource()
        guard canUseFocusWorkarounds(for: pid) else { return false }
        pendingWindowBaseline = baseline
        guard selectInputSource(tisTarget, reason: "CJKV target") == noErr else {
            pendingWindowBaseline = nil
            return false
        }
        if InputSource.getCurrentInputSource() != baseline { pendingWindowBaseline = nil }
        // Selection and the subsequent layout read can outlive focus.
        guard canUseFocusWorkarounds(for: pid) else { return true }
        // A window requested while the previous one is still handing focus back takes over that wait.
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        temporaryInputWindowPreviousApplication = applicationToRestore(
            frontmost: frontmostApplication,
            frontmostIsSelf: isSelf(frontmostApplication),
            restoring: temporaryInputWindowPreviousApplication
        )
        restoration = nil
        restorationTimer = nil
        isShowingTemporaryInputWindow = true
        if let app = temporaryInputWindowPreviousApplication, CaretPalette.shared.point(for: app) != nil {
            // The indicator's queued activation can place itself from that sample; let it run first, as activating
            // the window blocks the main thread on the input method's session activation.
            scheduleWorkItem(after: 0.001) { showTemporaryInputWindow(for: pid) }
        } else {
            // Without a sample the activation is deferred anyway, and the deferral would only queue the window
            // behind the activation pipeline.
            showTemporaryInputWindow(for: pid)
        }

        scheduleWorkItem(after: temporaryInputWindowDuration + 0.05) {
            let currentInputSource = InputSource.getCurrentInputSource()
            // Once the system has switched away, even a return to the
            // original source can be a new manual choice.
            guard pendingWindowBaseline == currentInputSource else { return }
            pendingWindowBaseline = nil
            if !target.matches(currentInputSource), canUseFocusWorkarounds(for: pid) {
                selectInputSource(tisTarget, reason: "CJKV target mismatch fallback")
            }
        }
        return true
    }

    enum BounceResult: Equatable {
        case rejected, selected, pending(UUID)
    }

    struct SwitchFocus {
        let pid: pid_t?
        let panelPID: pid_t?
        let matchesRequest: Bool
        let canUseFocusWorkarounds: Bool

        init(
            expectedPID: pid_t?, keyFocus: pid_t?, frontmost: pid_t?,
            restoring: Bool = false, previousPID: pid_t? = nil
        ) {
            var keyFocus = keyFocus
            var frontmost = frontmost
            if restoring {
                // The window holds focus on the original app's behalf. A new
                // frontmost app takes precedence over a stale handback.
                let own = ProcessInfo.processInfo.processIdentifier
                if frontmost == own { frontmost = previousPID ?? expectedPID }
                if keyFocus == own { keyFocus = frontmost ?? previousPID ?? expectedPID }
            }
            pid = keyFocus ?? frontmost
            matchesRequest = expectedPID == nil || pid == expectedPID
            canUseFocusWorkarounds = matchesRequest && pid != nil && (frontmost == nil || frontmost == pid)
            if let expectedPID, let keyFocus, expectedPID == frontmost, keyFocus != expectedPID {
                panelPID = keyFocus
            } else {
                panelPID = nil
            }
        }
    }

    static func switchFocus(expectedPID: pid_t?) -> SwitchFocus {
        SwitchFocus(
            expectedPID: expectedPID,
            keyFocus: PrivateInputSourceSelector.keyFocusPID(),
            frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            restoring: isTemporaryInputWindowInProgress || isHandlingTemporaryInputWindowActivation,
            previousPID: temporaryInputWindowPreviousPID
        )
    }

    static func beginShortcutBounce(
        target: TISInputSource, temporary: TISInputSource, pid: pid_t? = nil,
        select: @MainActor (TISInputSource, String) -> OSStatus = { performTISSelection($0, reason: $1) },
        isStillFocused: @MainActor () -> Bool
    ) -> BounceResult {
        // A layout read can block the scheduled return. Keep conversion
        // disabled until the real source is selected or the bounce ends.
        invalidateLayout()
        defer {
            if !temporarySelection.isPending { layoutUpdate.send(.refresh) }
        }
        let id = temporarySelection.begin(
            target: InputSource(tisInputSource: target),
            temporary: InputSource(tisInputSource: temporary),
            baseline: InputSource.getCurrentInputSource(), pid: pid
        )
        guard isStillFocused(), select(target, "CJKV target") == noErr else {
            temporarySelection.finish(id)
            return .rejected
        }
        guard isStillFocused(), select(temporary, "CJKV bounce") == noErr else {
            temporarySelection.finish(id)
            return .selected
        }
        return .pending(id)
    }

    static func cancelShortcutBounce(_ id: UUID) {
        if temporarySelection.finish(id) { privateSelectionQueue.reconcile() }
        layoutUpdate.send(.refresh)
    }

    private static func switchToCJKVTargetWithPreviousInputSourceShortcut(
        _ target: SwitchTarget,
        tisTarget: TISInputSource,
        pid: pid_t
    ) -> Bool {
        let shortcut = getPreviousInputSourceShortcut()
        let temporary = shortcut.flatMap { _ in resolveNonCJKVSource() }
        let canPost = temporary != nil && canPostShortcuts()
        // Resolving the alternate layout can outlive the requesting app.
        guard canUseFocusWorkarounds(for: pid) else { return false }
        guard let previousShortcut = shortcut, let nonCJKVSource = temporary, canPost else {
            return selectInputSource(tisTarget, reason: "CJKV target shortcut fallback") == noErr
        }

        // Suppress modifier event processing in ShortcutTriggerManager for the duration
        // of the CJKV fix sequence (~300ms) to prevent synthetic keyboard events from
        // corrupting modifier tracking state and blocking subsequent shortcut triggers.
        syntheticEventEndTime = ProcessInfo.processInfo.systemUptime + 0.35
        logger.debug { "Applying CJKV fix using previous input source shortcut" }
        // The non-CJKV bounce is an implementation detail, not the user's choice
        // to remember for the active app while the shortcut finishes.
        let result = beginShortcutBounce(
            target: tisTarget, temporary: nonCJKVSource, pid: pid, isStillFocused: { canUseFocusWorkarounds(for: pid) }
        )
        guard case let .pending(selectionID) = result else {
            syntheticEventEndTime = 0
            return result == .selected
        }

        scheduleWorkItem(after: 0.1, execute: {
            let actual = InputSource.getCurrentInputSource()
            guard temporarySelection.owns(selectionID), canUseFocusWorkarounds(for: pid),
                  actual == InputSource(tisInputSource: nonCJKVSource) else {
                cancelShortcutBounce(selectionID)
                return
            }
            temporarySelection.beginReturn(selectionID)
            triggerShortcut(previousShortcut, pid: pid, selectionID: selectionID, onFinish: { currentInputSource in
                defer {
                    if temporarySelection.finish(selectionID) { privateSelectionQueue.reconcile() }
                }
                if temporarySelection.owns(selectionID), canUseFocusWorkarounds(for: pid),
                   currentInputSource == InputSource(tisInputSource: nonCJKVSource), !target.matches(currentInputSource) {
                    selectInputSource(tisTarget, reason: "CJKV target mismatch fallback")
                }
            })
        })
        return true
    }

    @discardableResult
    static func selectInputSource(
        _ source: TISInputSource,
        reason: String,
        select: (TISInputSource) -> OSStatus = { TISSelectInputSource($0) }
    ) -> OSStatus {
        // TIS may change the layout before the selection call returns.
        invalidateLayout()
        defer { layoutUpdate.send(.refresh) }
        return performTISSelection(source, reason: reason, select: select)
    }

    private static func performTISSelection(
        _ source: TISInputSource,
        reason: String,
        select: (TISInputSource) -> OSStatus = { TISSelectInputSource($0) }
    ) -> OSStatus {
        let status = select(source)
        IndicatorDiagnostics.record("switch.TISSelect source=\(source.id) reason=\(reason) status=\(status)")
        if status != noErr {
            logger.debug { "TISSelectInputSource failed (\(reason)) with status \(status)" }
        }
        return status
    }

    private static func canPostShortcuts() -> Bool {
        if PermissionsVM.checkAccessibility(prompt: false) {
            return true
        } else {
            logger.debug { "Accessibility permission missing; cannot post input source shortcut." }
            return false
        }
    }

    private static func resolveNonCJKVSource() -> TISInputSource? {
        return inputSourceList().first(where: { !isCJKVInputSource($0) && $0.isSelectable && $0.isEnabled })
    }

    private static func resolveInputSourceByModeID(_ modeID: String) -> TISInputSource? {
        return inputSourceList().first(where: { $0.inputModeID == modeID && $0.isSelectable })
    }

    private static func resolveInputSourceBySourceID(_ sourceID: String) -> TISInputSource? {
        let matches = inputSourceList().filter { $0.id == sourceID && $0.isSelectable }
        if matches.isEmpty {
            return nil
        }

        if matches.count > 1 {
            logger.debug { "Multiple input sources found for sourceID=\(sourceID). Prefer inputModeID selection." }
        }

        if let base = matches.first(where: { $0.inputModeID == nil }) {
            return base
        }

        return matches.first
    }

    private static func inputSourceList() -> [TISInputSource] {
        let inputSourceNSArray = TISCreateInputSourceList(nil, false).takeRetainedValue() as NSArray
        return inputSourceNSArray as? [TISInputSource] ?? []
    }

    private static func isCJKVInputSource(_ source: TISInputSource) -> Bool {
        guard let lang = source.sourceLanguages.first else { return false }
        return lang == "ru" || lang == "ko" || lang == "ja" || lang == "vi" || lang.hasPrefix("zh")
    }

    private static func cancelPendingWorkItems() {
        pendingWindowBaseline = nil
        cancelPrivateSelection(current: privateSelectionQueue.isBusy ? InputSource.getCurrentInputSource() : nil)
        temporarySelection.cancel()
        syntheticEventEndTime = 0
        closeTemporaryInputWindow()
        guard !pendingWorkItems.isEmpty else { return }
        pendingWorkItems.forEach { $0.cancel() }
        pendingWorkItems.removeAll()
    }

    private static func scheduleWorkItem(after delay: TimeInterval, execute work: @escaping () -> Void) {
        weak var weakItem: DispatchWorkItem?
        let item = DispatchWorkItem {
            guard let item = weakItem else { return }
            defer { removePendingWorkItem(item) }
            guard !item.isCancelled else { return }
            work()
        }
        weakItem = item

        pendingWorkItems.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private static func removePendingWorkItem(_ item: DispatchWorkItem) {
        if let index = pendingWorkItems.firstIndex(where: { $0 === item }) {
            pendingWorkItems.remove(at: index)
        }
    }

    /// Adapted from macism's showTemporaryInputWindow approach.
    /// macism is MIT licensed, copyright (c) 2023 https://github.com/laishulu.
    private static func showTemporaryInputWindow(for pid: pid_t?) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            closeTemporaryInputWindow()
            return
        }

        let screenRect = screen.visibleFrame
        let windowSize = NSSize(width: 3, height: 3)
        let contentRect = NSRect(
            x: screenRect.maxX - windowSize.width - 8,
            y: screenRect.minY + 8,
            width: windowSize.width,
            height: windowSize.height
        )

        let window = TemporaryInputWindow(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(origin: .zero, size: windowSize))

        window.contentView = textView
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0.01
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        // Recheck after the deferred display and AppKit window construction.
        guard canUseFocusWorkarounds(for: pid) else {
            window.close()
            isShowingTemporaryInputWindow = false
            finishRestoration()
            return
        }
        temporaryInputWindow = window
        suppressTemporaryInputWindowActivation()
        IndicatorDiagnostics.record("switch.temporaryWindow show previousPID=\(temporaryInputWindowPreviousApplication?.processIdentifier ?? 0) frame=\(window.frame)")

        window.makeKeyAndOrderFront(nil)
        IndicatorDiagnostics.record("switch.temporaryWindow step=orderedFront")
        NSApp.activate(ignoringOtherApps: true)
        IndicatorDiagnostics.record("switch.temporaryWindow step=activated")
        window.makeFirstResponder(textView)
        IndicatorDiagnostics.record("switch.temporaryWindow step=firstResponder")

        scheduleWorkItem(after: temporaryInputWindowDuration) {
            closeTemporaryInputWindow()
        }
    }

    /// The app a new temporary input window hands focus back to. While the previous window is still
    /// handing focus back, this app or no app can be frontmost; the app being restored is the one to return to.
    static func applicationToRestore<App>(frontmost: App?, frontmostIsSelf: Bool, restoring: App?) -> App? {
        frontmost == nil || frontmostIsSelf ? restoring ?? frontmost : frontmost
    }

    private static func closeTemporaryInputWindow() {
        guard isShowingTemporaryInputWindow else { return }
        isShowingTemporaryInputWindow = false
        if let window = temporaryInputWindow {
            IndicatorDiagnostics.record("switch.temporaryWindow close previousPID=\(temporaryInputWindowPreviousApplication?.processIdentifier ?? 0)")
            temporaryInputWindow = nil
            window.orderOut(nil)
            window.close()
            IndicatorDiagnostics.record("switch.temporaryWindow step=closed")
            suppressTemporaryInputWindowActivation()
        }

        guard let previousApplication = temporaryInputWindowPreviousApplication,
              !isSelf(previousApplication),
              isSelf(NSWorkspace.shared.frontmostApplication),
              previousApplication.activate(options: [])
        else {
            IndicatorDiagnostics.record("switch.temporaryWindow restored reason=no-handback previousPID=\(temporaryInputWindowPreviousApplication?.processIdentifier ?? 0) frontPID=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)")
            finishRestoration()
            return
        }

        IndicatorDiagnostics.record("switch.temporaryWindow step=previousActivated")
        waitForRestoration()
    }

    // Not a scheduled work item: the next switch cancels those, but must not cut this wait short.
    // Polled, not notified: consumers read frontmostApplication, which in 19 of 32 measured switches still
    // returned this app when didActivateApplicationNotification for the previous app arrived (~10ms before the poll).
    private static func waitForRestoration() {
        restoration = ApplicationRestoration(checks: restorationCheckLimit)
        restorationTimer = Timer.interval(seconds: restorationCheckInterval)
            .sink { _ in checkRestoration() }
    }

    private static func checkRestoration() {
        guard var current = restoration else { return }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard current.isFinished(frontPID: frontPID, selfPID: ProcessInfo.processInfo.processIdentifier) else {
            restoration = current
            return
        }
        IndicatorDiagnostics.record("switch.temporaryWindow restored previousPID=\(temporaryInputWindowPreviousApplication?.processIdentifier ?? 0) frontPID=\(frontPID ?? 0) remainingChecks=\(current.remainingChecks)")
        finishRestoration()
    }

    private static func finishRestoration() {
        restoration = nil
        restorationTimer = nil
        temporaryInputWindowPreviousApplication = nil
        restored.send()
    }

    private static func suppressTemporaryInputWindowActivation() {
        temporaryInputWindowActivationSuppressionEndTime = ProcessInfo.processInfo.systemUptime +
            temporaryInputWindowActivationSuppressionDuration
    }
}

private final class TemporaryInputWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

extension InputSourceSwitcher {
    struct HotKeyInfo {
        let keyCode: CGKeyCode
        let modifiers: CGEventFlags
    }

    /// Retrieves the "Select Previous Input Source" shortcut from system defaults.
    /// Target ID 60 is the system standard for "Select Previous Input Source".
    static func getPreviousInputSourceShortcut() -> HotKeyInfo? {
        guard let dict = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys"),
              let hotKeys = dict["AppleSymbolicHotKeys"] as? [String: Any],
              let inputSourceDict = hotKeys["60"] as? [String: Any] else {
            
            logger.debug { "Could not find Input Source shortcut in global preferences." }
            return nil
        }
        
        if let enabled = inputSourceDict["enabled"] as? Bool, !enabled {
            logger.debug { "The 'Select Previous Input Source' shortcut is currently disabled in System Settings." }
            return nil
        }
        
        guard let value = inputSourceDict["value"] as? [String: Any],
              let parameters = value["parameters"] as? [Int],
              parameters.count >= 3 else {
            logger.debug { "Invalid parameter format found in plist." }
            return nil
        }
        
        let rawKeyCode = parameters[1]
        let rawModifiers = parameters[2]
        let cgModifiers = convertCarbonModifiersToCGFlags(carbonFlags: rawModifiers)
        
        return HotKeyInfo(keyCode: CGKeyCode(rawKeyCode), modifiers: cgModifiers)
    }

    /// Helper to convert legacy Carbon modifier integers to modern CGEventFlags
    static func convertCarbonModifiersToCGFlags(carbonFlags: Int) -> CGEventFlags {
        var flags = CGEventFlags()
        
        // Carbon modifier bitmasks
        if (carbonFlags & 131072) != 0 { flags.insert(.maskShift) }
        if (carbonFlags & 262144) != 0 { flags.insert(.maskControl) }
        if (carbonFlags & 524288) != 0 { flags.insert(.maskAlternate) } // Option key
        if (carbonFlags & 1048576) != 0 { flags.insert(.maskCommand) }
        
        return flags
    }

    // Reading punctuation's layout can block on TIS. Use the sample to
    // finish the shortcut before that read can make the sample stale.
    static func finishSyntheticShortcut(_ current: InputSource, onFinish: (InputSource) -> Void) {
        onFinish(current)
        layoutUpdate.send(.refresh)
    }

    static func finishShortcutEvents(
        isStillFocused: () -> Bool, postCommand: () -> Void, finish: (Bool) -> Void
    ) {
        let focused = isStillFocused()
        if focused { postCommand() }
        finish(focused)
    }

    private static func postCommand(using source: CGEventSource?) {
        let kVK_Command: CGKeyCode = 55
        if let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: kVK_Command, keyDown: true),
           let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: kVK_Command, keyDown: false) {
            markSyntheticEvent(cmdDown)
            markSyntheticEvent(cmdUp)
            cmdDown.flags = .maskCommand
            cmdUp.flags = []
            cmdDown.post(tap: .cghidEventTap)
            cmdUp.post(tap: .cghidEventTap)
        } else {
            logger.debug {
                "Failed to create Command event."
            }
        }
    }

    /// Triggers the specified keyboard shortcut programmatically.
    private static func triggerShortcut(
        _ hotKey: HotKeyInfo, pid: pid_t?, selectionID: UUID, onFinish: @escaping (InputSource) -> Void
    ) {
        let source = CGEventSource(stateID: .hidSystemState)
        
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: hotKey.keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: hotKey.keyCode, keyDown: false)
        else {
            logger.debug { "Failed to create key press event." }
            finishSyntheticShortcut(InputSource.getCurrentInputSource(), onFinish: onFinish)
            return
        }
        
        markSyntheticEvent(keyDown)
        markSyntheticEvent(keyUp)
        keyDown.flags = hotKey.modifiers
        keyUp.flags = hotKey.modifiers
        invalidateLayout()
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        
        scheduleWorkItem(after: 0.1, execute: {
            finishShortcutEvents(
                isStillFocused: { canUseFocusWorkarounds(for: pid) },
                postCommand: { postCommand(using: source) },
                finish: { focused in
                    if !focused { temporarySelection.finish(selectionID) }
                    scheduleWorkItem(after: 0.1, execute: {
                        finishSyntheticShortcut(InputSource.getCurrentInputSource(), onFinish: onFinish)
                    })
                }
            )
        })
    }

    private static func markSyntheticEvent(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventUserData)
    }
}
