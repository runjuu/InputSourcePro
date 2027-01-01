import AppKit
import CoreData
import Sparkle
import XCTest
@testable import Input_Source_Pro

@MainActor
final class AppLaunchBehaviorTests: XCTestCase {
    func testFirstLaunchOpensPreferencesForSetup() {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(previousBuildVersion: 0, currentBuildVersion: 707)

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testLaunchingSameVersionDoesNotOpenPreferences() {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(previousBuildVersion: 707, currentBuildVersion: 707)

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testLaunchingNewVersionOpensPreferences() {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(previousBuildVersion: 706, currentBuildVersion: 707)

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testLaunchingOlderVersionStillOpensPreferences() {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(previousBuildVersion: 708, currentBuildVersion: 707)

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testNewVersionOpensPreferencesEvenWithPendingURLOrUpdateCheck() {
        let delegate = RecordingAppDelegate()
        delegate.userInitiatedUpdateSessionInProgress = true
        delegate.application(NSApplication.shared, open: [importURL])

        delegate.openPreferencesAtFirstLaunch(previousBuildVersion: 706, currentBuildVersion: 707)

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testSilentUpdateRestartSkipsOpeningPreferencesOnNewVersion() async {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(
            previousBuildVersion: 706,
            currentBuildVersion: 707,
            isSilentUpdateRestart: true
        )

        XCTAssertEqual(delegate.preferencesOpenCount, 0)

        // Immediate launch activation from Sparkle's relaunch must also stay silent.
        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)

        // Explicit reopen by the user still opens Preferences immediately.
        let useDefaultHandling = delegate.applicationShouldHandleReopen(
            NSApplication.shared,
            hasVisibleWindows: false
        )
        XCTAssertFalse(useDefaultHandling)
        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testSilentLaunchCancelsAnEarlierActivationButAllowsLaterActivations() async {
        let delegate = RecordingAppDelegate()
        activate(delegate)
        delegate.openPreferencesAtFirstLaunch(
            previousBuildVersion: 706,
            currentBuildVersion: 707,
            isSilentUpdateRestart: true
        )
        await waitForActivation()
        XCTAssertEqual(delegate.preferencesOpenCount, 0)

        // The main queue recovers after the suppression window has elapsed.
        activate(delegate)
        delegate.simulatedTime.addTimeInterval(AppDelegate.urlActivationSuppressionWindow + 1)
        await waitForActivation()
        XCTAssertEqual(delegate.preferencesOpenCount, 0)

        activate(delegate)
        await waitForActivation()
        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testFirstLaunchStillOpensPreferencesEvenIfSilentRestartFlagIsSet() {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(
            previousBuildVersion: 0,
            currentBuildVersion: 707,
            isSilentUpdateRestart: true
        )

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testSameBuildLaunchDoesNotSuppressActivationWithAStaleRestartMarker() async {
        let delegate = RecordingAppDelegate()

        delegate.openPreferencesAtFirstLaunch(
            previousBuildVersion: 707,
            currentBuildVersion: 707,
            isSilentUpdateRestart: true
        )
        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testOrdinaryActivationStillOpensPreferences() async {
        let delegate = RecordingAppDelegate()

        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testExplicitReopenDuringUpdateOpensPreferences() async {
        for hasVisibleWindows in [false, true] {
            let delegate = RecordingAppDelegate()
            delegate.userInitiatedUpdateSessionInProgress = true

            activate(delegate)
            let useDefaultHandling = delegate.applicationShouldHandleReopen(
                NSApplication.shared,
                hasVisibleWindows: hasVisibleWindows
            )
            await waitForActivation()

            XCTAssertFalse(useDefaultHandling)
            XCTAssertEqual(delegate.preferencesOpenCount, 1)
        }
    }

    func testExplicitReopenCancelsPendingActivation() async {
        let delegate = RecordingAppDelegate()

        activate(delegate)
        _ = delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)
        XCTAssertEqual(delegate.preferencesOpenCount, 1)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1, "The delayed activation must not reopen a window the user can already close")
    }

    func testExplicitReopenAfterUpdateEndsBetweenCallbacksOpensPreferences() async {
        let delegate = RecordingAppDelegate()
        delegate.userInitiatedUpdateSessionInProgress = true

        activate(delegate)
        delegate.userInitiatedUpdateSessionInProgress = false
        _ = delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    private func makeUpdatePreferences() -> (PreferencesVM, UserDefaults) {
        let name = "AppLaunchBehaviorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        return (PreferencesVM(permissionsVM: PermissionsVM(), container: container, updateDefaults: defaults), defaults)
    }

    func testOpeningPreferencesWithoutAnUpdaterDoesNotChooseAnUpdateChannel() {
        let (preferences, defaults) = makeUpdatePreferences()
        XCTAssertFalse(preferences.isUpdateUIInProgress)
        XCTAssertNil(defaults.object(forKey: UpdateChannelSettings.preferenceKey))
    }

    func testRejectedManualCheckPreservesBackgroundSessionActivation() async {
        let (preferences, _) = makeUpdatePreferences()
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        let updater = controller.updater
        // Simulate Sparkle's background session without starting a network request.
        updater.setValue(true, forKey: "startedUpdater")
        updater.setValue(true, forKey: "sessionInProgress")
        updater.setValue(false, forKey: "canCheckForUpdates")
        defer {
            updater.setValue(false, forKey: "sessionInProgress")
            updater.setValue(false, forKey: "startedUpdater")
        }
        preferences.setupAutoUpdate { _, _ in updater }
        preferences.canChecksForUpdates = true // The debounced UI value can lag behind Sparkle.

        let delegate = PreferencesRecordingAppDelegate()
        delegate.preferencesVM = preferences
        activate(delegate)
        preferences.checkUpdates()
        await waitForActivation()

        XCTAssertFalse(preferences.isUserInitiatedUpdateSessionInProgress)
        XCTAssertEqual(preferences.updateCheckGeneration, 0)
        XCTAssertEqual(delegate.preferencesOpenCount, 1, "A rejected request must not cancel an ordinary activation")

        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 2, "The background session must keep allowing ordinary activation")
    }

    func testScheduledUpdateDialogActivationDoesNotOpenPreferences() async {
        let (preferences, _) = makeUpdatePreferences()
        let delegate = PreferencesRecordingAppDelegate()
        delegate.preferencesVM = preferences

        XCTAssertTrue(
            preferences.updateUserDriverDelegate.responds(
                to: #selector(SPUStandardUserDriverDelegate.standardUserDriverWillHandleShowingUpdate(_:forUpdate:state:))
            )
        )
        XCTAssertTrue(
            preferences.updateUserDriverDelegate.responds(
                to: #selector(SPUStandardUserDriverDelegate.standardUserDriverWillFinishUpdateSession)
            )
        )

        preferences.updateUserDriverDelegate.handleShowingUpdatePresentation(true)
        XCTAssertTrue(preferences.isUpdateUIInProgress)

        activate(delegate)
        await waitForActivation()
        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)

        preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
        XCTAssertFalse(preferences.isUpdateUIInProgress)

        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testScheduledUpdateDialogShownAndDismissedDuringActivationDelayDoesNotOpenPreferences() async {
        let (preferences, _) = makeUpdatePreferences()
        let delegate = PreferencesRecordingAppDelegate()
        delegate.preferencesVM = preferences

        activate(delegate)
        preferences.updateUserDriverDelegate.handleShowingUpdatePresentation(true)
        preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testUpdateModalAlertSuppressesPreferencesUntilDismissed() async {
        let (preferences, _) = makeUpdatePreferences()
        let delegate = PreferencesRecordingAppDelegate()
        delegate.preferencesVM = preferences

        preferences.updateUserDriverDelegate.standardUserDriverWillShowModalAlert()
        XCTAssertTrue(preferences.isUpdateUIInProgress)

        activate(delegate)
        preferences.updateUserDriverDelegate.standardUserDriverDidShowModalAlert()
        await waitForActivation()

        XCTAssertFalse(preferences.isUpdateUIInProgress)
        XCTAssertEqual(delegate.preferencesOpenCount, 0)

        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testUnhandledScheduledUpdateDoesNotSuppressPreferences() async {
        let (preferences, _) = makeUpdatePreferences()
        let delegate = PreferencesRecordingAppDelegate()
        delegate.preferencesVM = preferences

        preferences.updateUserDriverDelegate.handleShowingUpdatePresentation(false)
        XCTAssertFalse(preferences.isUpdateUIInProgress)

        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testUpdateDialogActivationDoesNotOpenPreferences() async {
        let delegate = RecordingAppDelegate()
        delegate.userInitiatedUpdateSessionInProgress = true

        activate(delegate)
        await waitForActivation()
        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testQuicklyDismissingUpdateDialogDoesNotOpenPreferences() async {
        let delegate = RecordingAppDelegate()
        delegate.userInitiatedUpdateSessionInProgress = true

        activate(delegate)
        delegate.userInitiatedUpdateSessionInProgress = false
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testUpdateCheckStartingDuringActivationDelayDoesNotOpenPreferences() async {
        let delegate = RecordingAppDelegate()

        activate(delegate)
        delegate.userInitiatedUpdateSessionInProgress = true
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testUpdateCheckFinishingDuringActivationDelayDoesNotOpenPreferences() async {
        let delegate = RecordingAppDelegate()

        activate(delegate)
        delegate.checkGeneration += 1
        delegate.userInitiatedUpdateSessionInProgress = true
        delegate.userInitiatedUpdateSessionInProgress = false
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testOrdinaryActivationAfterUpdateSessionStillOpensPreferences() async {
        let delegate = RecordingAppDelegate()
        delegate.userInitiatedUpdateSessionInProgress = true
        activate(delegate)
        delegate.userInitiatedUpdateSessionInProgress = false

        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 1)
    }

    func testURLDeliveredAfterActivationSuppressesPreferences() async {
        let delegate = RecordingAppDelegate()

        activate(delegate)
        delegate.application(NSApplication.shared, open: [importURL])
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testURLDeliveredBeforeActivationSuppressesPreferences() async {
        let delegate = RecordingAppDelegate()
        delegate.application(NSApplication.shared, open: [importURL])

        activate(delegate)
        activate(delegate)
        await waitForActivation()

        XCTAssertEqual(delegate.preferencesOpenCount, 0)
    }

    func testURLSuppressionExpiresAndDoesNotSuppressEarlierActivations() {
        let actionAt = Date(timeIntervalSinceReferenceDate: 1_000_000)
        XCTAssertFalse(AppDelegate.shouldSuppressPreferences(lastURLActionAt: nil, now: actionAt))
        XCTAssertFalse(AppDelegate.shouldSuppressPreferences(lastURLActionAt: actionAt, now: actionAt.addingTimeInterval(-1)))
        XCTAssertTrue(AppDelegate.shouldSuppressPreferences(lastURLActionAt: actionAt, now: actionAt))
        XCTAssertTrue(AppDelegate.shouldSuppressPreferences(lastURLActionAt: actionAt, now: actionAt.addingTimeInterval(1.999)))
        XCTAssertFalse(AppDelegate.shouldSuppressPreferences(lastURLActionAt: actionAt, now: actionAt.addingTimeInterval(2)))
        XCTAssertFalse(AppDelegate.shouldSuppressPreferences(lastURLActionAt: actionAt, now: actionAt.addingTimeInterval(60)))
    }

    func testAppMenuHasNoEmptySubmenusOrDuplicateKeyEquivalents() {
        let menu = AppMenu(title: "")
        XCTAssertEqual(menu.items.count, 5)

        for topItem in menu.items {
            guard let submenu = topItem.submenu else {
                XCTFail("Expected submenu for \(topItem.title)")
                continue
            }
            XCTAssertFalse(submenu.items.isEmpty, "Submenu \(submenu.title) must not be empty")

            var seenShortcuts = Set<String>()
            for item in submenu.items where !item.isSeparatorItem && !item.keyEquivalent.isEmpty {
                let signature = "\(item.keyEquivalent)|\(item.keyEquivalentModifierMask.rawValue)"
                XCTAssertTrue(
                    seenShortcuts.insert(signature).inserted,
                    "Duplicate shortcut \(signature) in submenu \(submenu.title)"
                )
            }
        }

        let mainSubmenu = menu.items[0].submenu
        let hideOthers = mainSubmenu?.items.first { $0.action == #selector(NSApplication.hideOtherApplications(_:)) }
        XCTAssertNil(hideOthers?.target)

        let fileSubmenu = menu.items[1].submenu
        XCTAssertEqual(fileSubmenu?.items.count, 1)
        XCTAssertEqual(fileSubmenu?.items.first?.action, #selector(NSWindow.performClose(_:)))

        let windowItems = menu.windowMenuSubmenu.items
        let minimize = windowItems.first { $0.action == #selector(NSWindow.miniaturize(_:)) }
        let bringAllToFront = windowItems.first { $0.action == #selector(NSApplication.arrangeInFront(_:)) }
        XCTAssertEqual(minimize?.keyEquivalent, "m")
        XCTAssertEqual(bringAllToFront?.keyEquivalent, "")
    }

    func testEditMenuCanUndoAndRedoThroughTheWindow() throws {
        let menu = AppMenu(title: "")
        let commands = menu.items.compactMap(\.submenu).flatMap(\.items).filter { $0.keyEquivalent == "z" }
        let undo = try XCTUnwrap(commands.first { $0.keyEquivalentModifierMask == .command })
        let redo = try XCTUnwrap(commands.first { $0.keyEquivalentModifierMask == [.command, .shift] })
        XCTAssertNil(undo.target)
        XCTAssertNil(redo.target)

        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        let manager = try XCTUnwrap(window.undoManager)
        var value = 1
        manager.registerUndo(withTarget: window) { window in
            value = 0
            window.undoManager?.registerUndo(withTarget: window) { _ in value = 1 }
        }

        XCTAssertTrue(window.tryToPerform(try XCTUnwrap(undo.action), with: undo))
        XCTAssertEqual(value, 0)
        XCTAssertTrue(window.tryToPerform(try XCTUnwrap(redo.action), with: redo))
        XCTAssertEqual(value, 1)
    }

    func testPreferencesWindowSavedFrameDetection() {
        let suiteName = "AppLaunchBehaviorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(PreferencesWindowController.hasSavedWindowFrame(in: defaults))

        defaults.set("100 100 840 640 0 0 1920 1080 ", forKey: "NSWindow Frame \(PreferencesWindowController.frameAutosaveName)")
        XCTAssertTrue(PreferencesWindowController.hasSavedWindowFrame(in: defaults))
    }

    func testPreferencesRestoresRulesListWidthInBothLayoutDirections() {
        for direction in [NSUserInterfaceLayoutDirection.leftToRight, .rightToLeft] {
            let controller = PreferencesSplitViewController()
            controller.splitView.userInterfaceLayoutDirection = direction
            let sidebar = NSSplitViewItem(sidebarWithViewController: NSViewController())
            sidebar.canCollapse = false
            sidebar.minimumThickness = 200
            sidebar.maximumThickness = 200
            let list = NSSplitViewItem(contentListWithViewController: NSViewController())
            list.canCollapse = false
            list.minimumThickness = 220
            let detail = NSSplitViewItem(viewController: NSViewController())
            detail.minimumThickness = 265
            for item in [sidebar, list, detail] {
                item.viewController.view = NSView()
                controller.addSplitViewItem(item)
            }
            let window = NSWindow(contentViewController: controller)
            window.setContentSize(NSSize(width: 840, height: 640))
            window.layoutIfNeeded()

            let restoredWidth = controller.restoreRulesListWidth(304)
            window.layoutIfNeeded()

            XCTAssertEqual(controller.splitView.arrangedSubviews[1].frame.width, 304, "Layout direction \(direction)")
            XCTAssertEqual(restoredWidth, 304)
        }
    }

    func testCursorLagFixRequiresRebootOnlyOnSuccess() {
        XCTAssertTrue(CursorLagFixView.shouldRequireReboot(exitCode: 0))
        XCTAssertFalse(CursorLagFixView.shouldRequireReboot(exitCode: 1))
        XCTAssertFalse(CursorLagFixView.shouldRequireReboot(exitCode: -128))
    }

    private var importURL: URL {
        URL(string: "inputsourcepro://import?path=/tmp/settings.json&silent=true")!
    }

    private func activate(_ delegate: AppDelegate) {
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
    }

    private func waitForActivation() async {
        let finished = expectation(description: "Activation grace period elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + AppDelegate.urlActivationGrace + 0.1) {
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 2)
    }
}

@MainActor
private class PreferencesRecordingAppDelegate: AppDelegate {
    private(set) var preferencesOpenCount = 0
    var simulatedTime = Date(timeIntervalSinceReferenceDate: 1_000_000)

    override var activationTime: Date { simulatedTime }

    override func openPreferences() {
        preferencesOpenCount += 1
    }
}

@MainActor
private final class RecordingAppDelegate: PreferencesRecordingAppDelegate {
    var userInitiatedUpdateSessionInProgress = false
    var checkGeneration = 0

    override var isUpdateUIInProgress: Bool {
        userInitiatedUpdateSessionInProgress
    }

    override var updateCheckGeneration: Int {
        checkGeneration
    }
}
