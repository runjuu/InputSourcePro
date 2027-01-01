import Combine

enum InputSourceSelectionOrigin: Equatable {
    case automatic
    case shortcut
}

/// Shared PRODUCTION reconciliation implementation, specialized with immutable test values
/// in the hostless SwiftPM XCTest target. This file is compiled into the app's target too.
/// No AppKit, TIS, preference store or timer is ever created here.
@MainActor
enum SourceReconciliationCore {
    final class SelectionOutcome<Source> {
        // A manual return can mask a late physical delivery. Only a reducer
        // still tracking this panel should consume the physical keyboard.
        var manualReturnSample: (target: Source, actual: Source)?
        var manual: Source?
        var observedTarget = false
        var focusedWhenObserved: Bool?
        var afterCancellation: ((Source) -> (manual: Bool, pending: Bool))?

        func reset() {
            manualReturnSample = nil
            manual = nil
            observedTarget = false
            focusedWhenObserved = nil
            afterCancellation = nil
        }
    }

    struct PanelSources<Source> {
        var values: [Source] = []
        var outcome: SelectionOutcome<Source>?
    }

    enum KeyboardOwner<Context> {
        case current
        case panel(Context)
        case otherApp(Context)
        case unavailable

        var isCurrent: Bool {
            if case .current = self { return true }
            return false
        }
    }

    // A queued shortcut can start and finish between notifications. Share
    // its dispatch baseline with the pending app even after the queue drains.
    final class ShortcutAttempt<Source> {
        let target: Source
        var baseline: Source
        let temporary: Source?

        init(target: Source, baseline: Source, temporary: Source? = nil) {
            self.target = target
            self.baseline = baseline
            self.temporary = temporary
        }

        func isRollback(_ actual: Source) -> Bool where Source: Equatable {
            baseline == actual || temporary == actual
        }
    }

    struct Snapshot<Context, Source, Reason> {
        let appKind: Context?
        let inputSource: Source
        let inputSourceChangeReason: Reason
        var awaitingFocus = false
        var shortcutOwner: (
            context: Context, revision: UInt64, attempt: ShortcutAttempt<Source>?, published: Bool
        )?
        var awaitingShortcut: ShortcutAttempt<Source>?
        var panelSelection: (context: Context, previous: PanelSources<Source>, target: Source)?
    }

    enum Action<Context, Source> {
        case start
        case appChanged(Context)
        case terminalSelection(Source)
        case switchInputSourceByShortcut(Source, panel: Context? = nil)
        case inputSourceChanged(Source)
    }

    /// Serializes synchronous Combine effects through the complete downstream
    /// scan/dedup/Published assignment. Nested sends are FIFO admissions; no
    /// downstream callback occurs before the current subject.send returns.
    ///
    /// Safety contract: bounded admissions and per-drain deliveries. Reaching
    /// either limit enters a STICKY TERMINAL FAULT, rejecting further sends.
    /// Previously delivered effects are NOT rolled back; queued events after
    /// fault are NOT delivered. The onFault callback fires once after safe
    /// cleanup. No claim of durable, lossless delivery under fault/cancellation.
    /// A downstream subscriber which never returns cannot be preempted.
    @MainActor
    final class SerializedActionRelay<Event> {
        struct Limits {
            let maxQueued: Int
            let maxDeliveriesPerDrain: Int
            init(maxQueued: Int = 64, maxDeliveriesPerDrain: Int = 256) {
                precondition(maxQueued > 0 && maxDeliveriesPerDrain > 0)
                self.maxQueued = maxQueued
                self.maxDeliveriesPerDrain = maxDeliveriesPerDrain
            }
        }

        enum Fault: Equatable {
            case queuedLimit(Int)
            case deliveryLimit(Int)
        }

        enum Admission: Equatable {
            case accepted // admission, NOT a guarantee of effect completion
            case fault(Fault)
        }

        private let subject = PassthroughSubject<Event, Never>()
        private let limits: Limits
        private let onFault: @MainActor (Fault) -> Void
        private var pending: [Event] = []
        private var head = 0
        private var isDelivering = false
        private(set) var terminalFault: Fault?

        init(limits: Limits = Limits(), onFault: @escaping @MainActor (Fault) -> Void) {
            self.limits = limits
            self.onFault = onFault
        }

