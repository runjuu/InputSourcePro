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
    private var workspaceObserver: NSObjectProtocol?

    private var isSystemSettingsFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
    }

    init() {
        watchPermissionNotifications()
        updatePollingState()
    }

    deinit {
        if let observer = distributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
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

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleFrontmostAppChange()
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
                self?.updatePollingState()
            }
            .store(in: &cancelBag)
    }

    private func handleFrontmostAppChange() {
        if isSystemSettingsFrontmost || pollingCancellable != nil {
            refresh()
        } else {
            updatePollingState()
        }
    }

    private func updatePollingState() {
        let needsPolling = ((!isAccessibilityEnabled || !isInputMonitoringEnabled) && (NSApp?.isActive == true))
            || isSystemSettingsFrontmost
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
