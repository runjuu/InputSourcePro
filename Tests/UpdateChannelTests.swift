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
            for key in ["SUEnableAutomaticChecks", "SUScheduledCheckInterval"] {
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
}
