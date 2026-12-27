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
        let keys = ["SUEnableAutomaticChecks", "SUScheduledCheckInterval", UpdateChannelSettings.preferenceKey]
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
}
