import Combine
import Foundation

private enum CaretQueryLimit {
    /// A reply this slow is noticeable when it lands between two key presses.
    static let slowReply: TimeInterval = 0.025
    static let typingPause: TimeInterval = 0.3
    /// Polling takes about 1/20 of a slow app's main thread, less once the interval reaches its maximum.
    static let pollSpacing: Double = 20
    static let maxPollInterval: TimeInterval = 10
    /// Lookups in the middle of typing that never pauses take at most 1/100.
    static let recheckSpacing: Double = 100
}

/// Decides when to ask the frontmost app where its caret is.
///
/// The app answers on its main thread, so a slow lookup blocks typing there. Lookups never overlap.
/// While replies are fast, every change is looked up. After a slow reply, text changes wait for a
/// pause in typing and polling is spaced by the cost of the last lookup.
///
/// One main-queue gate per app subscription. Only an AX fallback occupies the gate.
final class CaretQueryGate<Position> {
    enum Trigger {
        case activated, refresh, text, focus, poll, helper, scrolling, resumed
    }

    private let now: () -> TimeInterval
    private let delay: (TimeInterval) -> AnyPublisher<Date, Never>
    private let helper: () -> Position?
    private let query: () -> AnyPublisher<Position, Never>
    private let send: (Position?) -> Void

    private var isScrolling = false
    private var usingHelper = false
    private var lastDuration: TimeInterval = 0
    private var lastStart: TimeInterval = 0
    private var quietUntil: TimeInterval = 0
    private var wait: AnyCancellable?
    private var running = false
    private var lookup: AnyCancellable?
    private var pending: Trigger?
    private var cancelled = false

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        delay: @escaping (TimeInterval) -> AnyPublisher<Date, Never>,
        helper: @escaping () -> Position?,
        query: @escaping () -> AnyPublisher<Position, Never>,
        send: @escaping (Position?) -> Void
    ) {
        self.now = now
        self.delay = delay
        self.helper = helper
        self.query = query
        self.send = send
    }

    func cancel() {
        cancelled = true
        wait = nil
        lookup = nil
        pending = nil
    }

    func receive(_ trigger: Trigger) {
        guard !cancelled else { return }
        if trigger == .scrolling {
            isScrolling = true
            wait = nil
            pending = nil
            send(nil)
            return
        }
        if trigger == .resumed { isScrolling = false }
        guard !isScrolling else { return }

        if trigger == .text { quietUntil = now() + CaretQueryLimit.typingPause }
        if trigger == .focus || trigger == .resumed { quietUntil = 0 }
        // A poll for the previous field can still be in flight. Its caret
        // must disappear before waiting for the new field's geometry.
        if trigger == .focus, !usingHelper { send(nil) }

        request(trigger)
    }

    private func request(_ trigger: Trigger) {
        guard !cancelled, !isScrolling else { return }
        if let position = helper() {
            usingHelper = true
            wait = nil
            pending = nil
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

        let time = now()
        let elapsed = time - lastStart
        let slow = lastDuration >= CaretQueryLimit.slowReply
        let pollInterval = min(CaretQueryLimit.maxPollInterval, max(1, CaretQueryLimit.pollSpacing * lastDuration))
        // Typing may not pause for a long time (a held arrow key). Check now and then whether the app
        // is fast again, so that one slow reply does not hide the indicator until the next pause.
        let recheck = trigger == .poll
            && elapsed >= max(CaretQueryLimit.maxPollInterval, CaretQueryLimit.recheckSpacing * lastDuration)
        if trigger == .poll, slow, !recheck,
           elapsed < pollInterval || time < quietUntil || wait != nil {
            postpone("poll")
            return
        }

        if running {
            if pending == nil || trigger == .focus || trigger == .resumed || pending == .poll {
                pending = trigger == .helper ? .text : trigger
            }
            if slow, trigger == .text { send(nil) }
            postpone("in-flight")
            return
        }

        wait = nil
        if slow, !recheck, time < quietUntil, trigger != .focus, trigger != .resumed {
            postpone("typing")
            wait = delay(quietUntil - time).first().sink { [weak self] _ in
                self?.request(.text)
            }
            send(nil)
            return
        }

        lastStart = time
        running = true
        lookup = query().first().sink { [weak self] position in
            guard let self, !self.cancelled else { return }
            self.running = false
            self.lastDuration = self.now() - self.lastStart
            let next = self.pending
            self.pending = nil
            if !self.isScrolling, !self.usingHelper, next == nil || next == .poll {
                self.send(position)
            }
            if let next { self.request(next) }
        }
    }

    private func postpone(_ reason: String) {
        IndicatorDiagnostics.record("caret.postponed reason=\(reason) lastMs=\(lastDuration * 1000)")
    }
}
