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