        var publisher: AnyPublisher<Event, Never> {
            subject.eraseToAnyPublisher()
        }

        @discardableResult
        func send(_ event: Event) -> Admission {
            if let fault = terminalFault { return .fault(fault) }
            // The processed prefix is not live backlog. Overflow must be a
            // visible terminal fault, not an unreported silent drop.
            if pending.count - head >= limits.maxQueued {
                let fault = Fault.queuedLimit(limits.maxQueued)
                terminalFault = fault
                return .fault(fault)
            }
            pending.append(event)
            guard !isDelivering else { return .accepted }
            drain()
            return terminalFault.map { .fault($0) } ?? .accepted
        }

        private func drain() {
            precondition(!isDelivering)
            isDelivering = true
            var deliveries = 0
            // Always finish retiring accepted payloads, including those admitted
            // by finalizers while previous storage is being destroyed. A fault
            // disables deliveries in the inner guard, NOT cleanup of new pending.
            while true {
                while head < pending.count && terminalFault == nil {
                    if deliveries >= limits.maxDeliveriesPerDrain {
                        terminalFault = .deliveryLimit(limits.maxDeliveriesPerDrain)
                        break
                    }
                    let next = pending[head]
                    head += 1
                    deliveries += 1
                    subject.send(next)
                }
                // A fault may also arise INSIDE retireStorage() via a finalizer.
                // Keep iterating until no accepted payload remains, even then.
                retireStorage()
                if pending.isEmpty { break }
            }
            isDelivering = false
            if let fault = terminalFault { onFault(fault) }
        }

        private func retireStorage() {
            // Copy/move the old buffer into a LOCAL holder before resetting
            // active storage. Payload deinit may synchronously call send();
            // that callback appends only to the NEW pending array, not the
            // array being mutated/released below. Keep isDelivering true.
            var retired = pending
            pending = []
            head = 0
            retired.removeAll(keepingCapacity: false)
            // All deinit-enqueued events are inspected by the enclosing drain.
        }
    }

    enum CacheReason {
        case selection
        case shortcut
        case observation
    }

    struct Dependencies<Context, Source, Reason> {
        let readActual: () -> Source
        let rule: (Context) -> (inputSource: Source, reason: Reason)?
        let select: (Source, Context?, InputSourceSelectionOrigin) -> Bool
        let cache: (Context, Source, CacheReason) -> Void
        let noChanges: Reason
        let system: Reason
        let shortcut: Reason
        // The first context after an update can still own a pending shortcut.
        var continuesSelection: (Context, _ awaitingShortcut: Bool) -> Bool = { _, _ in false }
        // An in-flight selection requires reapplying the new context's choice,
        // even when TIS still reports that choice before the old request lands.
        var prepareForContextChange: () -> (pending: Bool, confirmedShortcut: Source?) = { (false, nil) }
        var isPanelFocused: (Context) -> Bool = { _ in false }
        var panelSelectionSources: (() -> PanelSources<Source>)? = nil
        var keyboardOwner: (Context?) -> KeyboardOwner<Context> = { _ in .current }
        var sameApplication: (Context, Context) -> Bool = { _, _ in false }
        var shortcutContextRevision: () -> UInt64 = { 0 }
        var isResolvingContext: (Context) -> Bool = { _ in false }
        var isPublishedContext: (Context) -> Bool = { _ in true }
        var noteEarlyShortcut: (Context) -> Void = { _ in }
        var pendingShortcut: () -> ShortcutAttempt<Source>? = { nil }
        var prepareForPanelHandback: () -> Void = {}
    }

    /// Precisely mirrors R3 equality: source identity always matters, even at nil context.
    static func same<Context, Source: Equatable, Reason>(
        _ lhs: Snapshot<Context, Source, Reason>,
        _ rhs: Snapshot<Context, Source, Reason>,
        sameContext: (Context, Context) -> Bool
    ) -> Bool {
        guard lhs.inputSource == rhs.inputSource else { return false }
        switch (lhs.appKind, rhs.appKind) {
        case (nil, nil): return true
        case let (.some(a), .some(b)): return sameContext(a, b)
        default: return false
        }
    }

