import AppKit
import Combine
import IOKit

@MainActor
final class PermissionsVM: ObservableObject {
    @discardableResult
    static func checkAccessibility(prompt: Bool) -> Bool {
        let checkOptPrompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString
        return AXIsProcessTrustedWithOptions([checkOptPrompt: prompt] as CFDictionary?)
    }

    @discardableResult
    static func checkInputMonitoring(prompt: Bool) -> Bool {
        if prompt {
            return IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        } else {
            let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
            return access == kIOHIDAccessTypeGranted
        }
    }

    @Published var isAccessibilityEnabled = PermissionsVM.checkAccessibility(prompt: false)
    @Published var isInputMonitoringEnabled = PermissionsVM.checkInputMonitoring(prompt: false)

    private var cancelBag = Set<AnyCancellable>()
    private var pollingCancellable: AnyCancellable?
    private var distributedObserver: NSObjectProtocol?

    init() {
        watchPermissionNotifications()
        updatePollingState()
    }

    deinit {
        if let observer = distributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    func refresh() {
        let accessibility = Self.checkAccessibility(prompt: false)
        if accessibility != isAccessibilityEnabled {
            isAccessibilityEnabled = accessibility
        }

        let inputMonitoring = Self.checkInputMonitoring(prompt: false)
        if inputMonitoring != isInputMonitoringEnabled {
            isInputMonitoringEnabled = inputMonitoring
        }

        updatePollingState()
    }

    private func watchPermissionNotifications() {
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self?.refresh()
            }
        }

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .filter { _ in !InputSourceSwitcher.isHandlingTemporaryInputWindowActivation }
            .sink { [weak self] _ in
                self?.refresh()
            }
            .store(in: &cancelBag)

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in
                self?.pollingCancellable = nil
            }
            .store(in: &cancelBag)
    }

    private func updatePollingState() {
        let needsPolling = (!isAccessibilityEnabled || !isInputMonitoringEnabled) && (NSApp?.isActive == true)
        guard needsPolling else {
            pollingCancellable = nil
            return
        }

        guard pollingCancellable == nil else { return }
        pollingCancellable = Timer
            .interval(seconds: 1)
            .sink { [weak self] _ in
                self?.refresh()
            }
    }
}
