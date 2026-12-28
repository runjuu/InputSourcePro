import CoreData
import Sparkle
import XCTest
@testable import Input_Source_Pro

@MainActor
final class UpdateChannelTests: XCTestCase {
    func testStableInstallPersistsStableChoiceAcrossBetaUpgrade() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let stable = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        XCTAssertFalse(stable.receivesBetaUpdates)
        XCTAssertEqual(stable.feedURL, "https://inputsource.pro/stable/appcast.xml")
        XCTAssertFalse(UpdateChannelSettings(defaults: defaults, isBetaBuild: true).receivesBetaUpdates)
    }

    func testBetaInstallAndExplicitChoiceSurviveRelaunch() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let beta = UpdateChannelSettings(defaults: defaults, isBetaBuild: true)
        XCTAssertTrue(beta.receivesBetaUpdates)
        XCTAssertEqual(beta.feedURL, "https://inputsource.pro/beta/appcast.xml")
        beta.receivesBetaUpdates = false
        XCTAssertEqual(beta.feedURL, "https://inputsource.pro/stable/appcast.xml")
        XCTAssertFalse(UpdateChannelSettings(defaults: defaults, isBetaBuild: true).receivesBetaUpdates)
        beta.receivesBetaUpdates = true
        XCTAssertTrue(UpdateChannelSettings(defaults: defaults, isBetaBuild: false).receivesBetaUpdates)
    }

    private func preserveUpdateDefaults() throws {
        let defaults = UserDefaults.standard
        let domain = defaults.persistentDomain(forName: try XCTUnwrap(Bundle.main.bundleIdentifier))
        let keys = [
            "SUEnableAutomaticChecks",
            "SUScheduledCheckInterval",
            "SUAutomaticallyUpdate",
            UpdateChannelSettings.preferenceKey,
            UpdateChannelSettings.autoRestartPreferenceKey,
            UpdateChannelSettings.silentRestartTimestampKey,
        ]
        addTeardownBlock {
            for key in keys {
                defaults.set(domain?[key], forKey: key)
            }
        }
    }

    private func makeStoppedUpdater() throws -> (PreferencesVM, SPUUpdater) {
        try preserveUpdateDefaults()
        UserDefaults.standard.set(true, forKey: UpdateChannelSettings.preferenceKey)
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        let preferences = PreferencesVM(permissionsVM: PermissionsVM(), container: container)
        preferences.setupAutoUpdate(startingUpdater: false)
        return (preferences, try XCTUnwrap(preferences.updaterController?.updater))
    }

    func testEnablingWeeklyChecksFromManualShowsSparklesActualSchedule() throws {
        let (preferences, updater) = try makeStoppedUpdater()
        preferences.setUpdateCheckFrequency(.daily)
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertEqual(preferences.updateCheckFrequency, .manual)
        XCTAssertFalse(updater.automaticallyChecksForUpdates)
        preferences.setUpdateCheckFrequency(.weekly)
        XCTAssertTrue(updater.automaticallyChecksForUpdates)
        XCTAssertEqual(updater.updateCheckInterval, TimeInterval(UpdateCheckFrequency.weekly.rawValue))
        XCTAssertEqual(preferences.updateCheckFrequency, .weekly)
        updater.updateCheckInterval = TimeInterval(UpdateCheckFrequency.monthly.rawValue)
        XCTAssertEqual(preferences.updateCheckFrequency, .monthly)
    }

    func testUndoAndRedoUpdateFrequencyRestoreManualAndExactInterval() throws {
        let (preferences, updater) = try makeStoppedUpdater()
        let customInterval: TimeInterval = 172800
        updater.updateCheckInterval = customInterval
        updater.automaticallyChecksForUpdates = false
        XCTAssertFalse(preferences.undoManager.canUndo)
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertFalse(preferences.undoManager.canUndo)

        preferences.setUpdateCheckFrequency(.weekly)
        preferences.undoManager.undo()
        XCTAssertEqual(preferences.updateCheckFrequency, .manual)
        XCTAssertFalse(updater.automaticallyChecksForUpdates)
        XCTAssertEqual(updater.updateCheckInterval, customInterval)

        preferences.undoManager.redo()
        XCTAssertEqual(preferences.updateCheckFrequency, .weekly)
        XCTAssertTrue(updater.automaticallyChecksForUpdates)
        XCTAssertEqual(updater.updateCheckInterval, 604800)
    }

    func testBetaToggleUndoAndRedoPersistTheSelectedChannel() throws {
        let (preferences, _) = try makeStoppedUpdater()
        XCTAssertTrue(preferences.receivesBetaUpdates)
        preferences.receivesBetaUpdates = true
        XCTAssertFalse(preferences.undoManager.canUndo)

        preferences.receivesBetaUpdates = false
        XCTAssertFalse(UpdateChannelSettings().receivesBetaUpdates)
        preferences.undoManager.undo()
        XCTAssertTrue(preferences.receivesBetaUpdates)
        XCTAssertTrue(UpdateChannelSettings().receivesBetaUpdates)
        preferences.undoManager.redo()
        XCTAssertFalse(preferences.receivesBetaUpdates)
        XCTAssertFalse(UpdateChannelSettings().receivesBetaUpdates)
    }

    func testManualChecksRejectOnlyBackgroundRequestsAfterFeedChange() throws {
        try preserveUpdateDefaults()
        let channel = UpdateChannelSettings()
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: channel, userDriverDelegate: nil
        )
        let updater = controller.updater
        channel.receivesBetaUpdates.toggle()
        updater.automaticallyChecksForUpdates = false
        XCTAssertThrowsError(try channel.updater(updater, mayPerform: .updatesInBackground))
        XCTAssertEqual(channel.status, .unchecked)
        try channel.updater(updater, mayPerform: .updates)
        XCTAssertEqual(channel.status, .checking)
        channel.updater(updater, didAbortWithError: URLError(.cancelled))
        updater.automaticallyChecksForUpdates = true
        try channel.updater(updater, mayPerform: .updatesInBackground)
        XCTAssertEqual(channel.status, .checking)
    }

    func testUpdateStatusRequiresACompletedCheckForTheSelectedFeed() throws {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let channel = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        let delegate: any SPUUpdaterDelegate = channel
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: delegate, userDriverDelegate: nil
        )
        let updater = controller.updater
        XCTAssertEqual(channel.status, .unchecked)
        try channel.updater(updater, mayPerform: .updates)
        XCTAssertEqual(channel.status, .checking)
        delegate.updater?(updater, didAbortWithError: URLError(.notConnectedToInternet))
        XCTAssertEqual(channel.status, .unchecked)

        let incompatible = NSError(domain: SUSparkleErrorDomain, code: 0, userInfo: [
            SPUNoUpdateFoundReasonKey: SPUNoUpdateFoundReason.systemIsTooOld.rawValue,
        ])
        try channel.updater(updater, mayPerform: .updates)
        delegate.updaterDidNotFindUpdate?(updater, error: incompatible)
        XCTAssertEqual(channel.status, .unchecked)

        let latest = NSError(domain: SUSparkleErrorDomain, code: 0, userInfo: [
            SPUNoUpdateFoundReasonKey: SPUNoUpdateFoundReason.onLatestVersion.rawValue,
        ])
        try channel.updater(updater, mayPerform: .updates)
        delegate.updaterDidNotFindUpdate?(updater, error: latest)
        delegate.updater?(updater, didAbortWithError: latest)
        XCTAssertEqual(channel.status, .upToDate)

        channel.receivesBetaUpdates = true
        XCTAssertEqual(channel.status, .unchecked)
        try channel.updater(updater, mayPerform: .updates)
        channel.receivesBetaUpdates = false
        delegate.updaterDidNotFindUpdate?(updater, error: latest)
        XCTAssertEqual(channel.status, .unchecked)
    }

    func testAutoRestartDefaultsToOffAndPersistsAcrossRelaunch() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        XCTAssertFalse(settings.automaticallyRestartsAfterUpdate)

        settings.automaticallyRestartsAfterUpdate = true
        XCTAssertTrue(UpdateChannelSettings(defaults: defaults, isBetaBuild: false).automaticallyRestartsAfterUpdate)

        settings.automaticallyRestartsAfterUpdate = false
        XCTAssertFalse(UpdateChannelSettings(defaults: defaults, isBetaBuild: false).automaticallyRestartsAfterUpdate)
    }

    func testAutoRestartUndoAndRedoPersistChoice() throws {
        let (preferences, _) = try makeStoppedUpdater()
        UserDefaults.standard.set(false, forKey: UpdateChannelSettings.autoRestartPreferenceKey)
        XCTAssertFalse(preferences.automaticallyRestartsAfterUpdate)
        preferences.automaticallyRestartsAfterUpdate = false
        XCTAssertFalse(preferences.undoManager.canUndo)

        preferences.automaticallyRestartsAfterUpdate = true
        XCTAssertTrue(UpdateChannelSettings().automaticallyRestartsAfterUpdate)
        preferences.undoManager.undo()
        XCTAssertFalse(preferences.automaticallyRestartsAfterUpdate)
        XCTAssertFalse(UpdateChannelSettings().automaticallyRestartsAfterUpdate)
        preferences.undoManager.redo()
        XCTAssertTrue(preferences.automaticallyRestartsAfterUpdate)
        XCTAssertTrue(UpdateChannelSettings().automaticallyRestartsAfterUpdate)
    }

    func testAutomaticallyDownloadsUpdatesTracksSparkleAndSupportsUndoRedo() throws {
        let (preferences, updater) = try makeStoppedUpdater()
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = false
        preferences.resetUndoHistory()

        XCTAssertFalse(preferences.automaticallyDownloadsUpdates)
        XCTAssertFalse(preferences.canAutomaticallyRestartAfterUpdate)

        preferences.setAutomaticallyDownloadsUpdates(true)
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
        XCTAssertTrue(preferences.automaticallyDownloadsUpdates)
        XCTAssertTrue(preferences.canAutomaticallyRestartAfterUpdate)

        preferences.undoManager.undo()
        XCTAssertFalse(updater.automaticallyDownloadsUpdates)
        XCTAssertFalse(preferences.automaticallyDownloadsUpdates)
        XCTAssertFalse(preferences.canAutomaticallyRestartAfterUpdate)

        preferences.undoManager.redo()
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
        XCTAssertTrue(preferences.automaticallyDownloadsUpdates)

        // Switching frequency to manual disables auto-download and auto-restart availability.
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertFalse(preferences.automaticallyDownloadsUpdates)
        XCTAssertFalse(preferences.canAutomaticallyRestartAfterUpdate)
    }

    func testSilentRestartMarkerIsOneShotAndRespectsValidityWindow() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        let markedAt = Date(timeIntervalSinceReferenceDate: 1_000_000)

        XCTAssertFalse(settings.consumeSilentUpdateRestart(now: markedAt))

        settings.markSilentUpdateRestart(now: markedAt)
        XCTAssertTrue(settings.consumeSilentUpdateRestart(now: markedAt.addingTimeInterval(30)))
        XCTAssertFalse(settings.consumeSilentUpdateRestart(now: markedAt.addingTimeInterval(31)), "Marker must be consumed only once")

        settings.markSilentUpdateRestart(now: markedAt)
        XCTAssertFalse(
            settings.consumeSilentUpdateRestart(now: markedAt.addingTimeInterval(UpdateChannelSettings.silentRestartValidityWindow + 1)),
            "Stale marker must expire"
        )

        settings.markSilentUpdateRestart(now: markedAt)
        XCTAssertTrue(
            settings.consumeSilentUpdateRestart(now: markedAt.addingTimeInterval(-30)),
            "Small backward clock skew should be tolerated"
        )

        settings.markSilentUpdateRestart(now: markedAt)
        XCTAssertFalse(
            settings.consumeSilentUpdateRestart(now: markedAt.addingTimeInterval(-(UpdateChannelSettings.silentRestartFutureClockSkewTolerance + 1))),
            "Far-future marker must be rejected"
        )
    }

    func testUpdateChannelSettingsRespondsToSparkleAutoInstallDelegateSelectors() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        XCTAssertTrue(
            settings.responds(
                to: #selector(SPUUpdaterDelegate.updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:))
            )
        )
        XCTAssertTrue(
            settings.responds(
                to: #selector(SPUUpdaterDelegate.updater(_:didFinishUpdateCycleFor:error:))
            )
        )
    }

    func testAutomaticRestartCoordinatorReturnsFalseWhenDisabled() {
        var installCount = 0
        var markedDates: [Date] = []
        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5,
            pollInterval: 60,
            secondsSinceLastInput: { 10 },
            canRestartNow: { true },
            isAutoRestartEnabled: { false },
            onWillTriggerSilentRestart: { markedDates.append($0) }
        )

        let handled = coordinator.scheduleInstall { installCount += 1 }

        XCTAssertFalse(handled)
        XCTAssertFalse(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)
        XCTAssertTrue(markedDates.isEmpty)
    }

    func testAutomaticRestartCoordinatorWaitsUntilIdleAndSafeBeforeInstalling() {
        var autoRestartEnabled = true
        var safeToRestart = false
        var idleSeconds: TimeInterval = 1
        var installCount = 0
        var markedDates: [Date] = []
        let fixedNow = Date(timeIntervalSinceReferenceDate: 2_000_000)

        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5,
            pollInterval: 60,
            now: { fixedNow },
            secondsSinceLastInput: { idleSeconds },
            canRestartNow: { safeToRestart },
            isAutoRestartEnabled: { autoRestartEnabled },
            onWillTriggerSilentRestart: { markedDates.append($0) }
        )
        defer { coordinator.cancel() }

        XCTAssertTrue(coordinator.scheduleInstall { installCount += 1 })
        XCTAssertTrue(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)

        // Safe, but still actively receiving user input.
        safeToRestart = true
        coordinator.attemptInstallIfReady()
        XCTAssertTrue(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)

        // Idle, but Preferences or helper became busy again.
        idleSeconds = 6
        safeToRestart = false
        coordinator.attemptInstallIfReady()
        XCTAssertTrue(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)

        // Both safe and idle: marks silent restart and installs once.
        safeToRestart = true
        coordinator.attemptInstallIfReady()
        XCTAssertFalse(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 1)
        XCTAssertEqual(markedDates, [fixedNow])

        // Re-polling after completion does not trigger again.
        autoRestartEnabled = true
        coordinator.attemptInstallIfReady()
        XCTAssertEqual(installCount, 1)
    }

    func testAutomaticRestartCoordinatorCancelsPendingInstallWhenTurnedOff() {
        var autoRestartEnabled = true
        var idleSeconds: TimeInterval = 0
        var installCount = 0

        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5,
            pollInterval: 60,
            secondsSinceLastInput: { idleSeconds },
            canRestartNow: { true },
            isAutoRestartEnabled: { autoRestartEnabled },
            onWillTriggerSilentRestart: { _ in }
        )

        XCTAssertTrue(coordinator.scheduleInstall { installCount += 1 })
        XCTAssertTrue(coordinator.hasPendingInstall)

        autoRestartEnabled = false
        idleSeconds = 10
        coordinator.attemptInstallIfReady()

        XCTAssertFalse(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)
    }
}
