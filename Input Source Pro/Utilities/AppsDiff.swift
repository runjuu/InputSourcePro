import AppKit

@MainActor
struct AppsDiff {
    static let empty = AppsDiff(removedBundleIds: [], runningBundleIds: [])

    let removedBundleIds: Set<String>
    private let runningBundleIds: Set<String>

    func diff(_ runningApps: [NSRunningApplication]) -> AppsDiff {
        let current = Set(runningApps.compactMap { $0.bundleId() })
        return AppsDiff(
            removedBundleIds: runningBundleIds.subtracting(current),
            runningBundleIds: current
        )
    }
}
