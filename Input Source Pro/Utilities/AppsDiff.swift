import AppKit
import Combine

@MainActor
struct AppsDiff {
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

extension AppsDiff {
    static let empty = AppsDiff(removedBundleIds: [], runningBundleIds: [])

    static func publisher(preferencesVM: PreferencesVM) -> AnyPublisher<AppsDiff, Never> {
        NSWorkspace.shared
            .publisher(for: \.runningApplications)
            .map { apps in preferencesVM.filterApps(apps) }
            .scan(.empty) { appsDiff, runningApps -> AppsDiff in
                appsDiff.diff(runningApps)
            }
            .replaceError(with: .empty)
            .eraseToAnyPublisher()
    }
}
