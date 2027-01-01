import Combine
import Foundation

enum CaretQueryLimit {
    /// A reply this slow is noticeable when it lands between two key presses.
    static let slowReply: TimeInterval = 0.025
    static let typingPause: TimeInterval = 0.3
    /// Polling takes about 1/20 of a slow app's main thread, less once the interval reaches its maximum.
    static let pollSpacing: Double = 20
    static let maxPollInterval: TimeInterval = 10
    /// Lookups in the middle of typing that never pauses take at most 1/100.
    static let recheckSpacing: Double = 100

    static func pollInterval(for duration: TimeInterval) -> TimeInterval {
        min(maxPollInterval, max(1, pollSpacing * duration))
    }
}

/// Decides when to ask the frontmost app where its caret is.
///
/// The app answers on its main thread, so a slow lookup blocks typing there. Lookups never overlap.
/// While replies are fast, every change is looked up. After a slow reply, text changes wait for a
/// pause in typing and polling is spaced by the cost of the last lookup.
///
/// One main-queue gate per app subscription. Only an AX fallback occupies the gate.
final class CaretQueryGate<Position> {
    typealias Tracking = (lookups: CaretLookups, pid: pid_t)

    enum Trigger {
        case activated, refresh, text, focus, poll, helper, scrolling, resumed, layout, shortcut
    }

    private let now: () -> TimeInterval
    private let tracking: Tracking?
    private let delay: (TimeInterval) -> AnyPublisher<Date, Never>
    private let helper: () -> Position?
    private let query: () -> AnyPublisher<Position, Never>
    private let stalePollFallback: Position?
    private let send: (Position?) -> Void

