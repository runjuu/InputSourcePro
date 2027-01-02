import AppKit
import Carbon
import Combine
import CoreGraphics

@MainActor
enum InputSourceSwitcher {
    struct DelayedSelection<Source> {
        enum Delivery: Equatable { case tis, direct, directOrFallback(directDeadline: TimeInterval), restoration }

        let target: Source
        let pid: pid_t
        var deadline: TimeInterval
        var repeatsBaseline = false
        var delivery: Delivery = .tis

        // Direct activations still belong to their original process.
        // Only calls preserved for restoration can follow a focus change.
        func affects(_ process: pid_t?) -> Bool { delivery == .restoration || pid == process }

        // A later TIS delivery settles the fallback. Only the direct call
        // can still arrive, and only until its original deadline.
        var pendingAfterTIS: Self? {
            switch delivery {
            case .tis: return nil
            case .direct, .restoration: return self
            case let .directOrFallback(directDeadline):
                var direct = self
                direct.delivery = .direct
                direct.deadline = directDeadline
                return direct
            }
        }

        static func retire(_ selections: inout [Self], at index: Int) where Source: Equatable {
            // A direct call and its TIS fallback can land in either order.
            // The first transition cannot identify which call is still due.
            let delivered = selections[index]
            let next = index + 1
            if next < selections.count, selections[next].target == delivered.target,
               selections[next].pid == delivered.pid, selections[next].deadline <= delivered.deadline {
                let originalDeadline = selections[next].deadline
                selections[next].deadline = delivered.deadline
                if delivered.delivery == .tis, selections[next].delivery == .direct {
                    // Only the second delivery proves TIS has run. Until then
                    // the first one cannot retire any older TIS selections.
                    selections[next].delivery = .directOrFallback(directDeadline: originalDeadline)
                    selections.remove(at: index)
                    return
                }
            }
            switch delivered.delivery {
            case .direct, .restoration:
                selections.remove(at: index)
            case .tis, .directOrFallback:
                let pending = selections.prefix(index).compactMap(\.pendingAfterTIS)
                selections.replaceSubrange(...index, with: pending)
            }
        }

        // A handoff reads TIS again. A second read of the same source is
        // not evidence for a later occurrence of it in the group.
        static func carry(_ selections: [Self], observed: Source?) -> [Self] where Source: Equatable {
            guard let observed else { return selections }
            return selections.map { selection in
                var next = selection
                next.repeatsBaseline = selection.target == observed
                return next
            }
        }

        // Between requests there is no active baseline. Count only a
        // transition, then carry this reading into the next observation.
        @discardableResult
        static func observe(_ source: Source, in selections: inout [Self]) -> Bool where Source: Equatable {
            let index = selections.firstIndex { $0.target == source && !$0.repeatsBaseline }
            if let index { retire(&selections, at: index) }
            selections = carry(selections, observed: source)
            return index != nil
        }
    }

    struct PrivateSelectionQueue<Source: Equatable> {
        private struct Activation {
            let request: PrivateInputSourceSelector.Request
            let target: Source
            let origin: InputSourceSelectionOrigin
            var baseline: Source
            var observed: Source
            var isCurrent = true
            var returningFromPanel = false
            var observedEarlier = false
            var observedTarget = false
        }

        // The panel snapshot can outlive a request. A queued shortcut may
        // start and finish before the next notification reaches the reducer.
        private let panelOutcome = SourceReconciliationCore.SelectionOutcome<Source>()
        private var selectionPID: pid_t?
        private var active: Activation?
        private var pending: (
            attempt: SourceReconciliationCore.ShortcutAttempt<Source>?,
            target: Source, previous: Source, origin: InputSourceSelectionOrigin,
            recheck: (() -> Source)?, protect: ((Source) -> Void)?,
            isStillFocused: () -> Bool, select: () -> Void
        )?
        private var unconfirmed: (baseline: Source, target: Source, origin: InputSourceSelectionOrigin)?
        private var fallback: (id: UUID, target: Source, baseline: Source, pid: pid_t, deadline: TimeInterval)?
        private var earlierSelections: [DelayedSelection<Source>] = []

        // Only a dispatched TIS call can arrive after replacement. A
        // confirmed direct choice or a manual choice may need a retry
        // timer while an older call is outstanding.
        enum Tracking {
            case dispatched
            case confirmed
            case manual
        }

        private var fallbackDispatched = false

        var delayedSelections: [DelayedSelection<Source>] {
            var selections = earlierSelections
            if let fallback, fallbackDispatched {
                selections.append(DelayedSelection(target: fallback.target, pid: fallback.pid, deadline: fallback.deadline))
            }
            return DelayedSelection.carry(selections, observed: active?.observed ?? fallback?.baseline)
        }

        mutating func carryBounce(_ bounce: TemporarySelection<Source>) {
            // Cancelling the work item cannot recall the two accepted TIS calls.
            if bounce.isPending { earlierSelections = bounce.delayedSelections }
        }

        mutating func protectManualBounceChoice(
            _ bounce: inout TemporarySelection<Source>, current: Source, pid: pid_t
        ) -> UUID? {
            guard bounce.isManualChoice(current, in: pid) else { return nil }
            // The old TIS calls can still arrive after a manual choice ends
            // the bounce. Keep their original deadlines and protect that choice.
            carryBounce(bounce)
            guard isWaitingForEarlierSelection(otherThan: current, pid: pid) else { return nil }
            // The temporary layout can land before the older group request.
            // Neither delivery confirms that the other one has completed.
            preserveOutstandingSelections()
            bounce.cancel()
            return waitForFallback(
                target: current, baseline: current, pid: pid,
                deadline: ProcessInfo.processInfo.systemUptime + PrivateInputSourceSelector.deliveryTimeout,
                tracking: .manual
            )
        }

        mutating func finishBounce(_ bounce: inout TemporarySelection<Source>, id: UUID, current: Source) -> Bool {
            let previous = bounce
            guard bounce.finishReturn(id, current: current) else { return false }
            carryBounce(previous)
            return true
        }
        private let observations = PassthroughSubject<Void, Never>()

        var panelSelectionSources: SourceReconciliationCore.PanelSources<Source> {
            var sources = delayedSelections.filter { $0.deadline > ProcessInfo.processInfo.systemUptime }.map(\.target)
            if let active {
                sources.append(active.baseline)
                sources.append(active.target)
            } else if let fallback {
                sources.append(fallback.baseline)
            }
            let outcome = active != nil || fallback != nil ? panelOutcome : nil
            return SourceReconciliationCore.PanelSources(values: sources, outcome: outcome)
        }

        private var pendingRestorations: [DelayedSelection<Source>] {
            let now = ProcessInfo.processInfo.systemUptime
            return earlierSelections.filter { $0.delivery == .restoration && now < $0.deadline }
        }

        var hasPendingRestoration: Bool { !pendingRestorations.isEmpty }
        var fallbackID: UUID? { fallback?.id }
        private var returningToCurrent = false
        private var manualReturn = false
        var hasManualReturn: Bool { manualReturn && returningToCurrent && fallback != nil }
        var needsDeliveryTracking: Bool { hasManualReturn || !delayedSelections.isEmpty }

        // TIS can report B after A → B → C has already been requested. Only
        // carry forward accepted targets for this PID until their own deadlines.
        private mutating func rememberEarlierSelection(baseline: Source, pid: pid_t) {
            let now = ProcessInfo.processInfo.systemUptime
            earlierSelections = delayedSelections.filter { $0.affects(pid) && $0.deadline > now }
            // A panel delivery can first appear in the new process's baseline.
            DelayedSelection.observe(baseline, in: &earlierSelections)
        }

        private mutating func retire(through actual: Source) {
            // A group can wrap more than once before notifications arrive.
            // Consume one occurrence and any earlier coalesced selections.
            if let index = earlierSelections.firstIndex(where: { $0.target == actual }) {
                DelayedSelection.retire(&earlierSelections, at: index)
            }
        }

        private func isEarlierSelection(_ actual: Source, pid: pid_t, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
            earlierSelections.contains { $0.target == actual && $0.affects(pid) && now < $0.deadline }
        }