    /// R3's *single* reducer. No test-side copy of app/shortcut/poll branches.
    /// Effects deliberately retain R3 order: optional select, cache, output.
    static func reduce<Context, Source: Equatable, Reason>(
        _ state: Snapshot<Context, Source, Reason>,
        _ action: Action<Context, Source>,
        deps: Dependencies<Context, Source, Reason>
    ) -> Snapshot<Context, Source, Reason> {
        func update(
            _ context: Context?, _ source: Source, _ reason: Reason, cacheAs: CacheReason = .selection
        ) -> Snapshot<Context, Source, Reason> {
            if let context { deps.cache(context, source, cacheAs) }
            return Snapshot(appKind: context, inputSource: source, inputSourceChangeReason: reason)
        }

        func resolveShortcut(
            _ attempt: ShortcutAttempt<Source>, for app: Context, actual: Source
        ) -> Snapshot<Context, Source, Reason>? {
            // A receive timeout can expose the old keyboard while the
            // request still has time to arrive. Its release reads TIS again.
            if let pending = deps.pendingShortcut(), pending.target == attempt.target,
               actual == attempt.target || pending.isRollback(actual) {
                return Snapshot(
                    appKind: app, inputSource: actual,
                    inputSourceChangeReason: actual == attempt.target ? deps.shortcut : deps.system,
                    awaitingShortcut: pending
                )
            }
            if actual == attempt.target {
                return update(app, actual, deps.shortcut, cacheAs: .shortcut)
            }
            if !attempt.isRollback(actual) {
                return update(app, actual, deps.system, cacheAs: .observation)
            }
            return nil
        }

        switch action {
        case .start:
            return state
        case let .appChanged(app):
            // A terminal probe can publish after the shortcut has already
            // been dispatched. A newer pane or terminal command can share
            // the same process, but must resolve its own keyboard.
            if var owner = state.shortcutOwner, deps.sameApplication(owner.context, app),
               owner.revision == deps.shortcutContextRevision(), deps.keyboardOwner(app).isCurrent {
                // The grace timer may publish the generic terminal before
                // the pane probe returns. Only the final context can cache it.
                if deps.isResolvingContext(app) {
                    owner.published = deps.isPublishedContext(app)
                    return Snapshot(
                        appKind: app, inputSource: state.inputSource,
                        inputSourceChangeReason: state.inputSourceChangeReason, shortcutOwner: owner
                    )
                }
                guard let attempt = owner.attempt else {
                    return update(app, state.inputSource, state.inputSourceChangeReason, cacheAs: .shortcut)
                }
                // A reply may have failed without a notification, or a timed
                // out request may have arrived since the last observation.
                if let settled = resolveShortcut(attempt, for: app, actual: deps.readActual()) { return settled }
                // Only the old keyboard is visible. Resolve the pane's rule.
            }
            if let panel = state.panelSelection {
                if !deps.isPanelFocused(panel.context) {
                    deps.prepareForPanelHandback()
                } else if !deps.keyboardOwner(app).isCurrent {
                    // A synchronous shortcut can finish before navigation
                    // sees its first notification. A return to the old layout
                    // after dismissal is then a new choice.
                    var latest = panel
                    let pending = deps.panelSelectionSources?() ?? PanelSources()
                    if !pending.values.isEmpty {
                        latest.previous = pending
                    } else if panel.previous.outcome == nil, deps.readActual() == panel.target {
                        latest.previous = PanelSources()
                    }
                    return Snapshot(
                        appKind: app, inputSource: state.inputSource, inputSourceChangeReason: deps.noChanges,
                        awaitingFocus: true, shortcutOwner: state.shortcutOwner, panelSelection: latest
                    )
                }
            }
            // A terminal can leave before its first report. Only the
            // published app may remember a confirmed shortcut on departure.
            if let owner = state.shortcutOwner, owner.published, owner.attempt == nil,
               let previous = state.appKind, deps.sameApplication(owner.context, previous),
               !deps.sameApplication(previous, app) {
                deps.cache(previous, state.inputSource, .shortcut)
            }
            if state.shortcutOwner == nil, deps.continuesSelection(app, state.awaitingShortcut != nil),
               deps.keyboardOwner(app).isCurrent {
                // A pane can resolve before the window check. Keep the attempt
                // until the shortcut lands, even across the second publication.
                guard let attempt = state.awaitingShortcut else {
                    // The provisional context (e.g. Safari's new tab) may have no cache key.
                    return update(app, state.inputSource, state.inputSourceChangeReason, cacheAs: .observation)
                }
                if let settled = resolveShortcut(attempt, for: app, actual: deps.readActual()) { return settled }
            }
            let (hasPendingSelection, confirmedShortcut) = deps.prepareForContextChange()
            if state.panelSelection == nil, let previous = state.appKind,
               let confirmedShortcut, confirmedShortcut != state.inputSource {
                deps.cache(previous, confirmedShortcut, .observation)
            }
            let rule = deps.rule(app)
            let actual = deps.readActual()
            let target = rule?.inputSource ?? actual
            let observedReason = actual == state.inputSource ? deps.noChanges : deps.system
            // The published app can change before keyboard focus catches up.
            // Retry on the first observation with focus, even for the same source.
            guard deps.keyboardOwner(app).isCurrent else {
                return Snapshot(appKind: app, inputSource: actual, inputSourceChangeReason: observedReason, awaitingFocus: true)
            }
            if hasPendingSelection || actual != target {
                guard deps.select(target, app, .automatic) else {
                    return Snapshot(
                        appKind: app, inputSource: actual, inputSourceChangeReason: observedReason,
                        awaitingFocus: !deps.keyboardOwner(app).isCurrent
                    )
                }
            }
            let reason = rule.map { actual == target ? deps.noChanges : $0.reason } ?? observedReason
            return update(app, target, reason)
        case let .inputSourceChanged(source):
            if let pending = state.awaitingShortcut, let app = state.appKind, deps.keyboardOwner(app).isCurrent {
                return resolveShortcut(pending, for: app, actual: source) ?? reduce(state, .appChanged(app), deps: deps)
            }
            var state = state
            if let owner = state.shortcutOwner {
                if let attempt = owner.attempt {
                    let pending = deps.pendingShortcut()
                    if (pending ?? attempt).isRollback(source), source != attempt.target {
                        // Keep the attempt until the pane resolves. Returning
                        // to the underlying app instead ends the panel choice.
                        // An active panel record also tracks calls that can
                        // arrive after dismissal. Let it handle the handback.
                        if state.panelSelection == nil, let app = state.appKind,
                           deps.keyboardOwner(app).isCurrent, !deps.sameApplication(owner.context, app) {
                            state.shortcutOwner = nil
                            if state.awaitingFocus { return reduce(state, .appChanged(app), deps: deps) }
                            return Snapshot(appKind: app, inputSource: source, inputSourceChangeReason: deps.system)
                        }
                    } else {
                        state.shortcutOwner?.attempt = pending
                    }
                }
                if let app = state.appKind, deps.sameApplication(owner.context, app),
                   deps.isResolvingContext(app), deps.keyboardOwner(app).isCurrent {
                    return Snapshot(
                        appKind: app, inputSource: source,
                        inputSourceChangeReason: source == state.inputSource ? state.inputSourceChangeReason : deps.system,
                        shortcutOwner: state.shortcutOwner
                    )
                }
            }
            if var panel = state.panelSelection {
                var focused = deps.isPanelFocused(panel.context)
                var owner = state.shortcutOwner
                if !focused, let app = state.appKind {
                    switch deps.keyboardOwner(app) {
                    case .current:
                        deps.prepareForPanelHandback()
                    case let .panel(next):
                        // Keep the old panel's outstanding deliveries when
                        // another panel takes over without an app change.
                        focused = true
                        owner = nil
                        panel.context = next
                    case .otherApp, .unavailable:
                        return state
                    }
                }
                // A receive timeout can report the previous layout and then
                // deliver the panel target before the next app is published.
                let outcome = panel.previous.outcome
                let physical = outcome?.manualReturnSample.flatMap { $0.target == source ? $0.actual : nil }
                let source = physical ?? source
                if let outcome, outcome.observedTarget, outcome.focusedWhenObserved == nil {
                    outcome.focusedWhenObserved = focused
                }
                let manual = outcome?.manual == source
                // The panel can disappear between a TIS observation and
                // the reply that identifies the observation as manual.
                if let observation = outcome?.afterCancellation?(source) {
                    // A dismissed panel can still have earlier TIS requests
                    // in flight. Only those deliveries belong to the panel.
                    let choice = manual
                        ? !(outcome?.focusedWhenObserved ?? focused)
                        : observation.manual && !focused && source != state.inputSource
                    outcome?.manual = nil
                    if state.awaitingFocus, !focused, !choice, let app = state.appKind {
                        return reduce(state, .appChanged(app), deps: deps)
                    }
                    if choice, let app = state.appKind { deps.cache(app, source, .observation) }
                    let latest = observation.pending ? panel : (panel.context, PanelSources<Source>(), source)
                    return Snapshot(
                        appKind: state.appKind, inputSource: source,
                        inputSourceChangeReason: source == state.inputSource && !choice ? state.inputSourceChangeReason : deps.system,
                        awaitingFocus: state.awaitingFocus && !choice,
                        shortcutOwner: focused ? owner : nil,
                        panelSelection: focused || observation.pending ? latest : nil
                    )
                }
                let belongsToSwitch = source == panel.target || panel.previous.values.contains(source)
                if focused || belongsToSwitch || source == state.inputSource {
                    // A delayed panel selection is not a new manual choice.
                    if state.awaitingFocus, !focused, let app = state.appKind {
                        return reduce(state, .appChanged(app), deps: deps)
                    }
                    // Once the panel has settled, a manual return to an earlier
                    // source after dismissal belongs to the underlying app.
                    let pending = deps.panelSelectionSources?() ?? PanelSources()
                    let settled = pending.values.isEmpty && source == panel.target
                    var latest = panel
                    if manual || !belongsToSwitch || settled {
                        latest = (panel.context, PanelSources(), source)
                    } else if !pending.values.isEmpty {
                        latest.previous = pending
                    }
                    return Snapshot(
                        appKind: state.appKind, inputSource: source,
                        inputSourceChangeReason: source == state.inputSource ? state.inputSourceChangeReason : deps.system,
                        awaitingFocus: state.awaitingFocus,
                        shortcutOwner: focused ? owner : nil,
                        panelSelection: focused || !pending.values.isEmpty ? latest : nil
                    )
                }
            }
            guard source != state.inputSource || state.shortcutOwner != nil || state.awaitingFocus else { return state }
            let focus = deps.keyboardOwner(state.appKind)
            switch focus {
            case .current:
                // A new manual choice wins even if the user returned to the
                // source seen before the panel opened.
                if state.awaitingFocus, let app = state.appKind, source == state.inputSource {
                    return reduce(state, .appChanged(app), deps: deps)
                }
                guard source != state.inputSource else {
                    var settled = state
                    settled.shortcutOwner = nil
                    return settled
                }
                return update(state.appKind, source, deps.system, cacheAs: .observation)
            case let .panel(owner), let .otherApp(owner):
                let retained = state.shortcutOwner.flatMap { deps.sameApplication($0.context, owner) ? $0 : nil }
                // An untracked panel may switch keyboards through the system
                // menu. Show the new keyboard without changing the app's cache.
                if case .otherApp = focus, retained == nil, !state.awaitingFocus {
                    if state.shortcutOwner == nil { return state }
                    var settled = state
                    settled.shortcutOwner = nil
                    return settled
                }
                return Snapshot(
                    appKind: state.appKind, inputSource: source,
                    inputSourceChangeReason: source == state.inputSource ? state.inputSourceChangeReason : deps.system,
                    awaitingFocus: state.awaitingFocus, shortcutOwner: retained
                )
            case .unavailable:
                return state
            }
        case let .terminalSelection(source):
            guard deps.keyboardOwner(state.appKind).isCurrent else { return state }
            if state.panelSelection != nil { deps.prepareForPanelHandback() }
            guard deps.select(source, state.appKind, .automatic) else { return state }
            return update(state.appKind, source, deps.shortcut)
        case let .switchInputSourceByShortcut(source, panel):
            // A terminal probe may delay publication of the actual owner.
            // A global shortcut still belongs to the app with keyboard focus.
            let unpublishedOwner: Context?
            let focus = deps.keyboardOwner(state.appKind)
            switch focus {
            case .current:
                unpublishedOwner = panel ?? state.panelSelection.flatMap {
                    deps.isPanelFocused($0.context) ? $0.context : nil
                } ?? state.appKind.flatMap { deps.isResolvingContext($0) ? $0 : nil }
            case let .panel(context), let .otherApp(context):
                unpublishedOwner = context
            case .unavailable:
                return state
            }
            if unpublishedOwner == nil, state.panelSelection != nil { deps.prepareForPanelHandback() }
            let revision = deps.shortcutContextRevision()
            guard deps.select(source, unpublishedOwner ?? state.appKind, .shortcut) else { return state }
            if let unpublishedOwner {
                deps.noteEarlyShortcut(unpublishedOwner)
                // A panel handoff can leave the previous program published
                // under the same PID while the terminal probe is running.
                let published = focus.isCurrent && panel == nil
                    && deps.isResolvingContext(unpublishedOwner) && deps.isPublishedContext(unpublishedOwner)
                // A bounce may still be pending outside the private queue.
                // Once both are settled, a return to the prior layout is manual.
                let attempt = deps.pendingShortcut()
                var previous = deps.panelSelectionSources?() ?? PanelSources()
                if previous.values.isEmpty, !state.awaitingFocus, attempt != nil || deps.panelSelectionSources == nil {
                    previous.values = [state.inputSource]
                }
                return Snapshot(
                    appKind: state.appKind, inputSource: source, inputSourceChangeReason: deps.shortcut,
                    awaitingFocus: state.awaitingFocus, shortcutOwner: (unpublishedOwner, revision, attempt, published),
                    panelSelection: (unpublishedOwner, previous, source)
                )
            }
            // A browser can still be waiting for its first page. Only a
            // confirmed choice belongs in that page's keyboard cache.
            if let app = state.appKind, let attempt = deps.pendingShortcut(), deps.continuesSelection(app, true) {
                return Snapshot(appKind: app, inputSource: source, inputSourceChangeReason: deps.shortcut, awaitingShortcut: attempt)
            }
            return update(state.appKind, source, deps.shortcut, cacheAs: .shortcut)
        }
    }

