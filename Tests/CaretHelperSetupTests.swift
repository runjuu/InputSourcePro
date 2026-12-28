import XCTest
@testable import Input_Source_Pro

final class CaretHelperSetupTests: XCTestCase {
    private var root: URL!
    private var destination: URL { root.appendingPathComponent("Input Methods/\(CaretHelperFiles.installedAppName)") }
    private var backups: URL { root.appendingPathComponent("Backups") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func bundle(at url: URL, id: String = CaretHelperFiles.sourceID, version: String? = nil) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info = ["CFBundleIdentifier": id]
        info["ISPCaretBuild"] = version
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    func testUninstallIncludesOnlyInstalledHelperAndOwnedBackups() throws {
        try bundle(at: destination)
        let backup = backups.appendingPathComponent(UUID().uuidString).appendingPathComponent(destination.lastPathComponent)
        try bundle(at: backup)
        let unrelated = backups.appendingPathComponent("User files")
        try bundle(at: unrelated)
        XCTAssertEqual(Set(try CaretHelperFiles.removalCandidates(destination: destination, backups: backups).map { $0.resolvingSymlinksInPath().path }), Set([destination, backup].map { $0.resolvingSymlinksInPath().path }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testUninstallRefusesAnUnrelatedBundleBeforeDeletingAnything() throws {
        try bundle(at: destination, id: "example.unrelated")
        XCTAssertThrowsError(try CaretHelperFiles.removalCandidates(destination: destination, backups: backups))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    func testMigrationRemovesLegacyPathBeforeRegistrationAndKeepsBackup() throws {
        let legacy = destination.deletingLastPathComponent().appendingPathComponent(CaretHelperFiles.legacyAppName)
        let backup = backups.appendingPathComponent(UUID().uuidString).appendingPathComponent(CaretHelperFiles.legacyAppName)
        try bundle(at: legacy, id: CaretHelperFiles.legacySourceID)
        XCTAssertEqual(try CaretHelperFiles.legacyInstallation(nextTo: destination)?.path, legacy.path)
        try CaretHelperFiles.migrateLegacy(legacy, backup: backup, install: {
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
            try self.bundle(at: self.destination)
        }, register: { _ in XCTFail("Successful migration does not restore the old helper") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        let candidates = try CaretHelperFiles.removalCandidates(destination: destination, backups: backups)
        XCTAssertEqual(Set(candidates.map { $0.resolvingSymlinksInPath().path }),
                       Set([destination, backup].map { $0.resolvingSymlinksInPath().path }))
    }

    func testMigrationRestoresLegacyInstallationAfterFailure() throws {
        let legacy = destination.deletingLastPathComponent().appendingPathComponent(CaretHelperFiles.legacyAppName)
        let backup = backups.appendingPathComponent(UUID().uuidString).appendingPathComponent(CaretHelperFiles.legacyAppName)
        try bundle(at: legacy, id: CaretHelperFiles.legacySourceID)
        var restored = false
        XCTAssertThrowsError(try CaretHelperFiles.migrateLegacy(legacy, backup: backup, install: {
            throw CocoaError(.fileWriteUnknown)
        }, register: { url in
            XCTAssertEqual(url, legacy)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            restored = true
        }))
        XCTAssertTrue(restored)
    }

    func testLegacyCleanupRefusesUnrelatedBundles() throws {
        let legacy = destination.deletingLastPathComponent().appendingPathComponent(CaretHelperFiles.legacyAppName)
        try bundle(at: legacy, id: "example.unrelated")
        XCTAssertThrowsError(try CaretHelperFiles.legacyInstallation(nextTo: destination))
        XCTAssertThrowsError(try CaretHelperFiles.removalCandidates(destination: destination, backups: backups))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testUninstallRefusesBackupSymlinkAndPreservesInstalledHelper() throws {
        try bundle(at: destination)
        let outside = root.appendingPathComponent("Unrelated")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: backups, withDestinationURL: outside)
        XCTAssertThrowsError(try CaretHelperFiles.removalCandidates(destination: destination, backups: backups))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    func testUninstallCanResumeAfterInstalledBundleHasAlreadyBeenRemoved() throws {
        let backup = backups.appendingPathComponent(UUID().uuidString).appendingPathComponent(destination.lastPathComponent)
        try bundle(at: backup)
        XCTAssertEqual(try CaretHelperFiles.removalCandidates(destination: destination, backups: backups).map { $0.resolvingSymlinksInPath().path }, [backup.resolvingSymlinksInPath().path])
    }

    func testMissingInputSourceReturnsNilInsteadOfCrashing() {
        XCTAssertNil(CaretInputSource.find("com.runjuu.Input-Source-Pro.Tests.missing.\(UUID().uuidString)"))
    }

    func testPermissionRequestUsesInstalledIdentityWhenTISCachesAnOldBundleID() throws {
        try bundle(at: destination)
        let cached: NSDictionary = ["Bundle ID": "dev.inputsourcepro.inputmethod.PaletteControl",
                                    "InputSourceKind": "Non Keyboard Input Method"]
        let descriptor = try CaretHelperFiles.permissionDescriptor(cached as CFDictionary, installedBundle: destination)
        let data = try PropertyListSerialization.data(fromPropertyList: descriptor, format: .xml, options: 0)
        let request = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        XCTAssertEqual(request, ["Bundle ID": CaretHelperFiles.sourceID,
                                 "InputSourceKind": "Non Keyboard Input Method"])
        XCTAssertEqual(cached["Bundle ID"] as? String, "dev.inputsourcepro.inputmethod.PaletteControl")
    }

    func testPermissionRequestRefusesAnUnrelatedInstalledBundle() throws {
        try bundle(at: destination, id: "example.unrelated")
        let descriptor = ["Bundle ID": CaretHelperFiles.sourceID,
                          "InputSourceKind": "Non Keyboard Input Method"] as CFDictionary
        XCTAssertThrowsError(try CaretHelperFiles.permissionDescriptor(descriptor, installedBundle: destination))
    }

    func testPermissionRequestRefusesAnUnexpectedDescriptorKind() throws {
        try bundle(at: destination)
        let descriptor = ["Bundle ID": CaretHelperFiles.sourceID,
                          "InputSourceKind": "Keyboard Layout"] as CFDictionary
        XCTAssertThrowsError(try CaretHelperFiles.permissionDescriptor(descriptor, installedBundle: destination))
    }

    func testRegistrationFailureRestoresPreviousHelper() throws {
        try bundle(at: destination, version: "old")
        let staged = root.appendingPathComponent("Staged.app")
        try bundle(at: staged, version: "new")
        let backup = backups.appendingPathComponent(UUID().uuidString).appendingPathComponent(destination.lastPathComponent)
        var registrations = 0
        XCTAssertThrowsError(try CaretHelperFiles.install(staged: staged, destination: destination, backup: backup) { _ in
            registrations += 1
            if registrations == 1 { throw CocoaError(.fileReadUnknown) }
        })
        let info = NSDictionary(contentsOf: destination.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(info?["CFBundleIdentifier"] as? String, CaretHelperFiles.sourceID)
        XCTAssertEqual(info?["ISPCaretBuild"] as? String, "old")
        XCTAssertEqual(registrations, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
    }

    @MainActor
    func testMissingBuildFingerprintRequiresUpdate() throws {
        let bundled = root.appendingPathComponent("Bundled.app")
        try bundle(at: bundled, version: "new")
        try bundle(at: destination)
        XCTAssertFalse(CaretHelperManager.sameVersion(bundled, destination))
    }

    @MainActor
    func testSameAppVersionWithChangedHelperRequiresUpdate() throws {
        let bundled = root.appendingPathComponent("Bundled.app")
        try bundle(at: bundled, version: "new-source")
        try bundle(at: destination, version: "old-source")
        XCTAssertFalse(CaretHelperManager.sameVersion(bundled, destination))
    }

    @MainActor
    func testRevokedPermissionAndMissingRegistrationAreNotReady() {
        XCTAssertFalse(CaretHelperManager.Status(installed: true, registered: true, enabled: false, selected: false).isReady)
        XCTAssertFalse(CaretHelperManager.Status(installed: true, registered: false, enabled: true, selected: true).isReady)
        XCTAssertTrue(CaretHelperManager.Status(installed: true, registered: true, enabled: true, selected: false).isReady)
    }

    @MainActor
    private func makeManager(command: @escaping ([String]) async throws -> String,
                             start: @escaping () async -> Bool = { true },
                             connected: @escaping () -> Bool = { true },
                             stop: @escaping () -> Void = {},
                             retries: RetryGate? = nil) throws -> CaretHelperManager {
        try bundle(at: destination, version: "current")
        let retries = retries ?? RetryGate()
        let manager = CaretHelperManager(command: command,
                                         helperURL: destination, installedURL: destination,
                                         startTracking: start, isTrackingConnected: connected, stopTracking: stop,
                                         retrySleep: { await retries.wait($0) }, uptime: { retries.uptime })
        manager.updateAvailability(enhanced: true, allowed: true)
        return manager
    }

    /// Holds automatic retries until the test lets their delay pass.
    private final class RetryGate {
        var uptime: TimeInterval = 0
        private(set) var delays: [TimeInterval] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        @MainActor
        func wait(_ delay: TimeInterval) async {
            delays.append(delay)
            await withCheckedContinuation { waiting.append($0) }
        }

        func fire() {
            let ready = waiting
            waiting = []
            ready.forEach { $0.resume() }
        }
    }

    /// An installed helper; `connects` decides whether starting it works.
    private final class FakeHelper {
        var connects = false
        var connected = false
        var installed = true
        var enabled = true
        var selected = false
        var failsUninstall = false
        var failsInstall = false
        var failsStatus = false
        var failsAuthorize = false
        var starts = 0
        var commands: [String] = []

        func run(_ arguments: [String]) throws -> String {
            commands.append(arguments[0])
            switch arguments[0] {
            case "uninstall" where failsUninstall, "install" where failsInstall,
                 "status" where failsStatus, "authorize" where failsAuthorize: throw CocoaError(.fileWriteNoPermission)
            case "install": installed = true
            case "start": selected = true
            case "stop": selected = false
            default: break
            }
            return "{\"installed\":\(installed),\"registered\":\(installed),\"enabled\":\(enabled),\"selected\":\(selected)}"
        }
    }

    @MainActor
    private func makeManager(_ helper: FakeHelper, _ retries: RetryGate) throws -> CaretHelperManager {
        try makeManager(command: { try helper.run($0) }, start: {
            helper.starts += 1
            helper.connected = helper.connects
            return helper.connects
        }, connected: { helper.connected }, retries: retries)
    }

    @MainActor
    private func waitUntil(_ message: String, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), message, line: line)
    }

    @MainActor
    func testFailedStartIsRetriedAfterDelay() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        XCTAssertNotNil(manager.error)
        await waitUntil("The failure schedules a retry") { retries.delays == [5] }
        await manager.refresh()
        XCTAssertEqual(helper.starts, 1, "A refresh must not bypass the delay")

        helper.connects = true
        retries.fire()
        await waitUntil("The retry starts the helper") { manager.isActive }
        XCTAssertEqual(helper.starts, 2)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testLostHelperIsRestartedAfterDelay() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        manager.checkConnection()
        XCTAssertTrue(manager.isActive)

        helper.connected = false
        manager.checkConnection()
        manager.checkConnection()
        XCTAssertFalse(manager.isActive)
        XCTAssertNotNil(manager.error)
        await waitUntil("The loss schedules one retry") { retries.delays == [5] }
        retries.fire()
        await waitUntil("The retry restores tracking") { manager.isActive }
        XCTAssertEqual(helper.commands.filter { $0 == "start" }.count, 2)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testRetriesBackOffAndStopUntilWake() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        let expected: [TimeInterval] = [5, 10, 20, 40, 80]
        for attempt in 1...expected.count {
            await waitUntil("Retry \(attempt) is scheduled") { retries.delays == Array(expected.prefix(attempt)) }
            retries.fire()
            await waitUntil("Retry \(attempt) ran") { helper.starts == attempt + 1 && !manager.isBusy }
        }
        await manager.refresh()
        XCTAssertEqual(helper.starts, 6)
        XCTAssertEqual(retries.delays, expected)
        XCTAssertNotNil(manager.error)

        helper.connects = true
        await manager.retryAfterWake()
        XCTAssertEqual(helper.starts, 7)
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testOnlyAStableConnectionRestartsTheBackoff() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        for (lasted, delays) in [(1, [5]), (1, [5, 10]), (60, [5, 10, 5])] as [(TimeInterval, [TimeInterval])] {
            retries.uptime += lasted
            helper.connected = false
            manager.checkConnection()
            await waitUntil("Delays after a connection of \(lasted) s") { retries.delays == delays }
            retries.fire()
            await waitUntil("The retry restores tracking") { manager.isActive }
        }
    }

    @MainActor
    func testRetryNeitherRequestsPermissionNorReinstalls() async throws {
        for removed in [false, true] {
            let helper = FakeHelper(), retries = RetryGate()
            let manager = try makeManager(helper, retries)
            await manager.restore()
            await waitUntil("The failure schedules a retry") { retries.delays == [5] }
            helper.enabled = false
            helper.installed = !removed
            helper.connects = true
            helper.commands = []
            retries.fire()
            await waitUntil("The retry checks the status") { !helper.commands.isEmpty }
            await manager.refresh()
            XCTAssertEqual(Set(helper.commands), ["status"])
            XCTAssertFalse(manager.isActive)
        }
    }

    @MainActor
    func testDisablingEnhancedModeCancelsRetryAndReenablingStartsAgain() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        await waitUntil("The failure schedules a retry") { retries.delays == [5] }
        helper.connects = true
        manager.updateAvailability(enhanced: false, allowed: true)
        await manager.refresh()
        XCTAssertEqual(helper.starts, 1)

        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertEqual(helper.starts, 2)
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testFailedUninstallIsNotUndoneByRetry() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.failsUninstall = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        await waitUntil("The failure schedules a retry") { retries.delays == [5] }
        helper.connects = true
        await manager.uninstall()
        XCTAssertNotNil(manager.error)
        helper.commands = []
        retries.fire()
        await waitUntil("The retry checks the status") { !helper.commands.isEmpty }
        await manager.retryAfterWake()
        XCTAssertEqual(helper.starts, 1)
        XCTAssertFalse(manager.isActive)

        await manager.setup()
        XCTAssertTrue(manager.isActive, "The user can still turn it back on")
    }

    @MainActor
    func testFailedUpdateIsNotRetriedUntilSetup() async throws {
        let update = root.appendingPathComponent("Update.app")
        try bundle(at: update, version: "new")
        try bundle(at: destination, version: "old")
        let helper = FakeHelper(), retries = RetryGate()
        helper.failsInstall = true
        helper.connects = true
        let manager = CaretHelperManager(
            command: { try helper.run($0) }, helperURL: update, installedURL: destination,
            startTracking: { helper.connected = true; return true },
            isTrackingConnected: { helper.connected }, stopTracking: { helper.connected = false },
            retrySleep: { await retries.wait($0) }, uptime: { retries.uptime })
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertNotNil(manager.error)

        // Each install stops the helper and saves another backup.
        await manager.refresh()
        await manager.retryAfterWake()
        XCTAssertEqual(helper.commands.filter { $0 == "install" }.count, 1)
        XCTAssertEqual(retries.delays, [])

        helper.failsInstall = false
        await manager.setup()
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testFailedPermissionRequestIsNotWorkedAroundByARetry() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        // macOS can report a helper as enabled right after installing it, before the user agreed.
        helper.installed = false
        helper.failsAuthorize = true
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.setup()
        XCTAssertNotNil(manager.error)
        await manager.refresh()
        await manager.retryAfterWake()
        XCTAssertEqual(helper.starts, 0)
        XCTAssertFalse(helper.commands.contains("start"))
        XCTAssertEqual(retries.delays, [])

        helper.failsAuthorize = false
        await manager.setup()
        XCTAssertTrue(manager.isActive)
    }

    @MainActor
    func testUpdateFailingAfterEnhancedModeWasTurnedOffIsNotRepeated() async throws {
        let update = root.appendingPathComponent("Update.app")
        try bundle(at: update, version: "new")
        try bundle(at: destination, version: "old")
        let helper = FakeHelper(), retries = RetryGate()
        helper.failsInstall = true
        var manager: CaretHelperManager!
        manager = CaretHelperManager(
            command: { arguments in
                if arguments[0] == "install" { await manager.updateAvailability(enhanced: false, allowed: true) }
                return try helper.run(arguments)
            }, helperURL: update, installedURL: destination,
            startTracking: { true }, isTrackingConnected: { true }, stopTracking: {},
            retrySleep: { await retries.wait($0) }, uptime: { retries.uptime })
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertEqual(helper.commands.filter { $0 == "install" }.count, 1)
    }

    @MainActor
    func testUnreadableStatusDuringARetryKeepsRetrying() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        await waitUntil("The failure schedules a retry") { retries.delays == [5] }
        helper.failsStatus = true
        retries.fire()
        await waitUntil("The next retry is scheduled") { retries.delays == [5, 10] }
        helper.failsStatus = false
        helper.connects = true
        retries.fire()
        await waitUntil("It starts the helper") { manager.isActive }
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testHelperThatReconnectsByItselfIsActiveAgain() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        // Six short connections use up the retries.
        for attempt in 1...6 {
            helper.connected = false
            manager.checkConnection()
            XCTAssertFalse(manager.isActive)
            guard attempt < 6 else { break }
            await waitUntil("Retry \(attempt) is scheduled") { retries.delays.count == attempt }
            retries.fire()
            await waitUntil("Retry \(attempt) restores tracking") { manager.isActive }
        }
        let starts = helper.starts
        helper.connected = true
        manager.checkConnection()
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
        XCTAssertEqual(helper.starts, starts, "Nothing needed to be started")
    }

    @MainActor
    func testLostPermissionReplacesTheDisconnectError() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        helper.connected = false
        helper.enabled = false
        manager.checkConnection()
        XCTAssertNotNil(manager.error)
        await waitUntil("A retry is scheduled") { retries.delays == [5] }
        retries.fire()
        await waitUntil("Setup can say what is missing") { manager.error == nil }
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.status.isReady)
    }

    @MainActor
    func testUninstallConfirmedDuringAnAutomaticStartIsCarriedOut() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        var manager: CaretHelperManager!
        var uninstalling: Task<Void, Never>?
        manager = try makeManager(command: { arguments in
            if arguments[0] == "start", uninstalling == nil {
                uninstalling = Task { await manager.uninstall() }
                await Task.yield()
            }
            if arguments[0] == "uninstall" { helper.installed = false }
            return try helper.run(arguments)
        }, start: { true }, connected: { true }, retries: retries)
        await manager.restore()
        await uninstalling?.value
        XCTAssertEqual(helper.commands.filter { $0 == "uninstall" }.count, 1)
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.status.installed)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testResumeClearsPreviousError() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        XCTAssertNotNil(manager.error)
        helper.connects = true
        await manager.resume()
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testStoppingDeselectedHelperIsNotReportedAsDisconnect() async throws {
        var manager: CaretHelperManager!
        let helper = FakeHelper(), retries = RetryGate()
        manager = try makeManager(command: { try helper.run($0) }, start: {
            helper.connected = true
            return true
        }, connected: { helper.connected }, stop: {
            // CaretPalette.stop() publishes the disconnect before it returns.
            helper.connected = false
            manager?.checkConnection()
            XCTAssertNil(manager?.error)
        }, retries: retries)
        defer { manager = nil }
        await manager.restore()
        XCTAssertTrue(manager.isActive)
        helper.selected = false
        await manager.refresh()
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
        XCTAssertEqual(retries.delays, [])
    }

    @MainActor
    func testDeniedPermissionDoesNotEnableTracking() async throws {
        var starts = 0
        let manager = try makeManager(command: { arguments in
            if arguments.first == "authorize" { throw CocoaError(.userCancelled) }
            return #"{"installed":true,"registered":true,"enabled":false,"selected":false}"#
        }, start: { starts += 1; return true })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.isBusy)
        XCTAssertNotNil(manager.error)
        XCTAssertEqual(starts, 0)
    }

    @MainActor
    func testPermissionRequestReopensSettingsOnInitialSetupAndRetry() async throws {
        var requests: [[String]] = []
        var starts = 0
        let manager = try makeManager(command: { arguments in
            if arguments.first == "authorize" {
                requests.append(arguments)
                throw CocoaError(.userCancelled)
            }
            return #"{"installed":true,"registered":true,"enabled":false,"selected":false}"#
        }, start: { starts += 1; return true })
        await manager.setup()
        await manager.setup()
        XCTAssertEqual(requests, [["authorize", "--reopen-settings"], ["authorize", "--reopen-settings"]])
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(starts, 0)
    }

    @MainActor
    func testFreshInstallRequestsConsentDespiteTransientEnabledStatus() async throws {
        var installed = false
        var requests: [[String]] = []
        var starts = 0
        let manager = try makeManager(command: { arguments in
            switch arguments.first {
            case "install": installed = true
            case "authorize":
                requests.append(arguments)
                throw CocoaError(.userCancelled)
            case "start": XCTFail("Must not select the helper without permission")
            default: break
            }
            return "{\"installed\":\(installed),\"registered\":\(installed),\"enabled\":\(installed),\"selected\":\(installed)}"
        }, start: { starts += 1; return true })
        await manager.setup()
        XCTAssertEqual(requests, [["authorize", "--reopen-settings", "--after-install"]])
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(manager.isActive)
        XCTAssertNotNil(manager.error)
    }

    @MainActor
    func testSuccessfulSetupStartsTrackingOnlyAfterSelectionIsVerified() async throws {
        var selected = false
        var beganTracking = false
        let manager = try makeManager(command: { arguments in
            if arguments.first == "start" { selected = true }
            return "{\"installed\":true,\"registered\":true,\"enabled\":true,\"selected\":\(selected)}"
        }, start: {
            XCTAssertTrue(selected)
            beganTracking = true
            return true
        })
        await manager.setup()
        XCTAssertTrue(beganTracking)
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testSelectedHelperWithoutConnectionDoesNotReportSuccess() async throws {
        var manager: CaretHelperManager!
        var stopped = false
        manager = try makeManager(command: { arguments in
            if arguments.first == "stop" { stopped = true }
            return #"{"installed":true,"registered":true,"enabled":true,"selected":true}"#
        }, start: {
            XCTAssertFalse(manager.isActive)
            XCTAssertEqual(manager.operation, .activating)
            await Task.yield()
            return false
        })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.isBusy)
        XCTAssertTrue(stopped)
        XCTAssertTrue(manager.error?.contains("did not connect") == true)
        manager = nil
    }

    @MainActor
    func testPermissionRevokedWhileConnectingDoesNotReportSuccess() async throws {
        var connected = false
        let manager = try makeManager(command: { _ in
            "{\"installed\":true,\"registered\":true,\"enabled\":\(!connected),\"selected\":true}"
        }, start: { connected = true; return true })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertNotNil(manager.error)
    }

    @MainActor
    func testDisconnectedHelperDuringFinalStatusCheckDoesNotReportSuccess() async throws {
        var didConnect = false
        var isConnected = false
        let manager = try makeManager(command: { arguments in
            if didConnect && arguments.first == "status" { isConnected = false }
            return #"{"installed":true,"registered":true,"enabled":true,"selected":true}"#
        }, start: { didConnect = true; isConnected = true; return true }, connected: { isConnected })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertNotNil(manager.error)
    }

    @MainActor
    func testSelectionFailureDoesNotAppearEnabled() async throws {
        var beganTracking = false
        let manager = try makeManager(command: { _ in
            #"{"installed":true,"registered":true,"enabled":true,"selected":false}"#
        }, start: { beganTracking = true; return true })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertNotNil(manager.error)
        XCTAssertFalse(beganTracking)
    }

    @MainActor
    func testAutomaticRestoreDoesNotRequestRevokedPermission() async throws {
        var commands: [String] = []
        let manager = try makeManager(command: { arguments in
            commands.append(arguments[0])
            return #"{"installed":true,"registered":true,"enabled":false,"selected":false}"#
        })
        await manager.restore()
        XCTAssertFalse(commands.contains("authorize"))
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.status.enabled)
    }

