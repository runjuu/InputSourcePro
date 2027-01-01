import Foundation

/// Spaces out caret queries to an app that answers slowly. A query can block the app's main thread: Electron 43,
/// for example, waits there for a busy page, up to about 1.5 seconds each time.
struct CaretQueryBackoff {
    /// Well above a normal answer, and long enough to notice between two key presses.
    static let slowAnswer: TimeInterval = 0.05
    /// Pausing this many times as long as the answer took keeps queries to about 5% of the app's time.
    static let pauseFactor: Double = 20

    private var pauseEnds: [pid_t: TimeInterval] = [:]

    /// When a slow app may be asked again; nil after a quick answer.
    func pauseEnd(for pid: pid_t) -> TimeInterval? { pauseEnds[pid] }

    func allowsQuery(to pid: pid_t, at now: TimeInterval) -> Bool {
        now >= pauseEnds[pid] ?? 0
    }

    mutating func noteAnswer(from pid: pid_t, startedAt: TimeInterval, endedAt: TimeInterval) {
        let duration = endedAt - startedAt
        pauseEnds[pid] = duration >= Self.slowAnswer ? endedAt + duration * Self.pauseFactor : nil
    }
}