        private func pendingDirectIndex(_ target: Source, pid: pid_t, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int? {
            earlierSelections.lastIndex { $0.delivery == .direct && $0.target == target && $0.pid == pid && now < $0.deadline }
        }

        func shouldWaitForTIS(target: Source, baseline: Source, current: Source, pid: pid_t) -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            let prior = fallback.flatMap { fallbackDispatched && $0.pid == pid && $0.deadline > now ? $0.target : nil }
            if current != target {
                return current == baseline || current == prior || isEarlierSelection(current, pid: pid, now: now)
            }
            // A dispatched return can land even after a new keyboard
            // appeared inside the selection call. A retry timer cannot.
            if let prior, prior != target { return true }
            // A synchronous TIS fallback establishes a new baseline. Its
            // notification cannot also confirm the independent direct call.
            if baseline != target, pendingDirectIndex(target, pid: pid, now: now) != nil { return true }
            return isWaitingForEarlierSelection(otherThan: target, pid: pid)
        }

        private func isWaitingForEarlierSelection(otherThan target: Source, pid: pid_t) -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            return earlierSelections.contains { $0.target != target && $0.affects(pid) && now < $0.deadline }
        }

        func canRetryWindowSelection(
            _ id: UUID?, original: Source, current: Source, now: TimeInterval = ProcessInfo.processInfo.systemUptime
        ) -> Bool {
            guard let id else { return current == original }
            guard let fallback, fallback.id == id, now < fallback.deadline, current != fallback.target else { return false }
            // An earlier call can land inside TIS, during the focus change,
            // or just before this read. Leave unrelated manual choices alone.
            return current == fallback.baseline || isEarlierSelection(current, pid: fallback.pid, now: now)
        }

        func needsReturn(_ id: UUID, current: Source, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
            guard returningToCurrent, let fallback, fallback.id == id, current != fallback.target else { return false }
            // Only an earlier switch seen within its own lifetime can become the
            // new baseline. An unobserved, expired target may be a manual choice.
            return current == fallback.baseline || isEarlierSelection(current, pid: fallback.pid, now: now)
        }

        // A successful TIS call can return before the selected mode becomes
        // current. Count it for the next press only while this app owns focus.
        mutating func waitForFallback(
            target: Source, baseline: Source, current: Source? = nil, pid: pid_t, deadline: TimeInterval,
            tracking: Tracking = .dispatched
        ) -> UUID {
            if tracking != .manual {
                panelOutcome.reset()
                selectionPID = pid
            }
            rememberEarlierSelection(baseline: baseline, pid: pid)
            // Preserve the pre-call source when deciding whether the selection
            // was a no-op. A previous TIS request can land inside the call.
            let observed = current ?? baseline
            // A restored manual source can be visible only between reads.
            // A late, recognized selection must still trigger its return.
            returningToCurrent = (tracking == .manual || baseline == target || observed == target)
                && !earlierSelections.isEmpty
            // Count a transition against the oldest matching call, just as
            // we do when the notification arrives after this selection.
            let matchedEarlier = observed == target && isEarlierSelection(target, pid: pid)
            fallbackDispatched = tracking == .dispatched && (observed != target || target == baseline || matchedEarlier)
            if tracking == .dispatched, baseline != target, let direct = pendingDirectIndex(target, pid: pid) {
                // Keep the pair together until its first physical transition.
                // Either call could have produced it, even inside TIS selection.
                let tis = DelayedSelection(target: target, pid: pid, deadline: deadline)
                earlierSelections.insert(tis, at: direct)
                fallbackDispatched = false
            }
            if observed != baseline { retire(through: observed) }
            manualReturn = tracking == .manual
            let id = UUID()
            fallback = (id, target, observed, pid, deadline)
            return id
        }

        mutating func finishFallback(_ id: UUID) -> Bool {
            guard fallback?.id == id else { return false }
            fallback = nil
            earlierSelections = pendingRestorations
            return true
        }

        func reconcile() { observations.send() }

        func reconcileAfterDeferredSelection(
            accepted: Bool, origin: InputSourceSelectionOrigin, temporarySelectionPending: Bool
        ) {
            // The reducer already took its panel snapshot when the shortcut
            // was pressed. Refresh it before TIS can coalesce this selection
            // with the user's next choice. Pending requests report separately.
            if !accepted || (origin == .shortcut && !isBusy && fallback == nil && !temporarySelectionPending) {
                reconcile()
            }
        }

        var reconciliationRequested: AnyPublisher<Void, Never> { observations.eraseToAnyPublisher() }

        var isBusy: Bool { active != nil }