    @MainActor
    func testInstalledHelperStartsAutomaticallyWithoutOptIn() async throws {
        var selected = false
        var starts = 0
        let manager = try makeManager(command: { arguments in
            if arguments.first == "start" { selected = true }
            return "{\"installed\":true,\"registered\":true,\"enabled\":true,\"selected\":\(selected)}"
        }, start: { starts += 1; return true })
        await manager.restore()
        XCTAssertTrue(manager.isActive)
        XCTAssertEqual(starts, 1)
        await manager.refresh()
        XCTAssertEqual(starts, 1)
    }

    @MainActor
    func testRestoreWaitsForPendingStopAfterReenablingEnhancedMode() async throws {
        let stopping = expectation(description: "Helper stop started")
        let overlap = expectation(description: "Helper restarted before stop finished")
        overlap.isInverted = true
        var finishStop: CheckedContinuation<Void, Never>?
        var stopped = false
        var selected = false
        let manager = try makeManager(command: { arguments in
            switch arguments.first {
            case "stop" where !stopped:
                await withCheckedContinuation {
                    finishStop = $0
                    stopping.fulfill()
                }
                stopped = true
                selected = false
            case "start":
                if !stopped { overlap.fulfill() }
                selected = true
            default: break
            }
            return "{\"installed\":true,\"registered\":true,\"enabled\":true,\"selected\":\(selected)}"
        })
        manager.updateAvailability(enhanced: false, allowed: true)
        await fulfillment(of: [stopping], timeout: 2)
        manager.updateAvailability(enhanced: true, allowed: true)
        let restore = Task { await manager.restore() }
        await fulfillment(of: [overlap], timeout: 0.1)
        finishStop?.resume()
        await restore.value
        XCTAssertTrue(selected)
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testSetupRespectsRevokedAccessibilityWhileWaitingForStop() async throws {
        let stopping = expectation(description: "Helper stop started")
        let requested = expectation(description: "Setup requested")
        var finishStop: CheckedContinuation<Void, Never>?
        var commands: [String] = []
        let manager = try makeManager(command: { arguments in
            commands.append(arguments[0])
            if commands == ["stop"] {
                await withCheckedContinuation {
                    finishStop = $0
                    stopping.fulfill()
                }
            }
            return #"{"installed":true,"registered":true,"enabled":true,"selected":true}"#
        })
        manager.updateAvailability(enhanced: false, allowed: true)
        await fulfillment(of: [stopping], timeout: 2)
        manager.updateAvailability(enhanced: true, allowed: true)
        let setup = Task {
            requested.fulfill()
            await manager.setup()
        }
        await fulfillment(of: [requested], timeout: 2)
        XCTAssertTrue(manager.isBusy)
        XCTAssertNotEqual(manager.operation, .permission)
        manager.updateAvailability(enhanced: true, allowed: false)
        finishStop?.resume()
        await setup.value
        XCTAssertEqual(commands, ["stop"])
        XCTAssertFalse(manager.isBusy)
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testRevokingAccessibilityDuringSetupPreventsInstallAndPermissionRequest() async throws {
        for installed in [false, true] {
            var manager: CaretHelperManager!
            manager = try makeManager(command: { arguments in
                switch arguments.first {
                case "status":
                    manager.updateAvailability(enhanced: true, allowed: false)
                case "install", "authorize", "start":
                    XCTFail("Unexpected helper command after revocation: \(arguments[0])")
                default: break
                }
                return "{\"installed\":\(installed),\"registered\":\(installed),\"enabled\":false,\"selected\":false}"
            })
            await manager.setup()
            XCTAssertFalse(manager.isBusy)
            XCTAssertFalse(manager.isActive)
            XCTAssertNil(manager.error)
            manager = nil
        }
    }

    @MainActor
    func testCancelWhileCheckingPermissionDoesNotStartHelper() async throws {
        var manager: CaretHelperManager!
        var authorized = false
        var selected = false
        var retrying = false
        manager = try makeManager(command: { arguments in
            switch arguments.first {
            case "authorize": authorized = true
            case "status" where authorized && !retrying: manager.cancelPermissionRequest()
            case "start":
                XCTAssertTrue(retrying, "Cancelled setup selected the helper")
                selected = true
            case "stop": selected = false
            default: break
            }
            return "{\"installed\":true,\"registered\":true,\"enabled\":\(authorized),\"selected\":\(selected)}"
        })
        await manager.setup()
        await manager.refresh()
        XCTAssertTrue(manager.status.isReady)
        XCTAssertFalse(selected)
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.isBusy)
        XCTAssertNil(manager.error)

        retrying = true
        await manager.setup()
        XCTAssertTrue(selected)
        XCTAssertTrue(manager.isActive)
        manager = nil
    }

    @MainActor
    func testDisablingEnhancedModeWhileResumingStopsTheHelper() async throws {
        var manager: CaretHelperManager!
        var selected = false
        var trackingStarted = false
        manager = try makeManager(command: { arguments in
            switch arguments.first {
            case "start":
                manager.updateAvailability(enhanced: false, allowed: true)
                selected = true
            case "stop": selected = false
            default: break
            }
            return "{\"installed\":true,\"registered\":true,\"enabled\":true,\"selected\":\(selected)}"
        }, start: { trackingStarted = true; return true })

        await manager.resume()
        XCTAssertFalse(manager.canActivate)
        XCTAssertFalse(selected)
        XCTAssertFalse(trackingStarted)
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(manager.error)
        manager = nil
    }

    @MainActor
    func testAbsentHelperIsNotReinstalledAutomatically() async throws {
        var commands: [String] = []
        let manager = try makeManager(command: { arguments in
            commands.append(arguments[0])
            return #"{"installed":false,"registered":false,"enabled":false,"selected":false}"#
        })
        await manager.restore()
        XCTAssertEqual(commands, ["status"])
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testUninstalledHelperStaysOffOnRefresh() async throws {
        var installed = true
        var commands: [String] = []
        let manager = try makeManager(command: { arguments in
            commands.append(arguments[0])
            if arguments.first == "uninstall" { installed = false }
            return "{\"installed\":\(installed),\"registered\":\(installed),\"enabled\":\(installed),\"selected\":\(installed)}"
        })
        await manager.restore()
        XCTAssertTrue(manager.isActive)
        await manager.uninstall()
        commands.removeAll()
        await manager.refresh()
        XCTAssertEqual(commands, ["status"])
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.status.installed)
    }

    @MainActor
    func testClosingPermissionRequestNeverActivatesOnLateApproval() async throws {
        var manager: CaretHelperManager!
        var starts = 0
        manager = try makeManager(command: { arguments in
            if arguments.first == "authorize" {
                manager.cancelPermissionRequest()
                return "Allowed"
            }
            return #"{"installed":true,"registered":true,"enabled":false,"selected":false}"#
        }, start: { starts += 1; return true })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(manager.error)
        XCTAssertEqual(starts, 0)
        manager = nil
    }

    @MainActor
    func testFailedUninstallTurnsTrackingOffAndRetainsRecoveryState() async throws {
        let manager = try makeManager(command: { arguments in
            if arguments.first == "uninstall" { throw CocoaError(.fileWriteNoPermission) }
            return #"{"installed":true,"registered":true,"enabled":true,"selected":true}"#
        })
        await manager.setup()
        XCTAssertTrue(manager.isActive)
        await manager.uninstall()
        XCTAssertFalse(manager.isActive)
        XCTAssertTrue(manager.status.installed)
        XCTAssertNotNil(manager.error)
    }

    @MainActor
    func testConcurrentRefreshesShareStatusCheckAndKeepCachedStatusVisible() async throws {
        let requested = expectation(description: "Refresh requested status")
        let joined = expectation(description: "Second caller joined refresh")
        var checks = 0
        var response: CheckedContinuation<String, Never>?
        let cached = #"{"installed":true,"registered":true,"enabled":false,"selected":false}"#
        let missing = #"{"installed":false,"registered":false,"enabled":false,"selected":false}"#
        let manager = try makeManager(command: { arguments in
            XCTAssertEqual(arguments, ["status", "--json"])
            checks += 1
            if checks == 2 {
                return await withCheckedContinuation {
                    response = $0
                    requested.fulfill()
                }
            }
            return cached
        })
        await manager.refresh()
        XCTAssertTrue(manager.status.installed)

        let first = Task { await manager.refresh() }
        await fulfillment(of: [requested], timeout: 2)
        var secondCompleted = false
        let second = Task {
            joined.fulfill()
            await manager.refresh()
            secondCompleted = true
        }
        await fulfillment(of: [joined], timeout: 2)
        XCTAssertEqual(checks, 2)
        XCTAssertFalse(secondCompleted)
        XCTAssertTrue(manager.status.installed)
        XCTAssertFalse(manager.isBusy)
        response?.resume(returning: missing)
        await first.value
        await second.value
        XCTAssertFalse(manager.status.installed)
        XCTAssertTrue(secondCompleted)

        await manager.refresh()
        XCTAssertEqual(checks, 3, "A later refresh must perform a new check")
        XCTAssertTrue(manager.status.installed)
    }

    @MainActor
    func testSharedRefreshFailureReleasesTaskForRetry() async throws {
        let requested = expectation(description: "Status check started")
        let joined = expectation(description: "Second refresh started")
        var checks = 0
        var response: CheckedContinuation<String, Error>?
        let manager = try makeManager(command: { _ in
            checks += 1
            if checks == 1 {
                return try await withCheckedThrowingContinuation {
                    response = $0
                    requested.fulfill()
                }
            }
            return #"{"installed":true,"registered":true,"enabled":false,"selected":false}"#
        })
        let first = Task { await manager.refresh() }
        await fulfillment(of: [requested], timeout: 2)
        let second = Task {
            joined.fulfill()
            await manager.refresh()
        }
        await fulfillment(of: [joined], timeout: 2)
        response?.resume(throwing: CocoaError(.fileReadUnknown))
        await first.value
        await second.value
        XCTAssertEqual(checks, 1)
        XCTAssertNotNil(manager.error)
        await manager.refresh()
        XCTAssertEqual(checks, 2)
        XCTAssertTrue(manager.status.installed)
    }

    @MainActor
    func testUninstallInvalidatesInFlightRefresh() async throws {
        let requested = expectation(description: "Refresh is waiting for status")
        var checks = 0
        var response: CheckedContinuation<String, Never>?
        var starts = 0
        let manager = try makeManager(command: { arguments in
            if arguments.first == "status" {
                checks += 1
                if checks == 1 {
                    return await withCheckedContinuation {
                        response = $0
                        requested.fulfill()
                    }
                }
            }
            return #"{"installed":false,"registered":false,"enabled":false,"selected":false}"#
        }, start: { starts += 1; return true })
        let refresh = Task { await manager.refresh() }
        await fulfillment(of: [requested], timeout: 2)
        await manager.uninstall()
        response?.resume(returning: #"{"installed":true,"registered":true,"enabled":true,"selected":true}"#)
        await refresh.value
        XCTAssertFalse(manager.status.installed)
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(starts, 0)
    }
}
