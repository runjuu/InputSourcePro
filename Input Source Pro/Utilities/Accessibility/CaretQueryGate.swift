import Combine
import Foundation

/// One main-queue gate per app subscription. Only an AX fallback occupies the gate.
final class CaretQueryGate<Position> {
    enum Trigger {
        case text, focus, poll, helper, scrolling, resumed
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

        if trigger == .text { quietUntil = now() + 0.3 }
        if trigger == .focus || trigger == .resumed { quietUntil = 0 }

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
        // The helper also emits a heartbeat every 250 ms, even without a sample.
        guard trigger != .helper || usingHelper else { return }
        usingHelper = false

        let time = now()
        let slow = lastDuration >= 0.025
        if trigger == .poll, slow,
           time < lastStart + min(10, max(1, 20 * lastDuration)) || time < quietUntil || wait != nil {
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
        if slow, time < quietUntil, trigger != .focus, trigger != .resumed {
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