    /// Actual Combine .scan -> final .removeDuplicates pipeline used by both clients.
    /// Dependencies are acquired PER ACTION through a weak-owner provider: when the
    /// owner is gone, R3's original scan returns its accumulator without effects.
    /// Contract: deliver all actions/tokens serially on MainActor. The actor on this
    /// factory does not itself reschedule asynchronous Combine publisher deliveries.
    /// Non-reentrant delivery is an R3 precondition; hostile feedback has its own test.
    static func states<Context, Source: Equatable, Reason>(
        actions: AnyPublisher<Action<Context, Source>, Never>,
        initial: Snapshot<Context, Source, Reason>,
        dependencies: @escaping () -> Dependencies<Context, Source, Reason>?,
        sameContext: @escaping (Context, Context) -> Bool
    ) -> AnyPublisher<Snapshot<Context, Source, Reason>, Never> {
        actions
            .scan(initial) { current, action in
                guard let deps = dependencies() else { return current }
                return reduce(current, action, deps: deps)
            }
            .removeDuplicates { previous, current in
                // Handing the same layout back from a panel also ends shortcut ownership.
                if previous.shortcutOwner != nil && current.shortcutOwner == nil { return false }
                return same(previous, current, sameContext: sameContext)
            }
            .eraseToAnyPublisher()
    }

    /// Every delivered token reads the source AT DELIVERY TIME. No pre-reducer dedup.
    static func observations<Source>(
        tokens: AnyPublisher<Void, Never>,
        readActual: @escaping () -> Source,
        observed: @escaping (Source) -> Void
    ) -> AnyPublisher<Source, Never> {
        tokens.map { _ in readActual() }
            .handleEvents(receiveOutput: observed)
            .eraseToAnyPublisher()
    }

    /// The heartbeat subscription is independent of select requests. Its owner
    /// MUST hold the returned cancellable; cancellation is handled by its deinit.
    static func connectHeartbeat(
        tokens: AnyPublisher<Void, Never>,
        deliver: @escaping () -> Void
    ) -> AnyCancellable {
        tokens.sink { _ in deliver() }
    }
}