    private var isScrolling = false
    private var usingHelper = false
    private var lastDuration: TimeInterval = 0
    private var lastStart: TimeInterval = 0
    private var quietUntil: TimeInterval = 0
    private var wait: AnyCancellable?
    private var running = false
    private var lookup: AnyCancellable?
    private var pending: (trigger: Trigger, time: TimeInterval)?
    private var cancelled = false

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        tracking: Tracking? = nil,
        delay: @escaping (TimeInterval) -> AnyPublisher<Date, Never>,
        helper: @escaping () -> Position?,
        query: @escaping () -> AnyPublisher<Position, Never>,
        stalePollFallback: Position? = nil,
        send: @escaping (Position?) -> Void
    ) {
        self.now = now
        self.tracking = tracking
        self.delay = delay
        self.helper = helper
        self.query = query
        self.stalePollFallback = stalePollFallback
        self.send = send
    }

    func cancel() {
        cancelled = true
        cancelPendingLookup()
    }

    /// Dropping the subscription prevents a deferred lookup from starting.
    /// CaretLookups still serializes any AX work that has already begun.
    private func cancelPendingLookup() {
        wait = nil
        lookup = nil
        running = false
        pending = nil
    }

    func receive(_ trigger: Trigger) {
        guard !cancelled else { return }
        if trigger == .refresh {
            // A timeout may have started a lookup before AX attached. Focus
            // changes in that gap could not invalidate its cached geometry.
            if let tracking { tracking.lookups.trackingStarted(in: tracking.pid) }
        }
        if trigger == .scrolling {
            isScrolling = true
            cancelPendingLookup()
            if let tracking { tracking.lookups.trackingStarted(in: tracking.pid) }
            send(nil)
            return
        }
        if trigger == .resumed { isScrolling = false }
        // Scrolling pauses tracking, but a one-time activation can still be reading the caret.
        if trigger == .text, let tracking { tracking.lookups.selectionChanged(in: tracking.pid) }
        guard !isScrolling else { return }

        if trigger == .layout {
            // An in-flight reply will use the new layout. Otherwise respect
            // the normal poll spacing, including during a slow app's pause.
            if !running { request(.poll) }
            return
        }

        if trigger == .text { quietUntil = now() + CaretQueryLimit.typingPause }
        if trigger == .focus || trigger == .resumed { quietUntil = 0 }
        if trigger == .focus {
            // The old field may still be waiting for a pause to end. Join the
            // new label's read now. CaretLookups serializes any AX work in flight.
            if tracking != nil { cancelPendingLookup() }
            if !usingHelper { send(nil) }
        }

        request(trigger)
    }

    private func request(_ trigger: Trigger) {
        guard !cancelled, !isScrolling else { return }
        if let position = helper() {
            // Invalidate older AX geometry on takeover. By the time the gate
            // hears that suppression ended, the label may have started a new read.
            if !usingHelper, let tracking { tracking.lookups.trackingStarted(in: tracking.pid) }
            usingHelper = true
            cancelPendingLookup()
            send(position)
            return
        }
        if trigger == .activated {
            // Keep following the mouse instead of leaving the previous app's caret on screen.
            send(nil)
            // The first read after registration also covers focus changes during attachment.
            // Fall back after one AX timeout if the observer stalls or has to retry.
            wait = delay(TimeInterval(AXWatchRetry.messagingTimeout)).first().sink { [weak self] _ in
                self?.request(.refresh)
            }
            return
        }
        // The helper also emits a heartbeat every 250 ms, even without a sample.
        guard trigger != .helper || usingHelper else { return }
        // Whichever event finds the helper's position gone, replace it without the poll spacing.
        let trigger: Trigger = usingHelper && trigger == .poll ? .helper : trigger
        if usingHelper {
            usingHelper = false
            send(nil)
        }

        // A one-time label can find out that the app is fast again while
        // the tracker is still waiting for the old typing or app pause.
        updateQueryTiming()
        let time = now()
        let elapsed = time - lastStart
        let slow = lastDuration >= CaretQueryLimit.slowReply
        let pollInterval = CaretQueryLimit.pollInterval(for: lastDuration)
        // Typing may not pause for a long time (a held arrow key). Check now and then whether the app
        // is fast again, so that one slow reply does not hide the indicator until the next pause.
        let deadline = tracking.flatMap { $0.lookups.typingDeadline(in: $0.pid) }
        let recheck = deadline.map { time >= $0 } ?? (
            trigger == .poll && elapsed >= max(CaretQueryLimit.maxPollInterval, CaretQueryLimit.recheckSpacing * lastDuration)
        )
        if trigger == .poll, slow, !recheck,
           elapsed < pollInterval || time < quietUntil || wait != nil {
            // Project a newer label through the tracking publisher without
            // starting an AX request. A pending read or typing delay wins.
            let idle = !running && wait == nil && time >= quietUntil
            guard idle, let tracker = tracking, tracker.lookups.canReuseNewerPosition(in: tracker.pid) else {
                if let tracking, !tracking.lookups.isDisplayedPositionCurrent(in: tracking.pid) {
                    send(idle ? stalePollFallback : typingFallback())
                }
                postpone("poll")
                return
            }
        }

        if running, trigger == .shortcut {
            guard let tracking else { return }
            if tracking.lookups.hasTrackableRead(in: tracking.pid) {
                // The new request covers earlier selection changes and polls.
                if pending?.trigger == .text || pending?.trigger == .poll { pending = nil }
                return
            }
            // Replace a timer or a tracker queued behind an invalidated read.
            // CaretLookups still waits for the old read before starting the shortcut.
            cancelPendingLookup()
        }
        // Check the app pause itself. A skipped poll may already have seen
        // the new timing without replacing the old timer.
        if running, let tracking, tracking.lookups.canResumeAfterQuickReply(in: tracking.pid) {
            cancelPendingLookup()
        }
        if running {
            let next: Trigger = trigger == .helper ? .text : trigger
            if pending == nil || next == .focus || next == .resumed
                || pending?.trigger == .poll || pending?.trigger == next {
                pending = (next, time)
            }
            if slow, trigger == .text { send(nil) }
            postpone("in-flight")
            return
        }

        wait = nil
        if slow, !recheck, time < quietUntil, trigger != .focus, trigger != .resumed, trigger != .shortcut {
            postpone("typing")
            let retry = min(quietUntil, deadline ?? quietUntil)
            wait = delay(retry - time).first().sink { [weak self] _ in
                self?.request(.text)
            }
            send(typingFallback())
            return
        }

        running = true
        lookup = query().first().sink { [weak self] position in
            guard let self, !self.cancelled else { return }
            self.running = false
            if let tracking = self.tracking {
                self.updateQueryTiming()
                // A delayed query already covers input and polls that arrived
                // while it was queued. Keep changes made during the read itself.
                if let pending = self.pending, let start = tracking.lookups.lastAttemptStart(in: tracking.pid),
                   pending.time < start, pending.trigger == .text || pending.trigger == .poll {
                    self.pending = nil
                }
            } else {
                self.lastStart = time
                self.lastDuration = self.now() - time
            }
            let next = self.pending?.trigger
            self.pending = nil
            if !self.isScrolling, !self.usingHelper, next == nil || next == .poll {
                self.send(position)
            }
            // A layout recheck started by send already covers the queued poll.
            if let next, !self.running { self.request(next) }
        }
    }

    // A held key can keep resetting the typing timer for the entire app pause.
    // Follow the pointer during a long pause without interrupting an active read.
    private func typingFallback() -> Position? {
        guard !running, let tracking, tracking.lookups.hasLongPauseRemaining(in: tracking.pid) else { return nil }
        return stalePollFallback
    }

    private func updateQueryTiming() {
        guard let tracking, let timing = tracking.lookups.lastQueryTiming(in: tracking.pid),
              timing.startedAt >= lastStart else { return }
        lastStart = timing.startedAt
        lastDuration = timing.duration
    }

    private func postpone(_ reason: String) {
        IndicatorDiagnostics.record("caret.postponed reason=\(reason) lastMs=\(lastDuration * 1000)")
    }
}
