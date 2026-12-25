import Foundation

struct CaretPollingSchedule {
    static let activeInterval: TimeInterval = 1.0 / 60.0
    static let idleInterval: TimeInterval = 0.25
    private var activeUntil: TimeInterval = 0

    mutating func noteActivity(at now: TimeInterval) {
        activeUntil = now + 0.35
    }

    func interval(at now: TimeInterval) -> TimeInterval {
        now < activeUntil ? Self.activeInterval : Self.idleInterval
    }
}

/// Pauses queries to an app that answers slowly. A query blocks the app's main thread: Chromium and
/// Electron apps wait there for their renderer, up to about 1.5 seconds each time.
struct CaretQueryBackoff {
    static let slowAnswer: TimeInterval = 0.25
    static let pauses: [TimeInterval] = [5, 15, 60]

    private var slowApps: [pid_t: (slowAnswers: Int, pausedUntil: TimeInterval)] = [:]

    func allowsQuery(to pid: pid_t, at now: TimeInterval) -> Bool {
        now >= slowApps[pid]?.pausedUntil ?? 0
    }

    /// The first query after a pause decides: a quick answer ends the backoff, a slow one lengthens it.
    mutating func noteAnswer(from pid: pid_t, startedAt: TimeInterval, endedAt: TimeInterval) {
        guard endedAt - startedAt >= Self.slowAnswer else {
            slowApps[pid] = nil
            return
        }
        let earlier = slowApps[pid]?.slowAnswers ?? 0
        slowApps[pid] = (earlier + 1, endedAt + Self.pauses[min(earlier, Self.pauses.count - 1)])
    }
}
