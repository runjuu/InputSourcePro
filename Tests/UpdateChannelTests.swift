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

    func testEnablingWeeklyChecksFromManualShowsSparklesActualSchedule() throws {
        let defaults = UserDefaults.standard
        let domain = defaults.persistentDomain(forName: try XCTUnwrap(Bundle.main.bundleIdentifier))
        defer {
            for key in ["SUEnableAutomaticChecks", "SUScheduledCheckInterval", UpdateChannelSettings.preferenceKey] {
                defaults.set(domain?[key], forKey: key)
            }
        }
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        let preferences = PreferencesVM(permissionsVM: PermissionsVM(), container: container)
        preferences.setupAutoUpdate(startingUpdater: false)
        let updater = try XCTUnwrap(preferences.updaterController?.updater)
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