        var pendingShortcut: SourceReconciliationCore.ShortcutAttempt<Source>? {
            if let pending { return pending.attempt }
            if let fallback, fallback.target != fallback.baseline {
                return .init(target: fallback.target, baseline: fallback.baseline)
            }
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
            var protectedReturn: (source: Source, pid: pid_t)?
            var needsReapplication: Bool { hasSupersededSelection || awaitingDelivery }

            func needsReapplication(of source: Source, in pid: pid_t) -> Bool {
                if protectedReturn?.pid == pid, protectedReturn?.source == source { return false }
                return needsReapplication
            }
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
                awaitingDelivery: (isBusy && unconfirmed != nil) || hasPendingRestoration ||
                    (fallback != nil && returningToCurrent),
                protectedReturn: fallback.flatMap {
                    guard returningToCurrent, $0.target == $0.baseline,
                          ProcessInfo.processInfo.systemUptime < $0.deadline else { return nil }
                    return ($0.target, $0.pid)
                }
            )
        }

        mutating func begin(
            _ request: PrivateInputSourceSelector.Request,
            target: Source,
            current: Source,
            origin: InputSourceSelectionOrigin
        ) {
            precondition(!isBusy)
            panelOutcome.reset()
            selectionPID = request.pid
            rememberEarlierSelection(baseline: current, pid: request.pid)
            fallback = nil
            unconfirmed = nil
            active = Activation(request: request, target: target, origin: origin, baseline: current, observed: current)
        }

        mutating func enqueue(
            target: Source, current: Source, origin: InputSourceSelectionOrigin = .automatic,
            recheck: (() -> Source)? = nil, protect: ((Source) -> Void)? = nil,
            isStillFocused: @escaping () -> Bool = { true },
            select: @escaping () -> Void
        ) {
            precondition(isBusy)
            pending = (
                origin == .shortcut ? SourceReconciliationCore.ShortcutAttempt(target: target, baseline: current) : nil,
                target, current, origin, recheck, protect, isStillFocused, select
            )
            if origin == .shortcut {
                panelOutcome.manual = nil
                panelOutcome.afterCancellation = nil
            }
            // TIS may have changed since the cancellation read. A target
            // first observed here is just as real as a notification.
            if let active, current == active.target || isEarlierSelection(current, pid: active.request.pid) {
                _ = isUnexpectedSource(current)
            } else {
                active?.observed = current
            }
        }

        mutating func discardPending(current: Source? = nil, keepFallback: Bool = false, replacing: Bool = false) {
            // A rejected pane command cannot replace an accepted TIS
            // selection. Keep tracking it until delivery or a successful switch.
            let keepSelection = replacing && fallback != nil
            if !(keepFallback || keepSelection) || (fallback == nil && !isBusy) {
                if replacing {
                    earlierSelections = delayedSelections
                } else if !isBusy {
                    earlierSelections = pendingRestorations
                }
                fallback = nil
            }
            unconfirmed = nil
            if let current { _ = isUnexpectedSource(current) }
            pending = nil
            active?.isCurrent = false
        }

        mutating func prepareForContextChange(
            current: @autoclosure () -> Source, focusedPID: pid_t? = nil
        ) -> (pending: Bool, confirmedShortcut: Source?) {
            let shortcut = status.unconfirmedShortcut
            let now = ProcessInfo.processInfo.systemUptime
            var live = delayedSelections.filter { $0.affects(focusedPID) && $0.deadline > now }
            // A new terminal writer republishes its pane before attempting
            // the command. Keep the manual return until that command succeeds.
            let keepManual = hasManualReturn && fallback?.pid == focusedPID && (fallback?.deadline ?? 0) > now
            let actual = isBusy || shortcut != nil || !live.isEmpty || keepManual ? current() : nil
            // A second pane or tab can already show the desired layout.
            // The previous call can still land after we retire its timer.
            if let actual { DelayedSelection.observe(actual, in: &live) }
            discardPending(current: actual, keepFallback: keepManual)
            if !isBusy { earlierSelections = live }
            let returnPending = hasManualReturn && fallback?.target != actual
            return (isBusy || returnPending || !live.isEmpty, actual == shortcut ? shortcut : nil)
        }

        // A receive timeout concerns the reply. A target we saw during
        // dispatch can already have been displaced by an older selection.
        private func displacedTarget(_ current: Source) -> Bool {
            guard let active, active.isCurrent, pending == nil, active.observedTarget,
                  current != active.target else { return false }
            return (active.observedEarlier && current == active.observed) || isEarlierSelection(current, pid: active.request.pid)
        }

        mutating func finish(
            _ request: PrivateInputSourceSelector.Request,
            current: Source,
            result: Result<Void, PrivateInputSourceSelector.Failure>?,
            trackReturn: (() -> Void)? = nil,
            protect: ((Source) -> Void)? = nil,
            waitForDelivery: @escaping () -> Void,
            fallback: @escaping (String) -> Void
        ) -> (() -> Void)? {
            guard let active, active.request === request else { return nil }
            var action: (() -> Void)?
            if active.isCurrent, pending == nil, let result {
                let confirmed = current == active.target || displacedTarget(current)
                if case let .failure(error) = result, !error.isReceiveTimeout || !confirmed {
                    if error.isReceiveTimeout, current == active.baseline || isEarlierSelection(current, pid: request.pid) {
                        _ = isUnexpectedSource(current)
                        unconfirmed = (current, active.target, active.origin)
                        return { [observations] in
                            waitForDelivery()
                            if active.origin == .shortcut { observations.send() }
                        }
                    }
                    if error.allowsTISFallback {
                        action = { fallback("direct activation failed fallback") }
                    }
                } else if current != active.target {
                    action = { fallback("direct activation source mismatch fallback") }
                } else {
                    // A physical match confirms delivery even when the reply
                    // timed out. An earlier selection can still arrive afterward.
                    if active.origin == .shortcut {
                        // A notification can arrive before the reply. Publish the
                        // confirmed source after the queue has released the request.
                        action = { [observations] in observations.send() }
                    }
                    if let trackReturn, isWaitingForEarlierSelection(otherThan: current, pid: request.pid) {
                        let confirm = action
                        action = {
                            trackReturn()
                            confirm?()
                        }
                    }
                }
            }
            return release(request, current: current, protect: protect, fallback: action)
        }

        mutating func finishDeliveryWait(
            _ request: PrivateInputSourceSelector.Request, current: Source, focusedPID: @autoclosure () -> pid_t?,
            restore: @escaping () -> Void
        ) -> (() -> Void)? {
            let shouldRestore = displacedTarget(current) && focusedPID() == request.pid
            return release(request, current: current, fallback: shouldRestore ? restore : nil)
        }

        mutating func release(
            _ request: PrivateInputSourceSelector.Request,
            current: Source,
            protect: ((Source) -> Void)? = nil,
            fallback: (() -> Void)? = nil
        ) -> (() -> Void)? {
            guard active?.request === request else { return nil }
            // Dismissal during port lookup can cancel this shortcut while
            // an earlier accepted selection is still on its way.
            let dismissed = pending == nil && fallback == nil && active?.origin == .shortcut
            var carryDeliveries = pending != nil || fallback != nil || dismissed
            defer {
                // Carry the last physical reading into a queued request or
                // fallback before releasing the activation that recorded it.
                earlierSelections = carryDeliveries ? delayedSelections : pendingRestorations
                active = nil
                pending = nil
            }
            // Notifications may lag behind the reply. A newer actual source
            // supersedes both the queued selection and the original fallback.
            let confirmed = unconfirmed?.target == current
            let unexpected = isUnexpectedSource(current)
            // The first call can land after a group wraps back to the same target.
            // One transition can confirm only one of those two direct calls.
            if let active, !active.observedTarget,
               active.target == current ? active.observedEarlier : (carryDeliveries || unexpected),
               request.dispatchStatus == .delivered, request.deadline > ProcessInfo.processInfo.systemUptime {
                carryDeliveries = true
                // A direct request can arrive after its TIS fallback or replacement.
                // Keep it independent until its own deadline or first delivery.
                earlierSelections.append(DelayedSelection(
                    target: active.target, pid: request.pid, deadline: request.deadline, delivery: .direct
                ))
            }
            if unexpected || pending?.protect != nil || active?.returningFromPanel == true { preserveOutstandingSelections() }
            if unexpected {
                // The reply can be the first observation of a manual switch.
                // Protect that source before publishing the cancellation.
                let reconcile = reconcileCancellation(current)
                if hasPendingRestoration, let protect {
                    return {
                        protect(current)
                        reconcile()
                    }
                }
                return active?.origin == .shortcut ? reconcile : nil
            }
            if dismissed, request.dispatchStatus == .delivered {
                return reconcileCancellation(current)
            }
            if let active, active.origin == .shortcut, pending == nil, fallback == nil,
               request.finishedWithoutDelivery {
                // Dismissal during port lookup can cancel the only press.
                // Stop displaying it before the app's first manual choice.
                if !isEarlierSelection(active.target, pid: request.pid),
                   current != active.target || (panelOutcome.observedTarget && !active.observedEarlier) {
                    panelOutcome.manual = active.target
                }
                return reconcileCancellation(current)
            }
            if let pending, current == active?.target, current != pending.previous,
               request.finishedWithoutDelivery, active?.observedEarlier != true {
                panelOutcome.manual = current
                // A rejected or unsent request cannot have caused this change.
                // Honor it even when TIS already announced it during the send.
                return reconcileCancellation(current)
            }
            if let pending {
                pending.attempt?.baseline = current
                let restoring = panelOutcome.afterCancellation != nil
                if restoring {
                    // The restoration can itself be delayed. Start at the
                    // physical source and sample again after dispatch.
                    panelOutcome.afterCancellation = panelDeliveries(after: current)
                }
                let cancelled = reconcileCancellation(current)
                let delayed = delayedSelections
                return { [observations] in
                    guard pending.isStillFocused() else { return cancelled() }
                    // A keyboard chosen after the reply supersedes the queued
                    // restoration. Sample again before issuing the TIS call.
                    if let recheck = pending.recheck {
                        let actual = recheck()
                        let now = ProcessInfo.processInfo.systemUptime
                        let delivered = delayed.contains { $0.target == actual && now < $0.deadline }
                        guard pending.isStillFocused() else { return cancelled() }
                        guard actual != pending.target, actual == current || delivered else {
                            // A reply can precede the final keyboard change.
                            // Keep the user's choice even if no restore is needed yet.
                            if delayed.contains(where: { $0.target != actual && now < $0.deadline }) {
                                pending.protect?(actual)
                            }
                            observations.send()
                            return
                        }
                    }
                    pending.select()
                    if restoring { observations.send() }
                }
            }
            if confirmed { return { [observations] in observations.send() } }
            return active?.isCurrent == true ? fallback : nil
        }

        private func reconcileCancellation(_ current: Source) -> () -> Void {
            let deliveries = panelDeliveries(after: current)
            return { [observations, panelOutcome] in
                panelOutcome.afterCancellation = deliveries
                observations.send()
            }
        }

        // A different outstanding call can still arrive after the manual
        // source has been restored. Use the final pre-dispatch reading.
        func restorationBaseline(for target: Source, pid: pid_t) -> Source? {
            isWaitingForEarlierSelection(otherThan: target, pid: pid) ? lastPhysicalSource : nil
        }

        // A successful TIS restoration can land after the panel closes.
        // Only the first matching delivery belongs to the restoration.
        mutating func trackRestoration(_ target: Source, pid: pid_t) {
            let deadline = ProcessInfo.processInfo.systemUptime + PrivateInputSourceSelector.deliveryTimeout
            earlierSelections.append(DelayedSelection(target: target, pid: pid, deadline: deadline, delivery: .restoration))
            guard let observe = panelOutcome.afterCancellation else { return }
            var waiting = true
            panelOutcome.afterCancellation = { source in
                let result = observe(source)
                guard waiting, ProcessInfo.processInfo.systemUptime < deadline else { return result }
                if source == target {
                    waiting = false
                    return (false, result.pending)
                }
                return (result.manual, true)
            }
        }

        private func panelDeliveries(
            after current: Source, awaitingReply: Bool = false
        ) -> (Source) -> (manual: Bool, pending: Bool) {
            let pid = active?.request.pid ?? fallback?.pid
            var remaining = delayedSelections.filter { $0.affects(pid) }
            var last = current
            return { source in
                let now = ProcessInfo.processInfo.systemUptime
                remaining.removeAll { $0.deadline <= now }
                let pending = awaitingReply || !remaining.isEmpty
                guard source != last else { return (false, pending) }
                last = source
                if let index = remaining.firstIndex(where: { $0.target == source }) {
                    DelayedSelection.retire(&remaining, at: index)
                    return (false, awaitingReply || !remaining.isEmpty)
                }
                return (true, pending)
            }
        }

        // A panel's accepted TIS calls can still arrive in the app that
        // regains focus. Let its rule account for them across the PID change.
        mutating func prepareForPanelHandback() {
            active?.returningFromPanel = true
            preserveOutstandingSelections()
        }

        // After a manual choice, any of the accepted calls can still
        // arrive. Keep each until its own deadline or first delivery.
        private mutating func preserveOutstandingSelections() {
            let now = ProcessInfo.processInfo.systemUptime
            earlierSelections = delayedSelections.compactMap { selection in
                guard selection.deadline > now else { return nil }
                var waiting = selection
                waiting.delivery = .restoration
                return waiting
            }
            fallbackDispatched = false
        }

        // The last recheck runs after release. Consume the delivery in both
        // the queue and the panel snapshot before restoring the manual source.
        mutating func recheckBeforeRestoration(_ actual: Source) -> Source {
            if DelayedSelection.observe(actual, in: &earlierSelections) {
                _ = panelOutcome.afterCancellation?(actual)
            }
            lastPhysicalSource = actual
            return actual
        }

        private var lastPhysicalSource: Source?

        func isManualChangeDuringRestoration(_ actual: Source) -> Bool {
            guard active == nil, actual != fallback?.target,
                  actual != (fallback?.baseline ?? lastPhysicalSource) else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            let pending = delayedSelections.filter { now < $0.deadline }
            return !pending.isEmpty && !pending.contains { $0.target == actual }
        }

        mutating func isUnexpectedSource(
            _ actual: Source, now: TimeInterval = ProcessInfo.processInfo.systemUptime
        ) -> Bool {
            lastPhysicalSource = actual
            // Retire the first live occurrence when a group has wrapped.
            earlierSelections.removeAll { $0.deadline <= now }
            if active == nil, fallback == nil, !earlierSelections.isEmpty {
                DelayedSelection.observe(actual, in: &earlierSelections)
            }
            if let pid = active?.request.pid ?? fallback?.pid, isEarlierSelection(actual, pid: pid, now: now) {
                // A delayed bounce can request the original layout a second time.
                // Seeing it before any transition does not settle that request.
                if actual != (active?.observed ?? fallback?.baseline) {
                    retire(through: actual)
                }
                if actual == fallback?.target, !earlierSelections.isEmpty { returningToCurrent = true }
                fallback?.baseline = actual
                active?.observed = actual
                active?.observedEarlier = true
                active?.baseline = actual
                return false
            }
            if let fallback, actual != fallback.baseline {
                if actual == fallback.target {
                    // A delivered TIS call can settle earlier TIS selections.
                    // A previously confirmed target reappearing settles none.
                    if fallbackDispatched { earlierSelections = earlierSelections.compactMap(\.pendingAfterTIS) }
                    if earlierSelections.contains(where: { now < $0.deadline }) {
                        returningToCurrent = true
                        fallbackDispatched = false
                        self.fallback?.baseline = actual
                        return false
                    }
                } else {
                    // A different physical choice retires the timer, but the
                    // system may still publish the panel's accepted TIS call.
                    panelOutcome.manual = actual
                    panelOutcome.focusedWhenObserved = nil
                    // A later return to the old baseline is now a real transition.
                    self.fallback?.baseline = actual
                    preserveOutstandingSelections()
                    panelOutcome.afterCancellation = panelDeliveries(after: actual)
                }
                _ = finishFallback(fallback.id)
            }
            if let unconfirmed, actual != unconfirmed.baseline { self.unconfirmed = nil }
            guard let active else { return false }
            if actual != active.observed {
                self.active?.observedEarlier = false
                if actual == active.target, active.request.dispatchStatus != .idle {
                    self.active?.observedTarget = true
                }
                panelOutcome.observedTarget = actual == active.target
                // A queued restoration checks the app's focus. Leave the
                // panel focus check to the reducer in that case.
                panelOutcome.focusedWhenObserved = actual == active.target && pending?.origin == .shortcut
                    ? pending?.isStillFocused() : nil
            }
            self.active?.observed = actual
            // The in-flight request can only produce its target. A different
            // transition, including back to the original source, is newer intent.
            let unexpected = actual != active.observed && actual != active.target
            if unexpected, active.origin == .shortcut {
                // A physical change can match the queued, unsent choice.
                // Attribute it when observed, even if the reply comes later.
                panelOutcome.manual = actual
                panelOutcome.afterCancellation = panelDeliveries(after: actual, awaitingReply: true)
            }
            if unexpected || (active.isCurrent && actual == active.target) {
                self.active?.baseline = actual
            }
            return unexpected
        }

        func sourceForReconciliation(_ actual: Source) -> Source {
            panelOutcome.manualReturnSample = nil
            guard let active else {
                if let fallback, actual == fallback.baseline,
                   ProcessInfo.processInfo.systemUptime < fallback.deadline {
                    if manualReturn, fallback.pid == selectionPID {
                        panelOutcome.manualReturnSample = (fallback.target, actual)
                    }
                    return fallback.target
                }
                return actual
            }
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
        mutating func sourceForNextPress(
            _ actual: Source, expectedPID: pid_t? = nil, focusedPID: pid_t? = nil,
            now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
            protectManual: (UUID, Source, pid_t) -> Void = { _, _, _ in },
            isLive: (PrivateInputSourceSelector.Request) -> Bool
        ) -> Source? {
            // A new app can hold key focus before its first terminal probe
            // publishes the new context. Never cache that press for the old app.
            if let expectedPID, let focusedPID, expectedPID != focusedPID { return nil }
            let time = now()
            // This may be the only observation before dispatch reads a different
            // keyboard. Count it without starting or cancelling a direct request.
            guard let active else {
                guard let focusedPID else { return actual }
                let previous = fallback
                if let previous {
                    guard time < previous.deadline else { return actual }
                    if actual == previous.baseline { return previous.pid == focusedPID ? previous.target : actual }
                } else if !earlierSelections.contains(where: { $0.affects(focusedPID) && time < $0.deadline }) {
                    return actual
                }
                let earlier = isEarlierSelection(actual, pid: focusedPID, now: time)
                let manual = isManualChangeDuringRestoration(actual)
                _ = isUnexpectedSource(actual, now: time)
                if manual {
                    // The next press can fail before this choice's notification.
                    // Remember who held focus when the keyboard was sampled.
                    if let panelPID = selectionPID {
                        panelOutcome.manual = actual
                        panelOutcome.focusedWhenObserved = panelPID == focusedPID
                    }
                    let id = waitForFallback(
                        target: actual, baseline: actual, pid: focusedPID,
                        deadline: time + PrivateInputSourceSelector.deliveryTimeout, tracking: .manual
                    )
                    protectManual(id, actual, focusedPID)
                }
                // A press in another process can observe a panel delivery,
                // but only the owner rotates from its outstanding target.
                if let previous, previous.pid == focusedPID, earlier { return previous.target }
                return actual
            }
            let earlier = isEarlierSelection(actual, pid: active.request.pid, now: time)
            // A physical delivery can be visible only to the app regaining
            // focus. Rotation still uses the request's own focus check below.
            if focusedPID != nil, earlier || actual == active.target {
                _ = isUnexpectedSource(actual, now: time)
            }
            // Anything but what was last seen, or the target landing, was chosen meanwhile.
            guard actual == active.observed || actual == active.target || earlier else { return actual }
            // A queued switch can belong to a different app from the
            // outstanding request. Use its own focus check, as at dispatch.
            if let pending { return pending.isStillFocused() ? pending.target : actual }
            return active.isCurrent && (actual == active.baseline || earlier) && isLive(active.request)
                ? active.target : actual
        }
    }

    struct TemporarySelection<Source: Equatable> {
        private enum Phase {
            case selectingTemporary, awaitingReturn, leftTemporary
        }

        private var pending: (
            id: UUID, target: Source, temporary: Source, phase: Phase, baseline: Source?, pid: pid_t?,
            attempt: SourceReconciliationCore.ShortcutAttempt<Source>
        )?
        private var earlier: [DelayedSelection<Source>] = []
        private var deadline: TimeInterval = 0
        private var postedReturn = false
        private var hasCompetingKeyboard = false
        private var observedEarlier: Source?

        var pendingShortcut: SourceReconciliationCore.ShortcutAttempt<Source>? {
            isPending ? pending?.attempt : nil
        }

        var isPending: Bool { pending != nil && pending?.phase != .leftTemporary }

        func owns(_ id: UUID) -> Bool { pending?.id == id }

        // The next press and the retry can run before a notification. Use
        // the same physical reading for both decisions and for handoff.
        private var lastReading: Source? {
            guard let pending, pending.phase != .leftTemporary else { return nil }
            if let observedEarlier { return observedEarlier }
            if pending.phase == .awaitingReturn { return pending.temporary }
            return pending.baseline ?? pending.target
        }

        var delayedSelections: [DelayedSelection<Source>] {
            guard isPending, let pending, let pid = pending.pid else { return [] }
            var selections = earlier
            if pending.baseline != nil || postedReturn {
                selections.append(DelayedSelection(target: pending.target, pid: pid, deadline: deadline))
            }
            if pending.phase == .selectingTemporary {
                selections.append(DelayedSelection(target: pending.temporary, pid: pid, deadline: deadline))
            }
            return DelayedSelection.carry(selections, observed: lastReading)
        }

        mutating func begin(
            target: Source, temporary: Source, baseline: Source? = nil, pid: pid_t? = nil,
            earlier: [DelayedSelection<Source>] = []
        ) -> UUID {
            let id = UUID()
            let now = ProcessInfo.processInfo.systemUptime
            self.earlier = earlier.filter { $0.affects(pid) && now < $0.deadline }
            if let baseline { DelayedSelection.observe(baseline, in: &self.earlier) }
            // A delayed third keyboard can become the previous input source
            // even if its notification coalesces with a return to temporary.
            hasCompetingKeyboard = self.earlier.contains { $0.target != target && $0.target != temporary }
            postedReturn = false
            observedEarlier = nil
            deadline = now + PrivateInputSourceSelector.deliveryTimeout
            let attempt = SourceReconciliationCore.ShortcutAttempt(
                target: target, baseline: baseline ?? temporary, temporary: temporary
            )
            pending = (id, target, temporary, .selectingTemporary, baseline, pid, attempt)
            return id
        }

        mutating func reachedTarget(_ id: UUID) {
            guard pending?.id == id else { return }
            pending?.baseline = nil
            if let pending { pending.attempt.baseline = pending.temporary }
        }

        mutating func beginReturn(_ id: UUID, postingShortcut: Bool = false) {
            guard pending?.id == id, pending?.phase != .leftTemporary else { return }
            // After the first transition, returning to the original
            // keyboard can be a new manual choice in the waiting pane.
            if let pending { pending.attempt.baseline = pending.temporary }
            pending?.phase = .awaitingReturn
            observedEarlier = nil
            if postingShortcut {
                postedReturn = true
                deadline = ProcessInfo.processInfo.systemUptime + PrivateInputSourceSelector.deliveryTimeout
            }
        }

        private func belongsToSwitch(_ source: Source) -> Bool {
            source == lastReading || (pending?.phase == .selectingTemporary && source == pending?.temporary) ||
                earlier.contains { $0.target == source && ProcessInfo.processInfo.systemUptime < $0.deadline }
        }

        func isManualChoice(_ actual: Source, in pid: pid_t) -> Bool {
            guard isPending, let pending, pending.pid == pid else { return false }
            return actual != pending.target && !belongsToSwitch(actual)
        }

        func canPostReturn(_ id: UUID, current: Source) -> Bool {
            // Previous Input Source can select an unrelated keyboard if the
            // initial target never became active before the temporary source.
            guard let pending, pending.id == id, isPending else { return false }
            return !hasCompetingKeyboard && pending.baseline == nil && current == pending.temporary && belongsToSwitch(current)
        }

        mutating func finishReturn(_ id: UUID, current: Source) -> Bool {
            guard let pending, pending.id == id else { return false }
            defer { finish(id) }
            guard isPending, current != pending.target else { return false }
            // A manual switch after the synthetic keystroke supersedes its retry,
            // even if the next system notification is still queued.
            return belongsToSwitch(current)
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
            if let owner = pending.pid, owner != focusedPID {
                cancel()
                return actual
            }
            if postedReturn, pending.phase == .leftTemporary { return actual }
            if pending.phase != .leftTemporary {
                // Posting a shortcut does not change the keyboard immediately.
                if actual == lastReading { return pending.target }
                let now = ProcessInfo.processInfo.systemUptime
                if let index = earlier.firstIndex(where: { $0.target == actual && now < $0.deadline }) {
                    DelayedSelection.retire(&earlier, at: index)
                    observedEarlier = actual
                    // Once the posted return is visible, a later choice of
                    // the temporary keyboard can be the user's own selection.
                    if postedReturn, actual == pending.target,
                       !earlier.contains(where: { $0.target != actual && now < $0.deadline }) {
                        self.pending?.phase = .leftTemporary
                    }
                    return pending.target
                }
            }
            observedEarlier = nil
            if !postedReturn, actual == pending.temporary {
                // Once the temporary layout has been seen and left, a new
                // transition back to it needs an outstanding TIS call.
                if pending.phase == .awaitingReturn {
                    cancel()
                    return actual
                }
                beginReturn(pending.id)
                return pending.target
            }
            // The workaround selects the target once before switching to the temporary source.
            if actual == pending.target { reachedTarget(pending.id) }
            if pending.phase == .awaitingReturn || actual != pending.target {
                self.pending?.phase = .leftTemporary
            }
            return actual
        }

        mutating func sourceForNextPress(_ actual: Source, focusedPID: pid_t? = nil, queued: Source? = nil) -> Source {
            let source = queued ?? actual
            guard let pending, pending.phase != .leftTemporary,
                  pending.pid == nil || pending.pid == focusedPID
            else { return source }
            // A press can see the posted return before TIS sends its notification.
            // Count the physical transition even if the replacement is rejected.
            if postedReturn, actual == pending.target {
                _ = sourceForReconciliation(actual, focusedPID: focusedPID)
            }
            return isPending && belongsToSwitch(source) ? pending.target : source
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
    private static var pendingWorkItems: [DispatchWorkItem] = []
    private static var pendingPrivateSelection: PrivateInputSourceSelector.Request?
    private static var privateSelectionQueue = PrivateSelectionQueue<InputSource>()
    static var panelSelectionSources: SourceReconciliationCore.PanelSources<InputSource> {
        privateSelectionQueue.panelSelectionSources
    }
    static var privateSelectionStatus: PrivateSelectionQueue<InputSource>.Status { privateSelectionQueue.status }
    static var pendingShortcut: SourceReconciliationCore.ShortcutAttempt<InputSource>? {
        temporarySelection.pendingShortcut ?? privateSelectionQueue.pendingShortcut
    }
    static var reconciliationRequested: AnyPublisher<Void, Never> { privateSelectionQueue.reconciliationRequested }
    private static var replacingShortcut = false
    static var isLayoutChangeInProgress: Bool {
        replacingShortcut || privateSelectionQueue.isBusy || temporarySelection.isPending
    }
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
        let manual = !temporarySelection.isPending && privateSelectionQueue.isManualChangeDuringRestoration(actual)
        if privateSelectionQueue.isUnexpectedSource(actual) {
            // Preserve a newer external choice after an already-sent activation finishes.
            cancelPrivateSelection()
            if let pid = PrivateInputSourceSelector.keyFocusPID() {
                privateSelectionQueue.enqueue(
                    target: actual, current: actual,
                    recheck: { privateSelectionQueue.recheckBeforeRestoration(InputSource.getCurrentInputSource()) },
                    protect: { protectManualChoice($0, pid: pid) },
                    isStillFocused: { PrivateInputSourceSelector.keyFocusPID() == pid }
                ) {
                    guard selectInputSource(actual.tisInputSource, reason: "newer external selection") == noErr else { return }
                    privateSelectionQueue.trackRestoration(actual, pid: pid)
                    if let baseline = privateSelectionQueue.restorationBaseline(for: actual, pid: pid) {
                        protectManualChoice(actual, pid: pid, baseline: baseline)
                    }
                }
            }
        } else if manual, let pid = groupFocus(expectedPID: nil).pid {
            protectManualChoice(actual, pid: pid)
        }
        let source = privateSelectionQueue.sourceForReconciliation(actual)
        let focus = temporarySelection.isPending ? groupFocus(expectedPID: nil).pid : nil
        protectManualBounceChoice(actual, pid: focus)
        return temporarySelection.sourceForReconciliation(source, focusedPID: focus)
    }

    struct GroupFocus {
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
            // A nonactivating panel can hold focus indefinitely without the app
            // model leaving the underlying frontmost app.
            if let expectedPID, let keyFocus, expectedPID == frontmost, keyFocus != expectedPID {
                panelPID = keyFocus
            } else {
                panelPID = nil
            }
        }
    }

    static func groupFocus(expectedPID: pid_t?) -> GroupFocus {
        GroupFocus(
            expectedPID: expectedPID,
            keyFocus: PrivateInputSourceSelector.keyFocusPID(),
            frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            restoring: isTemporaryInputWindowInProgress || isHandlingTemporaryInputWindowActivation,
            previousPID: temporaryInputWindowPreviousPID
        )
    }

    /// Observe deliveries without cancelling or requeueing an in-flight activation.
    static func sourceForNextPress(expectedPID: pid_t?) -> (source: InputSource, panelPID: pid_t?)? {
        let actual = InputSource.getCurrentInputSource()
        let focus = groupFocus(expectedPID: expectedPID)
        let source = privateSelectionQueue.sourceForNextPress(
            actual, expectedPID: focus.panelPID ?? expectedPID, focusedPID: focus.pid,
            protectManual: { id, target, pid in
                scheduleTISReturn(id, source: target.tisInputSource, pid: pid)
            }
        ) {
            $0.deadline > ProcessInfo.processInfo.systemUptime && focus.pid == $0.pid
        }
        if source != nil { protectManualBounceChoice(actual, pid: focus.pid) }
        return source.map { (temporarySelection.sourceForNextPress(actual, focusedPID: focus.pid, queued: $0), focus.panelPID) }
    }

    static func prepareForPanelHandback() {
        privateSelectionQueue.prepareForPanelHandback()
    }

    static func prepareForContextChange() -> (pending: Bool, confirmedShortcut: InputSource?) {
        let needsFocus = privateSelectionQueue.needsDeliveryTracking
        let focusedPID = needsFocus ? groupFocus(expectedPID: nil).pid : nil
        let change = privateSelectionQueue.prepareForContextChange(
            current: InputSource.getCurrentInputSource(), focusedPID: focusedPID
        )
        clearPrivateSelectionRequest()
        return change
    }

    static func switchToInputSource(
        sourceID: String,
        cJKVFixStrategy: CJKVFixStrategy? = CJKVFixStrategy.defaultStrategy,
        expectedPID: pid_t? = nil
    ) {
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

    static func switchToInputMode(
        modeID: String,
        cJKVFixStrategy: CJKVFixStrategy? = CJKVFixStrategy.defaultStrategy,
        expectedPID: pid_t? = nil,
        origin: InputSourceSelectionOrigin = .automatic
    ) -> Bool {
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

    static func switchToInputSource(
        _ inputSource: InputSource,
        cJKVFixStrategy: CJKVFixStrategy?,
        expectedPID: pid_t? = nil,
        origin: InputSourceSelectionOrigin = .automatic
    ) -> Bool {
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
        replacePendingSelection(origin: target.origin) {
            performSwitch(target, tisTarget: tisTarget, cJKVFixStrategy: cJKVFixStrategy, expectedPID: expectedPID)
        }
    }

    private static func performSwitch(
        _ target: SwitchTarget,
        tisTarget: TISInputSource,
        cJKVFixStrategy: CJKVFixStrategy?,
        expectedPID: pid_t?
    ) -> Bool {
        IndicatorDiagnostics.record("switch.target source=\(target.sourceID) mode=\(target.inputModeID ?? "nil") strategy=\(String(describing: cJKVFixStrategy))")
        // Cancelling a sent IPC cannot recall it. Keep later selections behind
        // its bounded wait; a timed-out receiver could still process it later.
        if privateSelectionQueue.isBusy {
            guard let pid = expectedPID ?? PrivateInputSourceSelector.keyFocusPID() else { return false }
            privateSelectionQueue.enqueue(
                target: InputSource(tisInputSource: tisTarget),
                current: InputSource.getCurrentInputSource(),
                origin: target.origin,
                isStillFocused: { PrivateInputSourceSelector.keyFocusPID() == pid }
            ) {
                let accepted = performSwitch(
                    target, tisTarget: tisTarget, cJKVFixStrategy: cJKVFixStrategy, expectedPID: pid
                )
                privateSelectionQueue.reconcileAfterDeferredSelection(
                    accepted: accepted, origin: target.origin, temporarySelectionPending: temporarySelection.isPending
                )
            }
            return true
        }
        let strategy = target.isCJKV ? cJKVFixStrategy : nil
        if strategy == nil, target.origin == .automatic, !privateSelectionQueue.needsDeliveryTracking {
            guard groupFocus(expectedPID: expectedPID).matchesRequest else { return false }
            return selectInputSource(tisTarget, reason: "target") == noErr
        }
        if strategy == .directActivation {
            return switchToCJKVTargetWithDirectActivation(
                tisTarget, expectedPID: expectedPID, origin: target.origin
            )
        }

        let baseline = InputSource.getCurrentInputSource()
        let focus = groupFocus(expectedPID: expectedPID)
        let pid = focus.pid
        guard focus.matchesRequest else { return false }
        // A panel can disappear during a bounce or when we activate a window,
        // leaving the underlying app on the temporary keyboard.
        if strategy == .previousInputSourceShortcut, focus.canUseFocusWorkarounds, let pid {
            guard switchToCJKVTargetWithPreviousInputSourceShortcut(
                target, tisTarget: tisTarget, baseline: baseline, pid: pid
            ) else { return false }
            if temporarySelection.isPending {
                return true
            }
        } else {
            let reason = strategy == .temporaryInputWindow ? "CJKV target" : "target"
            guard selectInputSource(tisTarget, reason: reason) == noErr else { return false }
        }
        trackTISSelection(tisTarget, baseline: baseline, pid: pid)
        if strategy == .temporaryInputWindow, focus.canUseFocusWorkarounds {
            switchToCJKVTargetWithTemporaryInputWindow(
                target, tisTarget: tisTarget, baseline: baseline, pid: pid
            )
        }
        return true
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
            guard error.allowsTISFallback, let fallbackPID else { return false }
            // A TIS read may block. Check the app after reading, just before selection.
            let baseline = InputSource.getCurrentInputSource()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == fallbackPID,
                  selectInputSource(source, reason: "direct activation unavailable fallback") == noErr
            else { return false }
            trackTISSelection(source, baseline: baseline, pid: fallbackPID)
            return true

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
                @MainActor func selectFallback(baseline: InputSource, reason: String) {
                    let accepted = selectInputSource(source, reason: reason) == noErr
                    if accepted { trackTISSelection(source, baseline: baseline, pid: request.pid) }
                    privateSelectionQueue.reconcileAfterDeferredSelection(
                        accepted: accepted, origin: origin, temporarySelectionPending: temporarySelection.isPending
                    )
                }
                let nextSelection = privateSelectionQueue.finish(
                    request, current: actual, result: isValid ? result : nil,
                    trackReturn: {
                        trackTISSelection(source, baseline: actual, pid: request.pid, tracking: .confirmed)
                    },
                    protect: { choice in
                        if let pid = groupFocus(expectedPID: nil).pid { protectManualChoice(choice, pid: pid) }
                    },
                    waitForDelivery: {
                        let remaining = max(0, request.deadline - ProcessInfo.processInfo.systemUptime)
                        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
                            let current = InputSource.getCurrentInputSource()
                            let next = privateSelectionQueue.finishDeliveryWait(
                                request, current: current, focusedPID: PrivateInputSourceSelector.keyFocusPID()
                            ) {
                                selectFallback(baseline: current, reason: "late selection after direct activation")
                            }
                            performSelectionAndRefreshLayout(next)
                        }
                    }
                ) { reason in
                    selectFallback(baseline: actual, reason: reason)
                }
                if pendingPrivateSelection === request { clearPrivateSelectionRequest() }
                performSelectionAndRefreshLayout(nextSelection)
            }
            return true
        }
    }

    private static func protectManualBounceChoice(_ actual: InputSource, pid: pid_t?) {
        guard let pid, let id = privateSelectionQueue.protectManualBounceChoice(
            &temporarySelection, current: actual, pid: pid
        ) else { return }
        scheduleTISReturn(id, source: actual.tisInputSource, pid: pid)
    }

    private static func protectManualChoice(_ actual: InputSource, pid: pid_t, baseline: InputSource? = nil) {
        // Protect the manual choice with the same bounded retry as a
        // same-layout shortcut. Do not issue another selection now.
        trackTISSelection(
            actual.tisInputSource, baseline: baseline ?? actual, pid: pid,
            tracking: .manual
        )
    }

    private static func trackTISSelection(
        _ source: TISInputSource, baseline: InputSource, pid: pid_t?, tracking: PrivateSelectionQueue<InputSource>.Tracking = .dispatched
    ) {
        let target = InputSource(tisInputSource: source)
        let current = InputSource.getCurrentInputSource()
        if let pid, privateSelectionQueue.shouldWaitForTIS(
            target: target, baseline: baseline, current: current, pid: pid
        ) {
            let timeout = PrivateInputSourceSelector.deliveryTimeout
            let id = privateSelectionQueue.waitForFallback(
                target: target, baseline: baseline, current: current, pid: pid,
                deadline: ProcessInfo.processInfo.systemUptime + timeout, tracking: tracking
            )
            scheduleTISReturn(id, source: source, pid: pid)
        }
    }

    private static func scheduleTISReturn(
        _ id: UUID, source: TISInputSource, pid: pid_t
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + PrivateInputSourceSelector.deliveryTimeout) {
            guard privateSelectionQueue.fallbackID == id else { return }
            let actual = InputSource.getCurrentInputSource()
            let shouldReturn = privateSelectionQueue.needsReturn(id, current: actual)
            guard privateSelectionQueue.finishFallback(id) else { return }
            if shouldReturn, groupFocus(expectedPID: pid).pid == pid,
               selectInputSource(source, reason: "late group selection") == noErr {
                // The earlier request is retired. A delayed retry cannot repeat this return.
                trackTISSelection(source, baseline: actual, pid: pid)
            }
            privateSelectionQueue.reconcile()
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

    private static func retrySelection(
        _ target: SwitchTarget, tisTarget: TISInputSource, current: InputSource, pid: pid_t?
    ) {
        guard !target.matches(current), let pid, groupFocus(expectedPID: pid).pid == pid else { return }
        guard selectInputSource(tisTarget, reason: "CJKV target mismatch fallback") == noErr else {
            privateSelectionQueue.discardPending()
            privateSelectionQueue.reconcile()
            return
        }
        trackTISSelection(tisTarget, baseline: current, pid: pid)
    }

    private static func canUseFocusWorkarounds(for pid: pid_t?) -> Bool {
        guard let pid else { return false }
        return groupFocus(expectedPID: pid).canUseFocusWorkarounds
    }

    private static func switchToCJKVTargetWithTemporaryInputWindow(
        _ target: SwitchTarget, tisTarget: TISInputSource, baseline: InputSource, pid: pid_t?
    ) {
        logger.debug { "Applying CJKV fix using temporary input window" }
        // Selection and the subsequent layout read can outlive focus.
        guard canUseFocusWorkarounds(for: pid) else { return }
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

        // A return to the old keyboard after a confirmed switch is a
        // manual choice. Retry only while this selection is still outstanding.
        guard let waiting = privateSelectionQueue.fallbackID else { return }
        scheduleWorkItem(after: temporaryInputWindowDuration + 0.05) {
            let currentInputSource = InputSource.getCurrentInputSource()
            guard privateSelectionQueue.canRetryWindowSelection(
                waiting, original: baseline, current: currentInputSource
            ),
                canUseFocusWorkarounds(for: pid) else { return }
            retrySelection(target, tisTarget: tisTarget, current: currentInputSource, pid: pid)
        }
    }

    enum BounceResult: Equatable {
        case rejected, selected, pending(UUID)
    }

    static func beginShortcutBounce(
        target: TISInputSource, temporary: TISInputSource, baseline: InputSource? = nil, pid: pid_t? = nil,
        select: @MainActor (TISInputSource, String) -> OSStatus = { performTISSelection($0, reason: $1) },
        current: @MainActor () -> InputSource = { InputSource.getCurrentInputSource() },
        isStillFocused: @MainActor () -> Bool = { true }
    ) -> BounceResult {
        // A layout read can block the scheduled return. Keep conversion
        // disabled until the real source is selected or the bounce ends.
        invalidateLayout()
        defer {
            if !temporarySelection.isPending { layoutUpdate.send(.refresh) }
        }
        let targetSource = InputSource(tisInputSource: target)
        let temporarySource = InputSource(tisInputSource: temporary)
        let id = temporarySelection.begin(
            target: targetSource, temporary: temporarySource, baseline: baseline, pid: pid,
            earlier: privateSelectionQueue.delayedSelections
        )
        // Notifications can coalesce. If both selections took effect synchronously,
        // the next target sample can no longer be the initial selection.
        guard isStillFocused(), select(target, "CJKV target") == noErr else {
            temporarySelection.finish(id)
            return .rejected
        }
        let reachedTarget = current() == targetSource
        if reachedTarget { temporarySelection.reachedTarget(id) }
        guard isStillFocused(), select(temporary, "CJKV bounce") == noErr else {
            temporarySelection.finish(id)
            return .selected
        }
        let observed = current()
        if observed == targetSource { temporarySelection.reachedTarget(id) }
        if observed == temporarySource, reachedTarget || (baseline != nil && baseline != temporarySource) {
            temporarySelection.beginReturn(id)
        }
        return .pending(id)
    }

    static func cancelShortcutBounce(_ id: UUID) {
        if temporarySelection.finish(id) { privateSelectionQueue.reconcile() }
        layoutUpdate.send(.refresh)
    }

    private static func switchToCJKVTargetWithPreviousInputSourceShortcut(
        _ target: SwitchTarget, tisTarget: TISInputSource, baseline: InputSource, pid: pid_t?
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
            target: tisTarget, temporary: nonCJKVSource, baseline: baseline, pid: pid,
            isStillFocused: { canUseFocusWorkarounds(for: pid) }
        )
        guard result != .rejected else {
            syntheticEventEndTime = 0
            return false
        }
        guard case let .pending(selectionID) = result else {
            syntheticEventEndTime = 0
            return true
        }

        scheduleWorkItem(after: 0.1, execute: {
            guard temporarySelection.owns(selectionID) else { return }
            guard temporarySelection.isPending else {
                temporarySelection.finish(selectionID)
                privateSelectionQueue.reconcile()
                return
            }
            let current = InputSource.getCurrentInputSource()
            guard canUseFocusWorkarounds(for: pid) else {
                cancelShortcutBounce(selectionID)
                return
            }
            guard temporarySelection.canPostReturn(selectionID, current: current) else {
                // Avoid toggling away from an already selected target. Its
                // temporary selection may still arrive after this check.
                if target.matches(current) {
                    privateSelectionQueue.carryBounce(temporarySelection)
                    temporarySelection.finish(selectionID)
                    trackTISSelection(tisTarget, baseline: current, pid: pid, tracking: .confirmed)
                } else {
                    protectManualBounceChoice(current, pid: pid)
                    if privateSelectionQueue.finishBounce(&temporarySelection, id: selectionID, current: current) {
                        retrySelection(target, tisTarget: tisTarget, current: current, pid: pid)
                    }
                }
                privateSelectionQueue.reconcile()
                return
            }
            temporarySelection.beginReturn(selectionID, postingShortcut: true)
            triggerShortcut(previousShortcut, pid: pid, selectionID: selectionID, onFinish: { currentInputSource in
                if temporarySelection.owns(selectionID) { protectManualBounceChoice(currentInputSource, pid: pid) }
                guard privateSelectionQueue.finishBounce(&temporarySelection, id: selectionID, current: currentInputSource) else {
                    privateSelectionQueue.reconcile()
                    return
                }
                retrySelection(target, tisTarget: tisTarget, current: currentInputSource, pid: pid)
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

    static func replacePendingSelection(origin: InputSourceSelectionOrigin, with select: () -> Bool) -> Bool {
        let previous = temporarySelection
        // The old return remains scheduled until we know the replacement
        // was accepted. A layout read inside select() can delay that return.
        let wasReplacing = replacingShortcut
        let deferLayout = previous.isPending
        replacingShortcut = wasReplacing || deferLayout
        defer {
            replacingShortcut = wasReplacing
            if deferLayout, !isLayoutChangeInProgress { layoutUpdate.send(.refresh) }
        }
        let suppression = syntheticEventEndTime
        let work = pendingWorkItems
        pendingWorkItems.removeAll()
        let previousFallback = privateSelectionQueue.fallbackID
        privateSelectionQueue.discardPending(
            current: privateSelectionQueue.isBusy ? InputSource.getCurrentInputSource() : nil,
            keepFallback: origin == .shortcut, replacing: true
        )
        // An automatic pane rule can replace a shortcut between its two
        // TIS calls and the scheduled return, just like a second press.
        privateSelectionQueue.carryBounce(previous)
        clearPrivateSelectionRequest()
        temporarySelection.cancel()
        syntheticEventEndTime = 0
        closeTemporaryInputWindow()

        let accepted = select()
        if accepted, let previousFallback { _ = privateSelectionQueue.finishFallback(previousFallback) }
        if !accepted, previous.isPending {
            // A rejected replacement leaves the original return in charge.
            // Its work item still checks keyboard focus before switching.
            temporarySelection = previous
            syntheticEventEndTime = suppression
            pendingWorkItems = work
        } else {
            work.forEach { $0.cancel() }
        }
        return accepted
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
    struct HotKeyInfo: Equatable {
        let keyCode: CGKeyCode
        let modifiers: CGEventFlags
    }

    struct SyntheticKeyEvent: Equatable {
        let keyCode: CGKeyCode
        let keyDown: Bool
        let flags: CGEventFlags
    }

    private static let shortcutModifierKeys: [(flag: CGEventFlags, keyCode: CGKeyCode, matchingKeyCodes: [CGKeyCode])] = [
        (.maskControl, CGKeyCode(kVK_Control), [CGKeyCode(kVK_Control), CGKeyCode(kVK_RightControl)]),
        (.maskAlternate, CGKeyCode(kVK_Option), [CGKeyCode(kVK_Option), CGKeyCode(kVK_RightOption)]),
        (.maskShift, CGKeyCode(kVK_Shift), [CGKeyCode(kVK_Shift), CGKeyCode(kVK_RightShift)]),
        (.maskCommand, CGKeyCode(kVK_Command), [CGKeyCode(kVK_Command), CGKeyCode(kVK_RightCommand)]),
    ]

    private static func modifierFlag(for keyCode: CGKeyCode) -> CGEventFlags? {
        if keyCode == CGKeyCode(kVK_Function) {
            return .maskSecondaryFn
        }
        return shortcutModifierKeys.first { $0.matchingKeyCodes.contains(keyCode) }?.flag
    }

    /// Retrieves the "Select Previous Input Source" shortcut from system defaults.
    /// Target ID 60 is the system standard for "Select Previous Input Source".
    static func getPreviousInputSourceShortcut() -> HotKeyInfo? {
        guard let dict = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys"),
              let hotKeys = dict["AppleSymbolicHotKeys"] as? [String: Any] else {
            logger.debug { "Could not find Input Source shortcut in global preferences." }
            return nil
        }

        return parsePreviousInputSourceShortcut(from: hotKeys)
    }

    static func parsePreviousInputSourceShortcut(from hotKeys: [String: Any]) -> HotKeyInfo? {
        guard let inputSourceDict = hotKeys["60"] as? [String: Any] else {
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
        guard rawKeyCode >= 0, rawKeyCode != 0xFFFF, rawKeyCode <= Int(CGKeyCode.max) else {
            logger.debug { "Invalid key code \(rawKeyCode) found in plist." }
            return nil
        }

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
        if (carbonFlags & 8388608) != 0 { flags.insert(.maskSecondaryFn) } // Fn / Globe key

        return flags
    }

    /// Builds the balanced modifier-down, key-down, key-up, modifier-up sequence for a symbolic hotkey.
    /// Explicitly pressing and releasing the shortcut's own modifiers lets WindowServer and TextInputSwitcher
    /// commit the switch cleanly without injecting a follow-up Command tap.
    static func syntheticShortcutEvents(for hotKey: HotKeyInfo) -> [SyntheticKeyEvent] {
        let activeModifiers = shortcutModifierKeys.filter {
            hotKey.modifiers.contains($0.flag) && !$0.matchingKeyCodes.contains(hotKey.keyCode)
        }
        var events: [SyntheticKeyEvent] = []
        var heldFlags = CGEventFlags()

        for modifier in activeModifiers {
            heldFlags.insert(modifier.flag)
            events.append(SyntheticKeyEvent(keyCode: modifier.keyCode, keyDown: true, flags: heldFlags))
        }

        let keyUpFlags: CGEventFlags
        if let selfModifierFlag = modifierFlag(for: hotKey.keyCode) {
            keyUpFlags = hotKey.modifiers.subtracting(selfModifierFlag)
        } else {
            keyUpFlags = hotKey.modifiers
        }

        events.append(SyntheticKeyEvent(keyCode: hotKey.keyCode, keyDown: true, flags: hotKey.modifiers))
        events.append(SyntheticKeyEvent(keyCode: hotKey.keyCode, keyDown: false, flags: keyUpFlags))

        for modifier in activeModifiers.reversed() {
            heldFlags.remove(modifier.flag)
            events.append(SyntheticKeyEvent(keyCode: modifier.keyCode, keyDown: false, flags: heldFlags))
        }

        return events
    }

    // Reading punctuation's layout can block on TIS. Use the sample to
    // finish the shortcut before that read can make the sample stale.
    static func finishSyntheticShortcut(_ current: InputSource, onFinish: (InputSource) -> Void) {
        onFinish(current)
        layoutUpdate.send(.refresh)
    }

    static func finishShortcutEvents(
        isStillFocused: () -> Bool, finish: (Bool) -> Void
    ) {
        finish(isStillFocused())
    }

    /// Triggers the specified keyboard shortcut programmatically.
    private static func triggerShortcut(
        _ hotKey: HotKeyInfo, pid: pid_t?, selectionID: UUID, onFinish: @escaping (InputSource) -> Void
    ) {
        let source = CGEventSource(stateID: .privateState)
        let specs = syntheticShortcutEvents(for: hotKey)
        var events: [CGEvent] = []
        events.reserveCapacity(specs.count)

        for spec in specs {
            guard let event = CGEvent(
                keyboardEventSource: source,
                virtualKey: spec.keyCode,
                keyDown: spec.keyDown
            ) else {
                logger.debug { "Failed to create key press event." }
                finishSyntheticShortcut(InputSource.getCurrentInputSource(), onFinish: onFinish)
                return
            }

            markSyntheticEvent(event)
            event.flags = spec.flags
            events.append(event)
        }

        invalidateLayout()
        for event in events {
            event.post(tap: .cghidEventTap)
        }

        scheduleWorkItem(after: 0.2, execute: {
            finishShortcutEvents(
                isStillFocused: { canUseFocusWorkarounds(for: pid) },
                finish: { focused in
                    if !focused { temporarySelection.finish(selectionID) }
                    finishSyntheticShortcut(InputSource.getCurrentInputSource(), onFinish: onFinish)
                }
            )
        })
    }

    private static func markSyntheticEvent(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventUserData)
    }
}
