import Combine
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

    // Even a stopped Sparkle updater observes and writes its host bundle's
    // defaults. Give every fixture its own domain, including for relaunch.
    private func makeUpdateHost() throws -> (Bundle, UserDefaults) {
        let id = "UpdateChannelTests.\(UUID().uuidString)"
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).bundle")
        let contents = location.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults(suiteName: id)?.removePersistentDomain(forName: id)
            try FileManager.default.removeItem(at: location)
        }
        let info = ["CFBundleIdentifier": id, "CFBundleName": "Test Host", "CFBundleVersion": "1"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        return try (XCTUnwrap(Bundle(url: location)), XCTUnwrap(UserDefaults(suiteName: id)))
    }

    private func makeStoppedUpdater() throws -> (PreferencesVM, SPUUpdater, UserDefaults) {
        let (host, defaults) = try makeUpdateHost()
        defaults.set(true, forKey: UpdateChannelSettings.preferenceKey)
        defaults.set(false, forKey: UpdateChannelSettings.autoRestartPreferenceKey)
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        let preferences = PreferencesVM(permissionsVM: PermissionsVM(), container: container, updateDefaults: defaults)
        preferences.setupAutoUpdate { channel, driver in
            SPUUpdater(
                hostBundle: host, applicationBundle: .main,
                userDriver: SPUStandardUserDriver(hostBundle: host, delegate: driver), delegate: channel
            )
        }
        return (preferences, try XCTUnwrap(preferences.updater), defaults)
    }

    func testEnablingWeeklyChecksFromManualShowsSparklesActualSchedule() throws {
        let keys = ["SUEnableAutomaticChecks", "SUScheduledCheckInterval"]
        func appSchedule() -> [NSNumber?] {
            keys.map { UserDefaults.standard.object(forKey: $0) as? NSNumber }
        }
        let initial = appSchedule()
        let (preferences, updater, _) = try makeStoppedUpdater()
        preferences.setUpdateCheckFrequency(.daily)
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertEqual(preferences.updateCheckFrequency, .manual)
        XCTAssertFalse(updater.automaticallyChecksForUpdates)
        XCTAssertEqual(appSchedule(), initial, "The test updater must leave the app’s schedule alone")
        preferences.setUpdateCheckFrequency(.weekly)
        XCTAssertTrue(updater.automaticallyChecksForUpdates)
        XCTAssertEqual(updater.updateCheckInterval, TimeInterval(UpdateCheckFrequency.weekly.rawValue))
        XCTAssertEqual(preferences.updateCheckFrequency, .weekly)
        XCTAssertEqual(appSchedule(), initial)
        let reopened = SPUUpdater(
            hostBundle: updater.hostBundle, applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: updater.hostBundle, delegate: nil), delegate: nil
        )
        XCTAssertTrue(reopened.automaticallyChecksForUpdates)
        XCTAssertEqual(reopened.updateCheckInterval, TimeInterval(UpdateCheckFrequency.weekly.rawValue))
        updater.updateCheckInterval = TimeInterval(UpdateCheckFrequency.monthly.rawValue)
        XCTAssertEqual(preferences.updateCheckFrequency, .monthly)
    }

    func testManualScheduleSuspendsAutomaticDownloadsAndRestartsUntilChecksResume() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        preferences.setUpdateCheckFrequency(.weekly)
        preferences.automaticallyDownloadsUpdates = true
        preferences.automaticallyRestartsAfterUpdate = true
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
        XCTAssertTrue(preferences.canAutomaticallyRestartAfterUpdate)

        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertFalse(preferences.automaticallyDownloadsUpdates)
        XCTAssertFalse(preferences.canAutomaticallyRestartAfterUpdate)

        preferences.setUpdateCheckFrequency(.daily)
        XCTAssertTrue(preferences.automaticallyDownloadsUpdates)
        XCTAssertTrue(preferences.canAutomaticallyRestartAfterUpdate)
        XCTAssertTrue(preferences.automaticallyRestartsAfterUpdate)

        updater.automaticallyDownloadsUpdates = false
        XCTAssertFalse(preferences.automaticallyDownloadsUpdates)
        XCTAssertFalse(preferences.canAutomaticallyRestartAfterUpdate)
    }

    func testAutomaticDownloadUndoAndRedoChangeSparklesPreference() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = false
        XCTAssertFalse(preferences.undoManager.canUndo)
        preferences.automaticallyDownloadsUpdates = false
        XCTAssertFalse(preferences.undoManager.canUndo)

        preferences.automaticallyDownloadsUpdates = true
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
        preferences.undoManager.undo()
        XCTAssertFalse(updater.automaticallyDownloadsUpdates)
        preferences.undoManager.redo()
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
    }

    func testAutomaticRestartUndoAndRedoPersistTheChoice() throws {
        let key = UpdateChannelSettings.autoRestartPreferenceKey
        let initial = UserDefaults.standard.object(forKey: key) as? NSNumber
        let (preferences, updater, defaults) = try makeStoppedUpdater()
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = true
        preferences.automaticallyRestartsAfterUpdate = false
        XCTAssertFalse(preferences.undoManager.canUndo)

        preferences.automaticallyRestartsAfterUpdate = true
        XCTAssertTrue(UpdateChannelSettings(defaults: defaults).automaticallyRestartsAfterUpdate)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? NSNumber, initial)
        preferences.undoManager.undo()
        XCTAssertFalse(UpdateChannelSettings(defaults: defaults).automaticallyRestartsAfterUpdate)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? NSNumber, initial)
        preferences.undoManager.redo()
        XCTAssertTrue(UpdateChannelSettings(defaults: defaults).automaticallyRestartsAfterUpdate)
    }

    func testUndoAndRedoUpdateFrequencyRestoreManualAndExactInterval() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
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
        let key = UpdateChannelSettings.preferenceKey
        let initial = UserDefaults.standard.object(forKey: key) as? NSNumber
        let (preferences, _, defaults) = try makeStoppedUpdater()
        XCTAssertTrue(preferences.receivesBetaUpdates)
        preferences.receivesBetaUpdates = true
        XCTAssertFalse(preferences.undoManager.canUndo)

        preferences.receivesBetaUpdates = false
        XCTAssertFalse(UpdateChannelSettings(defaults: defaults).receivesBetaUpdates)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? NSNumber, initial)
        preferences.undoManager.undo()
        XCTAssertTrue(preferences.receivesBetaUpdates)
        XCTAssertTrue(UpdateChannelSettings(defaults: defaults).receivesBetaUpdates)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? NSNumber, initial)
        preferences.undoManager.redo()
        XCTAssertFalse(preferences.receivesBetaUpdates)
        XCTAssertFalse(UpdateChannelSettings(defaults: defaults).receivesBetaUpdates)
    }

    func testManualChecksRejectOnlyBackgroundRequestsAfterFeedChange() throws {
        let (host, defaults) = try makeUpdateHost()
        let channel = UpdateChannelSettings(defaults: defaults)
        let updater = SPUUpdater(
            hostBundle: host, applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: host, delegate: nil), delegate: channel
        )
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

    func testChangingFeedsThenOptingOutRejectsOnlyBackgroundChecks() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        let updater = InMemoryUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil),
            delegate: settings
        )
        XCTAssertTrue(settings.responds(to: #selector(SPUUpdaterDelegate.updater(_:mayPerform:))))
        XCTAssertEqual(settings.feedURLString(for: updater), "https://inputsource.pro/stable/appcast.xml")
        XCTAssertNoThrow(try settings.updater(updater, mayPerform: .updatesInBackground))

        settings.receivesBetaUpdates = true
        updater.automaticallyChecksForUpdates = false
        XCTAssertEqual(settings.feedURLString(for: updater), "https://inputsource.pro/beta/appcast.xml")
        XCTAssertThrowsError(try settings.updater(updater, mayPerform: .updatesInBackground))
        XCTAssertNoThrow(try settings.updater(updater, mayPerform: .updates))
        XCTAssertNoThrow(try settings.updater(updater, mayPerform: .updateInformation))

        updater.automaticallyChecksForUpdates = true
        XCTAssertNoThrow(try settings.updater(updater, mayPerform: .updatesInBackground))
    }

    private func makeBetaOffer() throws -> (UpdateChannelSettings, InMemoryUpdater, SUAppcastItem) {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: true)
        let updater = InMemoryUpdater(
            hostBundle: .main,
            applicationBundle: .main,
            userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil),
            delegate: settings
        )
        return (settings, updater, try makeBetaItem())
    }

    private func makeBetaItem() throws -> SUAppcastItem {
        try XCTUnwrap(SUAppcastItem(dictionary: [
            "sparkle:version": String(Bundle.main.buildVersion + 1),
            "sparkle:shortVersionString": "Beta",
            "enclosure": ["url": "https://example.invalid/beta.dmg", "length": "10"]
        ]))
    }

    private func makeStableItem(buildOffset: Int = 1) throws -> SUAppcastItem {
        try XCTUnwrap(SUAppcastItem(dictionary: [
            "sparkle:version": String(Bundle.main.buildVersion + buildOffset),
            "sparkle:shortVersionString": "2.13.0",
            "enclosure": ["url": "https://example.invalid/stable.dmg", "length": "10"]
        ]))
    }

    func testAutomaticDownloadRechecksPreferencesAfterLoadingTheFeed() throws {
        let (settings, updater, beta) = try makeBetaOffer()
        let stable = try makeStableItem()
        XCTAssertTrue(settings.responds(to: #selector(SPUUpdaterDelegate.updater(_:shouldProceedWithUpdate:updateCheck:))))

        try settings.updater(updater, mayPerform: .updatesInBackground)
        XCTAssertEqual(settings.status, .checking)
        settings.receivesBetaUpdates = false
        XCTAssertThrowsError(try settings.updater(updater, shouldProceedWithUpdate: beta, updateCheck: .updatesInBackground))
        XCTAssertNoThrow(try settings.updater(updater, shouldProceedWithUpdate: stable, updateCheck: .updatesInBackground))
        settings.updater(updater, didFindValidUpdate: stable)
        XCTAssertEqual(settings.status, .unchecked, "An offer from the old feed must not update the Settings badge")

        updater.automaticallyChecksForUpdates = false
        XCTAssertThrowsError(try settings.updater(updater, shouldProceedWithUpdate: stable, updateCheck: .updatesInBackground))
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = false
        XCTAssertThrowsError(try settings.updater(updater, shouldProceedWithUpdate: stable, updateCheck: .updatesInBackground))
        XCTAssertNoThrow(try settings.updater(updater, shouldProceedWithUpdate: stable, updateCheck: .updates))
        XCTAssertNoThrow(try settings.updater(updater, shouldProceedWithUpdate: stable, updateCheck: .updateInformation))

        // A fresh check with downloads already disabled only presents an update.
        try settings.updater(updater, mayPerform: .updatesInBackground)
        XCTAssertNoThrow(try settings.updater(updater, shouldProceedWithUpdate: stable, updateCheck: .updatesInBackground))
        settings.updater(updater, didFindValidUpdate: stable)
        XCTAssertEqual(settings.status, .available("2.13.0"))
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

    func testManualChecksDuringStableDownloadWarnOnlyOnceStagedAndClearOnFailure() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let settings = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let stable = try makeStableItem()
        preferences.setUpdateCheckFrequency(.weekly)
        preferences.automaticallyDownloadsUpdates = true
        preferences.automaticallyRestartsAfterUpdate = true

        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: stable)
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertEqual(preferences.updateStatus, .available("2.13.0"))
        settings.updater(updater, didExtractUpdate: stable)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)
        XCTAssertFalse(settings.updater(updater, willInstallUpdateOnQuit: stable) { XCTFail("Checks are manual") })
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)

        let error = CocoaError(.fileWriteNoPermission)
        settings.updater(updater, didAbortWithError: error)
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: error)
        XCTAssertEqual(preferences.updateStatus, .unchecked)
        preferences.setUpdateCheckFrequency(.weekly)
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertEqual(preferences.updateStatus, .unchecked)
    }

    func testStableOptOutAfterStagingWarnsUntilReenabledOrSkipped() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let settings = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let stable = try makeStableItem()
        preferences.setUpdateCheckFrequency(.weekly)
        preferences.automaticallyDownloadsUpdates = true

        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: stable)
        XCTAssertFalse(settings.updater(updater, willInstallUpdateOnQuit: stable) { XCTFail("Automatic restart is off") })
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        XCTAssertEqual(preferences.updateStatus, .available("2.13.0"))
        preferences.setUpdateCheckFrequency(.manual)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)
        preferences.setUpdateCheckFrequency(.weekly)
        XCTAssertEqual(preferences.updateStatus, .available("2.13.0"))
        preferences.automaticallyDownloadsUpdates = false
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)
        preferences.automaticallyDownloadsUpdates = true
        XCTAssertEqual(preferences.updateStatus, .available("2.13.0"))
        preferences.automaticallyDownloadsUpdates = false

        let state = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.installing)))
        for choice in [SPUUserUpdateChoice.dismiss, .skip] {
            try settings.updater(updater, mayPerform: .updates)
            settings.updater(updater, didFindValidUpdate: stable)
            preferences.updateUserDriverDelegate.standardUserDriverWillHandleShowingUpdate(true, forUpdate: stable, state: state)
            XCTAssertEqual(preferences.updateStatus, .pendingInstall)
            settings.updater(updater, userDidMake: choice, forUpdate: stable, state: state)
            preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
            settings.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
            XCTAssertEqual(preferences.updateStatus, choice == .skip ? .unchecked : .pendingInstall)
        }
        preferences.automaticallyDownloadsUpdates = true
        preferences.automaticallyDownloadsUpdates = false
        XCTAssertEqual(preferences.updateStatus, .unchecked)
    }

    func testFailedInstallerProbeKeepsTheStagedUpdateWarningThroughRetryAndDismissal() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let settings = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let stable = try makeStableItem()
        preferences.setUpdateCheckFrequency(.weekly)
        preferences.automaticallyDownloadsUpdates = true

        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: stable)
        XCTAssertFalse(settings.updater(updater, willInstallUpdateOnQuit: stable) { XCTFail("Restart is off") })
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        preferences.automaticallyDownloadsUpdates = false
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)

        try settings.updater(updater, mayPerform: .updates)
        let error = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.resumeAppcastError.rawValue))
        settings.updater(updater, didAbortWithError: error)
        settings.updater(updater, didFinishUpdateCycleFor: .updates, error: error)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)

        // A connectivity probe failure can also lead to a fresh feed offer.
        let other = try makeStableItem(buildOffset: 2)
        let offer = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.notDownloaded)))
        try settings.updater(updater, mayPerform: .updates)
        settings.updater(updater, didFindValidUpdate: other)
        preferences.updateUserDriverDelegate.standardUserDriverWillHandleShowingUpdate(true, forUpdate: other, state: offer)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)
        settings.updater(updater, userDidMake: .dismiss, forUpdate: other, state: offer)
        preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
        settings.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)

        let state = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.installing)))
        try settings.updater(updater, mayPerform: .updates)
        settings.updater(updater, didFindValidUpdate: stable)
        preferences.updateUserDriverDelegate.standardUserDriverWillHandleShowingUpdate(true, forUpdate: stable, state: state)
        settings.updater(updater, userDidMake: .dismiss, forUpdate: stable, state: state)
        preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
        settings.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)
    }

    func testDisablingAutomaticDownloadsVetoesRestartButKeepsInstallOnQuitWarning() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let settings = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let stable = try makeStableItem()
        preferences.setUpdateCheckFrequency(.weekly)
        preferences.automaticallyDownloadsUpdates = true
        preferences.automaticallyRestartsAfterUpdate = true

        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: stable)
        XCTAssertTrue(settings.updater(updater, willInstallUpdateOnQuit: stable) {})
        preferences.automaticallyDownloadsUpdates = false
        XCTAssertFalse(settings.updaterShouldRelaunchApplication(updater))
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        XCTAssertEqual(preferences.updateStatus, .pendingInstall)
        XCTAssertFalse(preferences.consumeSilentUpdateRestart())
    }

    func testManualStableInstallDoesNotShowAutomaticInstallWarning() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let settings = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let stable = try makeStableItem()
        preferences.setUpdateCheckFrequency(.manual)

        for stage in [SPUUserUpdateStage.downloaded, .installing] {
            let state = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(stage)))
            try settings.updater(updater, mayPerform: .updates)
            settings.updater(updater, didFindValidUpdate: stable)
            preferences.updateUserDriverDelegate.standardUserDriverWillHandleShowingUpdate(true, forUpdate: stable, state: state)
            XCTAssertEqual(preferences.updateStatus, .available("2.13.0"))
            settings.updater(updater, userDidMake: .install, forUpdate: stable, state: state)
            XCTAssertNotEqual(preferences.updateStatus, .pendingInstall)
            preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
            settings.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
        }
    }

    func testResumedBetaOnlyWarnsOnPresentationWhenInstalling() throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let settings = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let beta = try makeBetaItem()
        preferences.receivesBetaUpdates = false

        // A previously downloaded beta may still need authorization before it can install.
        for stage in [SPUUserUpdateStage.downloaded, .installing] {
            let state = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(stage)))
            try settings.updater(updater, mayPerform: .updates)
            settings.updater(updater, didFindValidUpdate: beta)
            XCTAssertEqual(preferences.updateStatus, .unchecked)
            preferences.updateUserDriverDelegate.standardUserDriverWillHandleShowingUpdate(true, forUpdate: beta, state: state)
            XCTAssertEqual(preferences.updateStatus, stage == .installing ? .pendingBeta : .unchecked)
            settings.updater(updater, userDidMake: .dismiss, forUpdate: beta, state: state)
            preferences.updateUserDriverDelegate.standardUserDriverWillFinishUpdateSession()
            settings.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
        }
    }

    private func stageBetaAndOptOut() throws -> (UpdateChannelSettings, InMemoryUpdater, SUAppcastItem) {
        let (settings, updater, beta) = try makeBetaOffer()
        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: beta)
        XCTAssertFalse(settings.updater(updater, willInstallUpdateOnQuit: beta) { XCTFail("Automatic restart is off") })
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        settings.receivesBetaUpdates = false
        XCTAssertEqual(settings.status, .pendingBeta)
        return (settings, updater, beta)
    }

    func testStagedBetaSurvivesNoUpdateAndFeedErrorsAfterFailedInstallerProbe() throws {
        let (settings, updater, _) = try stageBetaAndOptOut()
        let latest = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue), userInfo: [
            SPUNoUpdateFoundReasonKey: SPUNoUpdateFoundReason.onLatestVersion.rawValue,
        ])
        try settings.updater(updater, mayPerform: .updates)
        settings.updaterDidNotFindUpdate(updater, error: latest)
        XCTAssertEqual(settings.status, .pendingBeta)
        settings.updater(updater, didAbortWithError: latest)
        settings.updater(updater, didFinishUpdateCycleFor: .updates, error: latest)
        XCTAssertEqual(settings.status, .pendingBeta)

        try settings.updater(updater, mayPerform: .updates)
        let offline = URLError(.notConnectedToInternet)
        settings.updater(updater, didAbortWithError: offline)
        settings.updater(updater, didFinishUpdateCycleFor: .updates, error: offline)
        XCTAssertEqual(settings.status, .pendingBeta)
    }

    func testStableOffersKeepStagedBetaUntilTheInstallerIsReplaced() throws {
        let (settings, updater, _) = try stageBetaAndOptOut()
        let stable = try makeStableItem(buildOffset: 2)
        let offer = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.notDownloaded)))
        for choice in [SPUUserUpdateChoice.dismiss, .skip, .install] {
            try settings.updater(updater, mayPerform: .updates)
            settings.updater(updater, didFindValidUpdate: stable)
            XCTAssertEqual(settings.status, .pendingBeta)
            settings.updater(updater, userDidMake: choice, forUpdate: stable, state: offer)
            let error = choice == .install ? URLError(.networkConnectionLost) : nil
            if let error { settings.updater(updater, didAbortWithError: error) }
            settings.updater(updater, didFinishUpdateCycleFor: .updates, error: error)
            XCTAssertEqual(settings.status, .pendingBeta)
        }

        let downloaded = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.downloaded)))
        try settings.updater(updater, mayPerform: .updates)
        settings.updater(updater, didFindValidUpdate: stable)
        settings.updater(updater, userDidMake: .install, forUpdate: stable, state: downloaded)
        XCTAssertEqual(settings.status, .pendingBeta)
        let delegate: any SPUUpdaterDelegate = settings
        delegate.updater?(updater, didExtractUpdate: stable)
        XCTAssertEqual(settings.status, .available("2.13.0"))
    }

    func testBackgroundDownloadAwaitingAuthorizationOnlyReplacesBetaWhenInstallerLaunches() throws {
        let (settings, updater, _) = try stageBetaAndOptOut()
        let stable = try makeStableItem()
        let downloaded = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.downloaded)))

        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: stable)
        settings.updater(updater, userDidMake: .install, forUpdate: stable, state: downloaded)
        let error = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationCanceledError.rawValue))
        settings.updater(updater, didAbortWithError: error)
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: error)
        XCTAssertEqual(settings.status, .pendingBeta)

        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: stable)
        settings.updater(updater, userDidMake: .install, forUpdate: stable, state: downloaded)
        updater.automaticallyDownloadsUpdates = false
        settings.updater(updater, didExtractUpdate: stable)
        XCTAssertEqual(settings.status, .available("2.13.0"), "The user authorized this install manually")
    }

    func testResumedInstallerFailureClearsStagedBetaWarning() throws {
        let (settings, updater, beta) = try stageBetaAndOptOut()
        let state = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.installing)))
        try settings.updater(updater, mayPerform: .updates)
        settings.updater(updater, didFindValidUpdate: beta)
        settings.updater(updater, userDidMake: .install, forUpdate: beta, state: state)
        XCTAssertEqual(settings.status, .pendingBeta)
        settings.updater(updater, willInstallUpdate: beta)
        let error = CocoaError(.fileWriteNoPermission)
        settings.updater(updater, didAbortWithError: error)
        settings.updater(updater, didFinishUpdateCycleFor: .updates, error: error)
        XCTAssertEqual(settings.status, .unchecked)
    }

    func testOptOutWarnsAboutInstallOnQuitUntilTheBetaIsSkipped() throws {
        let (settings, updater, beta) = try stageBetaAndOptOut()

        // A feed change may trigger a background check even with automatic checks off.
        updater.automaticallyChecksForUpdates = false
        XCTAssertThrowsError(try settings.updater(updater, mayPerform: .updatesInBackground)) { error in
            settings.updater(updater, didAbortWithError: error)
            settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: error)
        }
        XCTAssertEqual(settings.status, .pendingBeta)

        let delegate: any SPUUpdaterDelegate = settings
        let state = try XCTUnwrap(SPUUserUpdateState(coder: UpdateStageCoder(.installing)))
        for choice in [SPUUserUpdateChoice.dismiss, .skip] {
            try settings.updater(updater, mayPerform: .updates)
            settings.updater(updater, didFindValidUpdate: beta)
            XCTAssertEqual(settings.status, .pendingBeta)
            delegate.updater?(updater, userDidMake: choice, forUpdate: beta, state: state)
            settings.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
            XCTAssertEqual(settings.status, choice == .skip ? .unchecked : .pendingBeta)
        }
        settings.receivesBetaUpdates = true
        settings.receivesBetaUpdates = false
        XCTAssertEqual(settings.status, .unchecked)
    }

    func testOptOutDuringDownloadWarnsOnlyOnceStagedAndClearsOnFailure() throws {
        let (settings, updater, beta) = try makeBetaOffer()
        try settings.updater(updater, mayPerform: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: beta)
        settings.receivesBetaUpdates = false
        XCTAssertEqual(settings.status, .unchecked)
        let delegate: any SPUUpdaterDelegate = settings
        delegate.updater?(updater, didExtractUpdate: beta)
        XCTAssertEqual(settings.status, .pendingBeta)
        XCTAssertFalse(settings.updater(updater, willInstallUpdateOnQuit: beta) { XCTFail("Beta updates are off") })
        XCTAssertEqual(settings.status, .pendingBeta)
        let error = CocoaError(.fileWriteNoPermission)
        settings.updater(updater, didAbortWithError: error)
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: error)
        XCTAssertEqual(settings.status, .unchecked)
    }

    func testOptOutDuringBetaPreparationWarnsUntilInstallerFailure() throws {
        let (settings, updater, beta) = try makeBetaOffer()
        try settings.updater(updater, mayPerform: .updatesInBackground)
        try settings.updater(updater, shouldProceedWithUpdate: beta, updateCheck: .updatesInBackground)
        settings.updater(updater, didFindValidUpdate: beta)
        settings.updater(updater, didExtractUpdate: beta)
        XCTAssertEqual(settings.status, .available("Beta"))
        settings.receivesBetaUpdates = false
        XCTAssertEqual(settings.status, .pendingBeta)

        // Preparation can fail before Sparkle calls willInstallUpdateOnQuit.
        let error = CocoaError(.fileWriteNoPermission)
        settings.updater(updater, didAbortWithError: error)
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: error)
        XCTAssertEqual(settings.status, .unchecked)
    }

    func testBetaOptOutVetoesTheQueuedRestartAndRejectsSubsequentBetaOffers() throws {
        let (settings, updater, item) = try makeBetaOffer()
        settings.automaticallyRestartsAfterUpdate = true
        var resumeCount = 0

        XCTAssertTrue(settings.updater(updater, willInstallUpdateOnQuit: item) { resumeCount += 1 })
        settings.receivesBetaUpdates = false
        XCTAssertEqual(resumeCount, 1)
        XCTAssertFalse(settings.updaterShouldRelaunchApplication(updater))
        settings.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
        XCTAssertEqual(settings.status, .pendingBeta)
        XCTAssertFalse(settings.consumeSilentUpdateRestart(currentBuild: Bundle.main.buildVersion + 1))
        XCTAssertFalse(settings.updater(updater, willInstallUpdateOnQuit: item) { XCTFail("Beta updates are disabled") })
        XCTAssertTrue(settings.restartCoordinator.scheduleInstall(.init(build: 708, isBeta: false)) {})
        settings.restartCoordinator.reset()
    }

    func testUnrelatedLaunchDiscardsSilentRestartMarker() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        settings.markSilentUpdateRestart(build: 707)

        XCTAssertFalse(settings.consumeSilentUpdateRestart(currentBuild: 708))
        XCTAssertFalse(settings.consumeSilentUpdateRestart(currentBuild: 707))
    }

    func testSilentRestartMarkerIsOneShotAndRespectsValidityWindow() {
        let name = "UpdateChannelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = UpdateChannelSettings(defaults: defaults, isBetaBuild: false)
        let markedAt = Date(timeIntervalSinceReferenceDate: 1_000_000)

        XCTAssertFalse(settings.consumeSilentUpdateRestart(currentBuild: 707, now: markedAt))

        settings.markSilentUpdateRestart(build: 707, now: markedAt)
        XCTAssertTrue(settings.consumeSilentUpdateRestart(currentBuild: 707, now: markedAt.addingTimeInterval(30)))
        XCTAssertFalse(settings.consumeSilentUpdateRestart(currentBuild: 707, now: markedAt.addingTimeInterval(31)), "Marker must be consumed only once")

        settings.markSilentUpdateRestart(build: 707, now: markedAt)
        XCTAssertFalse(
            settings.consumeSilentUpdateRestart(currentBuild: 707, now: markedAt.addingTimeInterval(UpdateChannelSettings.silentRestartValidityWindow + 1)),
            "Stale marker must expire"
        )

        settings.markSilentUpdateRestart(build: 707, now: markedAt)
        XCTAssertTrue(
            settings.consumeSilentUpdateRestart(currentBuild: 707, now: markedAt.addingTimeInterval(-30)),
            "Small backward clock skew should be tolerated"
        )

        settings.markSilentUpdateRestart(build: 707, now: markedAt)
        XCTAssertFalse(
            settings.consumeSilentUpdateRestart(currentBuild: 707, now: markedAt.addingTimeInterval(-(UpdateChannelSettings.silentRestartFutureClockSkewTolerance + 1))),
            "Far-future marker must be rejected"
        )
    }

    func testSilentRestartPreservesKeyboardOnlyOnceForAnActualUpgrade() throws {
        let (preferences, _, defaults) = try makeStoppedUpdater()
        let channel = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let build = 707
        let focus = SilentUpdateFocus(pid: 123, context: "opaque")
        preferences.focusForSilentRestart = { focus }
        var preserved: [SilentUpdateFocus] = []
        for priorBuild in [0, build, build + 1, build - 1] {
            channel.markSilentUpdateRestart(build: build)
            XCTAssertTrue(channel.consumeSilentUpdateRestart(currentBuild: build, previousBuild: priorBuild) {
                preserved.append($0)
            })
            XCTAssertNil(defaults.dictionary(forKey: UpdateChannelSettings.silentRestartKey))
            XCTAssertFalse(channel.consumeSilentUpdateRestart(currentBuild: build, previousBuild: priorBuild) {
                preserved.append($0)
            })
            XCTAssertEqual(preserved, priorBuild == build - 1 ? [focus] : [])
        }
    }

    func testSilentRestartKeepsTheLiveFunctionKeyOverrideUntilTheNextSwitch() async {
        let app = SilentUpdateFocus(pid: 123, context: "editor")
        let other = SilentUpdateFocus(pid: 456, context: "other")
        let provisional = SilentUpdateFocus(pid: app.pid, context: "unresolved")
        for initial in [app, provisional] {
            let apps = CurrentValueSubject<SilentUpdateFocus?, Never>(initial)
            let defaults = CurrentValueSubject<FKeyMode, Never>(.mediaKeys)
            var current: FKeyMode?
            var writes: [FKeyMode] = []
            let observation = IndicatorVM.watchFunctionKeyMode(
                apps: apps.eraseToAnyPublisher(), defaults: defaults.eraseToAnyPublisher(),
                focusBeforeUpdate: app, resolvedFocus: { $0 == provisional ? nil : $0 },
                preserve: { current = .mediaKeys },
                apply: { focus in
                    let rule: FKeyMode = focus == app ? .functionKeys : .mediaKeys
                    if current != rule { writes.append(rule) }
                    current = rule
                }
            )
            defer { observation.cancel() }

            XCTAssertEqual(current, .mediaKeys)
            XCTAssertTrue(writes.isEmpty)
            if initial == provisional {
                let activated = expectation(description: "The foreground pane resolves after launch")
                DispatchQueue.main.async {
                    apps.send(app)
                    activated.fulfill()
                }
                await fulfillment(of: [activated], timeout: 2)
            }
            defaults.send(.mediaKeys)
            XCTAssertTrue(writes.isEmpty, "Replaying the default must not reapply the app rule")
            apps.send(other)
            apps.send(app)
            XCTAssertEqual(writes, [.functionKeys])
        }
    }

    func testSilentRestartKeepsAFunctionKeyToggleMadeDuringThePaneLookup() {
        let app = SilentUpdateFocus(pid: 123, context: "editor")
        let provisional = SilentUpdateFocus(pid: app.pid, context: "unresolved")
        let apps = CurrentValueSubject<SilentUpdateFocus?, Never>(provisional)
        let defaults = CurrentValueSubject<FKeyMode, Never>(.functionKeys)
        var live = FKeyMode.functionKeys
        let observation = IndicatorVM.watchFunctionKeyMode(
            apps: apps.eraseToAnyPublisher(), defaults: defaults.eraseToAnyPublisher(),
            focusBeforeUpdate: app, resolvedFocus: { $0 == provisional ? nil : $0 },
            preserve: {}, apply: { _ in live = .functionKeys }
        )
        defer { observation.cancel() }
        defaults.send(.mediaKeys)
        live = .mediaKeys
        apps.send(app)
        XCTAssertEqual(live, .mediaKeys)
        apps.send(app)
        XCTAssertEqual(live, .functionKeys)
    }

    func testFunctionKeyRulesApplyOnColdLaunchChangedFocusAndPreferenceEdits() {
        let app = SilentUpdateFocus(pid: 123, context: "editor")
        let differentApp = SilentUpdateFocus(pid: 456, context: app.context)
        let differentPane = SilentUpdateFocus(pid: app.pid, context: "shell")
        for saved in [nil, differentApp, differentPane, app] {
            let apps = CurrentValueSubject<SilentUpdateFocus?, Never>(app)
            let defaults = CurrentValueSubject<FKeyMode, Never>(.mediaKeys)
            var applications = 0
            let observation = IndicatorVM.watchFunctionKeyMode(
                apps: apps.eraseToAnyPublisher(), defaults: defaults.eraseToAnyPublisher(),
                focusBeforeUpdate: saved, resolvedFocus: { $0 },
                preserve: { XCTAssertEqual(saved, app) }, apply: { _ in applications += 1 }
            )
            defer { observation.cancel() }
            let initial = saved == app ? 0 : 1
            XCTAssertEqual(applications, initial)
            defaults.send(.functionKeys)
            XCTAssertEqual(applications, initial + 1)
            apps.send(app)
            XCTAssertEqual(applications, initial + 2, "Editing the foreground app rule applies it immediately")
        }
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
        XCTAssertTrue(settings.responds(to: #selector(SPUUpdaterDelegate.updaterShouldRelaunchApplication(_:))))
        XCTAssertTrue(
            settings.responds(
                to: #selector(SPUUpdaterDelegate.updater(_:shouldPostponeRelaunchForUpdate:untilInvokingBlock:))
            )
        )
        XCTAssertTrue(settings.responds(to: #selector(SPUUpdaterDelegate.updater(_:willInstallUpdate:))))
        XCTAssertTrue(
            settings.responds(
                to: #selector(SPUUpdaterDelegate.updater(_:didFinishUpdateCycleFor:error:))
            )
        )
    }

    func testSilentInstallDoesNotStartAnotherTemporaryKeyboardSwitchBeforeQuit() throws {
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let previous = defaults.persistentDomain(forName: domain)
        defer {
            for key in ["isDetectSpotlightLikeApp", "isCJKVFixEnabled", "cJKVFixStrategy"] {
                defaults.set(previous?[key], forKey: key)
            }
        }
        let (preferences, updater, _) = try makeStoppedUpdater()
        let channel = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        preferences.update {
            $0.isEnhancedModeEnabled = true
            $0.isCJKVFixEnabled = true
            $0.cJKVFixStrategy = .previousInputSourceShortcut
        }
        XCTAssertEqual(preferences.activeCJKVFixStrategy(), .previousInputSourceShortcut)
        channel.markSilentUpdateRestart(build: 707)
        XCTAssertNil(preferences.activeCJKVFixStrategy())
        channel.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: CocoaError(.userCancelled))
        XCTAssertEqual(preferences.activeCJKVFixStrategy(), .previousInputSourceShortcut)
    }

    func testSilentRestartWaitsForAnUnverifiedPopToReachThePane() async throws {
        let (preferences, _, _) = try makeStoppedUpdater()
        let channel = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let restore = ApplicationVMTerminalTests.setTerminalPreferences(preferences, enabled: .iterm, rules: [])
        defer { restore() }
        let app = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_135)
        let tty = "/dev/ttys135"
        let writer = TerminalProcess.Identity(pid: 135, startTime: 0)
        let pushed = InputSource.getCurrentInputSource()
        let original = ApplicationVMTerminalTests.OtherInputSource(tisInputSource: pushed.tisInputSource)
        preferences.terminalControl.select(original, on: tty, writer: writer)
        let lock = NSLock()
        var probes = 0
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        var reading = TerminalReading(program: program, pane: tty, tty: tty)
        var writerAlive = true
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    return reading
                }
            },
            terminalPanelFocus: .init(read: { _, _ in AnyCancellable {} }),
            ttyOwner: { writerAlive ? ($0, tty, 0) : nil }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { pushed }, privateSelection: { .init() }
        ))
        try await ApplicationVMTerminalTests.waitFor("the controlled editor's activation probes") {
            vm.appKind?.getTerminalInfo()?.program == program && lock.withLock { probes >= 2 }
        }
        var published: [InputSource] = []
        let subscription = vm.$appKind.dropFirst().compactMap { context in
            context.flatMap { preferences.getAppAutoSwitchKeyboard($0)?.inputSource }
        }.sink { published.append($0) }
        defer { subscription.cancel() }

        func popWithoutPane() async {
            published.removeAll()
            preferences.terminalControl.push(pushed, on: tty, writer: writer, live: nil)
            lock.withLock { reading = TerminalReading(program: nil, pane: nil) }
            await vm.receiveTerminalControl(lines: "isp:135:pop\n")
            XCTAssertEqual(preferences.terminalControl.current(on: tty, in: .iterm), original)
            XCTAssertTrue(published.isEmpty)
            XCTAssertTrue(channel.restartCoordinator.hasPendingTerminalReturn())
        }

        func popAwaitingShellConfirmation() async throws {
            await popWithoutPane()
            let beforeRetry = lock.withLock {
                reading = TerminalReading(program: nil, pane: tty, tty: tty)
                return probes
            }
            try await ApplicationVMTerminalTests.waitFor("the first read of the shell in the same pane") {
                lock.withLock { probes > beforeRetry }
            }
            XCTAssertTrue(channel.restartCoordinator.hasPendingTerminalReturn(), "The shell is still awaiting confirmation")
        }

        try await popAwaitingShellConfirmation()
        let beforeConfirmation = lock.withLock {
            reading = TerminalReading(program: nil, pane: nil)
            return probes
        }
        try await ApplicationVMTerminalTests.waitFor("an unanswered shell confirmation") {
            lock.withLock { probes > beforeConfirmation }
        }
        XCTAssertTrue(published.isEmpty)
        XCTAssertTrue(channel.restartCoordinator.hasPendingTerminalReturn())
        lock.withLock { reading = TerminalReading(program: program, pane: tty, tty: tty) }
        try await ApplicationVMTerminalTests.waitFor("the retry reapplies the unchanged editor's keyboard") { published == [original] }
        XCTAssertFalse(channel.restartCoordinator.hasPendingTerminalReturn())

        try await popAwaitingShellConfirmation()
        lock.withLock { reading = TerminalReading(program: program, pane: tty, tty: tty) }
        // An empty pop publishes the pane like an ordinary refresh, cancelling the held shell.
        await vm.receiveTerminalControl(lines: "isp:135:pop\n")
        if published.isEmpty { XCTAssertTrue(channel.restartCoordinator.hasPendingTerminalReturn()) }
        try await ApplicationVMTerminalTests.waitFor("the cancelled confirmation still restores the keyboard") { published == [original] }
        XCTAssertFalse(channel.restartCoordinator.hasPendingTerminalReturn())

        try await popAwaitingShellConfirmation()
        try await ApplicationVMTerminalTests.waitFor("the verified pane reapplies the saved keyboard") { published == [original] }
        XCTAssertFalse(channel.restartCoordinator.hasPendingTerminalReturn())

        await popWithoutPane()
        let otherTTY = "/dev/ttys137"
        lock.withLock { reading = TerminalReading(program: nil, pane: otherTTY, tty: otherTTY) }
        try await ApplicationVMTerminalTests.waitFor("the retry verifies a different pane") {
            preferences.focusedTerminalTTY(.iterm) == otherTTY
        }
        XCTAssertFalse(channel.restartCoordinator.hasPendingTerminalReturn())
        XCTAssertFalse(published.contains(original), "The other pane must not receive the saved keyboard")

        await popWithoutPane()
        await vm.receiveTerminalControl(lines: "isp:135:select:\(pushed.persistentIdentifier)\n")
        XCTAssertFalse(channel.restartCoordinator.hasPendingTerminalReturn(), "The new selection supersedes the return")

        preferences.terminalControl.push(original, on: tty, writer: writer, live: nil)
        await vm.receiveTerminalControl(lines: "isp:135:pop\n")
        XCTAssertTrue(channel.restartCoordinator.hasPendingTerminalReturn())
        writerAlive = false
        XCTAssertFalse(channel.restartCoordinator.hasPendingTerminalReturn())
    }

    func testSilentInstallSkipsPushAlreadyReadingThePaneAndAcceptsPushAfterFailure() async throws {
        let (preferences, updater, _) = try makeStoppedUpdater()
        let channel = try XCTUnwrap(preferences.updateUserDriverDelegate.updateChannel)
        let restore = ApplicationVMTerminalTests.setTerminalPreferences(preferences, enabled: .iterm, rules: [])
        defer { restore() }
        let app = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_136)
        let tty = "/dev/ttys136"
        let writer = TerminalProcess.Identity(pid: 136, startTime: 0)
        let target = InputSource.getCurrentInputSource()
        let original = ApplicationVMTerminalTests.OtherInputSource(tisInputSource: target.tisInputSource)
        preferences.terminalControl.select(original, on: tty, writer: writer)
        let lock = NSLock()
        var probes = 0
        var pauseNextRead = false
        let started = expectation(description: "push is verifying the pane")
        let resume = DispatchSemaphore(value: 0)
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                let pause = lock.withLock {
                    probes += 1
                    defer { pauseNextRead = false }
                    return pauseNextRead
                }
                if pause {
                    started.fulfill()
                    _ = resume.wait(timeout: .now() + 5)
                }
                return TerminalReading(program: nil, pane: tty, tty: tty)
            },
            terminalPanelFocus: .init(read: { _, _ in AnyCancellable {} }),
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { original }, privateSelection: { .init() }
        ))
        try await ApplicationVMTerminalTests.waitFor("both activation probes") {
            vm.appKind?.controlledShellTTY == tty && lock.withLock { probes >= 2 }
        }
        var switches: [InputSource] = []
        let subscription = vm.terminalSwitches.sink { switches.append($0) }
        defer { subscription.cancel() }
        let push = "isp:136:push:\(target.persistentIdentifier)\n"
        lock.withLock { pauseNextRead = true }
        let pending = Task { await vm.receiveTerminalControl(lines: push) }
        await fulfillment(of: [started], timeout: 5)
        channel.markSilentUpdateRestart(build: 707)
        resume.signal()
        await pending.value
        await vm.receiveTerminalControl(lines: push)
        XCTAssertTrue(switches.isEmpty)
        XCTAssertEqual(preferences.terminalControl.current(on: tty, in: .iterm), original)
        XCTAssertNil(preferences.terminalControl.pop(on: tty, writer: writer, in: .iterm))

        channel.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: CocoaError(.userCancelled))
        await vm.receiveTerminalControl(lines: push)
        XCTAssertEqual(switches, [target])
        XCTAssertEqual(preferences.terminalControl.pop(on: tty, writer: writer, in: .iterm), original)
    }

    func testIdleRestartWaitsForTheTerminalToPopItsKeyboard() {
        var pending = true
        var installs = 0
        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5, pollInterval: 60, secondsSinceLastInput: { 10 },
            canRestartNow: { true }, isAutoRestartEnabled: { _ in true },
            onWillTriggerSilentRestart: { _, _ in }
        )
        coordinator.hasPendingTerminalReturn = { pending }
        let update = AutomaticUpdateRestartCoordinator.Update(build: 708, isBeta: false)
        XCTAssertTrue(coordinator.scheduleInstall(update) {})
        XCTAssertTrue(coordinator.shouldPostponeRelaunch(for: update) { installs += 1 })
        coordinator.attemptInstallIfReady()
        XCTAssertEqual(installs, 0)
        pending = false
        coordinator.attemptInstallIfReady()
        XCTAssertEqual(installs, 1)
    }

    func testHiddenSettingsBlocksSilentRestartUntilTheWindowCloses() {
        // Command-H leaves the app in regular mode even if the window is no longer visible.
        XCTAssertFalse(AutomaticUpdateRestartCoordinator.defaultCanRestartNow(activationPolicy: .regular))
        XCTAssertTrue(AutomaticUpdateRestartCoordinator.defaultCanRestartNow(activationPolicy: .accessory))
    }

    func testSilentRestartWaitsForTheTemporaryKeyboardToReturn() {
        let source = InputSource.getCurrentInputSource().tisInputSource
        let result = InputSourceSwitcher.beginShortcutBounce(
            target: source, temporary: source, select: { _, _ in 0 }, isStillFocused: { true }
        )
        guard case let .pending(id) = result else { return XCTFail("Expected a pending keyboard return") }
        XCTAssertFalse(AutomaticUpdateRestartCoordinator.defaultCanRestartNow(activationPolicy: .accessory))
        InputSourceSwitcher.cancelShortcutBounce(id)
        XCTAssertTrue(AutomaticUpdateRestartCoordinator.defaultCanRestartNow(activationPolicy: .accessory))
    }

    func testAutomaticRestartCoordinatorReturnsFalseWhenDisabled() {
        var installCount = 0
        var markedDates: [Date] = []
        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5,
            pollInterval: 60,
            secondsSinceLastInput: { 10 },
            canRestartNow: { true },
            isAutoRestartEnabled: { _ in false },
            onWillTriggerSilentRestart: { build, date in
                XCTAssertEqual(build, 707)
                markedDates.append(date)
            }
        )

        let handled = coordinator.scheduleInstall(.init(build: 707, isBeta: false)) { installCount += 1 }

        XCTAssertFalse(handled)
        XCTAssertFalse(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)
        XCTAssertTrue(markedDates.isEmpty)
    }

    func testActivityDuringSparkleHandoffPostponesRestartUntilSafeAndIdleAgain() {
        let update = AutomaticUpdateRestartCoordinator.Update(build: 707, isBeta: false)
        var safeToRestart = true
        var suspension = CaretPalette.Suspension()
        var idleSeconds: TimeInterval = 10
        var handoffCount = 0
        var installCount = 0
        var markedDates: [Date] = []
        let fixedNow = Date(timeIntervalSinceReferenceDate: 2_000_000)

        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5,
            pollInterval: 60,
            now: { fixedNow },
            secondsSinceLastInput: { idleSeconds },
            canRestartNow: { safeToRestart && !suspension.isSuspended },
            isAutoRestartEnabled: { _ in true },
            onWillTriggerSilentRestart: { build, date in
                XCTAssertEqual(build, 707)
                markedDates.append(date)
            }
        )
        defer { coordinator.reset() }

        XCTAssertTrue(coordinator.scheduleInstall(update) { handoffCount += 1 })
        XCTAssertEqual(handoffCount, 1)

        // The user was idle at download completion but active when Sparkle called back.
        idleSeconds = 1
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
        XCTAssertTrue(coordinator.shouldPostponeRelaunch(for: update) { installCount += 1 })
        XCTAssertTrue(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)

        // Safe, but still actively receiving user input.
        coordinator.attemptInstallIfReady()
        XCTAssertTrue(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)

        // Idle, but Preferences or helper became busy again.
        idleSeconds = 6
        safeToRestart = false
        coordinator.attemptInstallIfReady()
        XCTAssertTrue(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 0)

        // Waking the display alone must not resume an inactive session.
        safeToRestart = true
        suspension.set(.displaySleep, suspended: true)
        suspension.set(.inactiveSession, suspended: true)
        coordinator.attemptInstallIfReady()
        XCTAssertEqual(installCount, 0)
        suspension.set(.displaySleep, suspended: false)
        coordinator.attemptInstallIfReady()
        XCTAssertEqual(installCount, 0)

        // The continuation re-enters the veto synchronously and skips postponement.
        suspension.set(.inactiveSession, suspended: false)
        coordinator.attemptInstallIfReady()
        XCTAssertFalse(coordinator.hasPendingInstall)
        XCTAssertEqual(installCount, 1)
        XCTAssertTrue(markedDates.isEmpty)
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
        XCTAssertTrue(markedDates.isEmpty)
        coordinator.willInstall(update)
        XCTAssertEqual(markedDates, [fixedNow])

        // Re-polling after completion does not trigger again.
        coordinator.attemptInstallIfReady()
        XCTAssertEqual(installCount, 1)
    }

    func testOnlyTheIntendedAutomaticInstallationSetsASilentRestartMarker() {
        let update = AutomaticUpdateRestartCoordinator.Update(build: 707, isBeta: false)
        var markedBuilds: [Int] = []
        let coordinator = AutomaticUpdateRestartCoordinator(
            secondsSinceLastInput: { 10 },
            canRestartNow: { true },
            isAutoRestartEnabled: { _ in true },
            onWillTriggerSilentRestart: { build, _ in markedBuilds.append(build) }
        )

        XCTAssertTrue(coordinator.scheduleInstall(update) {})
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
        XCTAssertFalse(coordinator.shouldPostponeRelaunch(for: update) { XCTFail("Already idle") })
        coordinator.willInstall(.init(build: 708, isBeta: false))
        coordinator.willInstall(update)
        XCTAssertTrue(markedBuilds.isEmpty)

        XCTAssertTrue(coordinator.scheduleInstall(update) {})
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
        XCTAssertFalse(coordinator.shouldPostponeRelaunch(for: update) { XCTFail("Already idle") })
        coordinator.willInstall(update)
        coordinator.willInstall(update)
        XCTAssertEqual(markedBuilds, [707])
    }

    func testDisablingAutomaticRestartResumesSparkleOnceAndVetoesRelaunch() {
        var autoRestartEnabled = true
        var idleSeconds: TimeInterval = 0
        var resumeCount = 0

        let coordinator = AutomaticUpdateRestartCoordinator(
            minimumIdleDuration: 5,
            pollInterval: 60,
            secondsSinceLastInput: { idleSeconds },
            canRestartNow: { true },
            isAutoRestartEnabled: { _ in autoRestartEnabled },
            onWillTriggerSilentRestart: { _, _ in XCTFail("A cancelled restart must not set a marker") }
        )

        let update = AutomaticUpdateRestartCoordinator.Update(build: 707, isBeta: false)
        XCTAssertTrue(coordinator.scheduleInstall(update) {})
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
        XCTAssertTrue(coordinator.shouldPostponeRelaunch(for: update) { resumeCount += 1 })
        XCTAssertTrue(coordinator.hasPendingInstall)

        autoRestartEnabled = false
        idleSeconds = 10
        coordinator.attemptInstallIfReady()

        XCTAssertFalse(coordinator.hasPendingInstall)
        coordinator.cancel()
        XCTAssertEqual(resumeCount, 1)
        autoRestartEnabled = true
        XCTAssertFalse(coordinator.shouldRelaunchApplication(), "An opt-in before Sparkle checks must not revive the cancelled request")
        XCTAssertTrue(coordinator.shouldRelaunchApplication(), "A later manual install must still be allowed")
    }

    func testCancellationAfterIdleHandoffStillVetoesRelaunch() {
        var resumeCount = 0
        let coordinator = AutomaticUpdateRestartCoordinator(
            secondsSinceLastInput: { 10 },
            canRestartNow: { true },
            isAutoRestartEnabled: { _ in true },
            onWillTriggerSilentRestart: { _, _ in XCTFail("A cancelled restart must not set a marker") }
        )

        XCTAssertTrue(coordinator.scheduleInstall(.init(build: 707, isBeta: false)) { resumeCount += 1 })
        XCTAssertEqual(resumeCount, 1)
        coordinator.cancel()
        XCTAssertFalse(coordinator.shouldRelaunchApplication())
        XCTAssertEqual(resumeCount, 1)
    }

    func testManualCheckVetoesAutomaticRestartAndRunsOnceWhenSparkleIsReady() {
        for alreadyPostponed in [false, true] {
            let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            let updater = controller.updater
            updater.setValue(true, forKey: "sessionInProgress")
            updater.setValue(false, forKey: "canCheckForUpdates")
            var resumeCount = 0
            var manualCheckCount = 0
            let coordinator = AutomaticUpdateRestartCoordinator(
                secondsSinceLastInput: { 10 },
                canRestartNow: { false },
                isAutoRestartEnabled: { _ in true },
                onWillTriggerSilentRestart: { _, _ in XCTFail("A manual check must keep the restart interactive") }
            )

            var manualAvailability: [Bool] = []
            let subscription = coordinator.canPrioritizeManualCheck.sink { manualAvailability.append($0) }
            defer { subscription.cancel() }
            let update = AutomaticUpdateRestartCoordinator.Update(build: 707, isBeta: false)
            XCTAssertTrue(coordinator.scheduleInstall(update) {})
            XCTAssertEqual(manualAvailability, [false, true])
            if alreadyPostponed {
                XCTAssertTrue(coordinator.shouldRelaunchApplication())
                XCTAssertTrue(coordinator.shouldPostponeRelaunch(for: update) { resumeCount += 1 })
            }
            XCTAssertEqual(coordinator.hasPendingInstall, alreadyPostponed)
            coordinator.prioritizeManualCheck(with: updater) {
                XCTAssertFalse(updater.sessionInProgress)
                manualCheckCount += 1
                // Starting the manual check immediately changes Sparkle's readiness again.
                updater.setValue(true, forKey: "sessionInProgress")
                updater.setValue(false, forKey: "canCheckForUpdates")
            }
            coordinator.prioritizeManualCheck(with: updater) { XCTFail("Duplicate click") }
            XCTAssertEqual(manualAvailability, [false, true, false])
            XCTAssertEqual(resumeCount, alreadyPostponed ? 1 : 0)
            XCTAssertFalse(coordinator.shouldRelaunchApplication())
            XCTAssertEqual(manualCheckCount, 0)

            updater.setValue(false, forKey: "sessionInProgress")
            updater.setValue(true, forKey: "canCheckForUpdates")
            XCTAssertEqual(manualCheckCount, 1)
            XCTAssertTrue(coordinator.shouldRelaunchApplication(), "The user can still choose to install")
            XCTAssertFalse(coordinator.shouldPostponeRelaunch(for: update) { XCTFail("Manual install") })
            coordinator.willInstall(update)

            coordinator.prioritizeManualCheck(with: updater) { XCTFail("Unrelated sessions must not queue checks") }
            updater.setValue(false, forKey: "sessionInProgress")
            updater.setValue(true, forKey: "canCheckForUpdates")
            XCTAssertEqual(manualCheckCount, 1)
        }
    }

    func testFinishedUpdateCycleDiscardsTheHandlerWithoutResumingSparkle() {
        let coordinator = AutomaticUpdateRestartCoordinator(
            secondsSinceLastInput: { 0 },
            canRestartNow: { true },
            isAutoRestartEnabled: { _ in true },
            onWillTriggerSilentRestart: { _, _ in XCTFail("The update cycle already ended") }
        )

        let update = AutomaticUpdateRestartCoordinator.Update(build: 707, isBeta: false)
        XCTAssertTrue(coordinator.scheduleInstall(update) {})
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
        XCTAssertTrue(coordinator.shouldPostponeRelaunch(for: update) { XCTFail("The handler is obsolete") })
        coordinator.reset()
        coordinator.cancel()
        XCTAssertFalse(coordinator.hasPendingInstall)
        XCTAssertTrue(coordinator.shouldRelaunchApplication())
    }
}

// Sparkle exposes the state through NSSecureCoding but has no public initializer for a stage.
private final class UpdateStageCoder: NSCoder {
    private let stage: SPUUserUpdateStage

    init(_ stage: SPUUserUpdateStage) {
        self.stage = stage
        super.init()
    }

    override func decodeInteger(forKey key: String) -> Int { stage.rawValue }
    override func decodeBool(forKey key: String) -> Bool { true }
}

// Keep Sparkle's automatic-check preference out of the host app's defaults.
private final class InMemoryUpdater: SPUUpdater {
    private var automaticChecks = true
    private var automaticDownloads = true

    override var automaticallyChecksForUpdates: Bool {
        get { automaticChecks }
        set { automaticChecks = newValue }
    }

    override var automaticallyDownloadsUpdates: Bool {
        get { automaticDownloads }
        set { automaticDownloads = newValue }
    }
}
