import Combine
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
                             confirm: @escaping () -> Void = {},
                             suspended: @escaping () -> Bool = { false },
                             stop: @escaping () -> Void = {},
                             retries: RetryGate? = nil) throws -> CaretHelperManager {
        try bundle(at: destination, version: "current")
        let retries = retries ?? RetryGate()
        let manager = CaretHelperManager(command: command,
                                         helperURL: destination, installedURL: destination,
                                         startTracking: start, isTrackingConnected: connected,
                                         confirmConnection: confirm,
                                         isTrackingSuspended: suspended, stopTracking: stop,
                                         retrySleep: { await retries.wait($0) }, uptime: { retries.uptime })
        manager.updateAvailability(enhanced: true, allowed: true)
        return manager
    }

    /// Holds automatic retries until the test lets their delay pass.
    private final class RetryGate {
        var uptime: TimeInterval = 0
        private(set) var delays: [TimeInterval] = []
        private(set) var elapsed = 0
        private var waiting: [AsyncStream<Void>.Continuation] = []

        @MainActor
        func wait(_ delay: TimeInterval) async {
            delays.append(delay)
            let wake = AsyncStream<Void> { waiting.append($0) }
            var iterator = wake.makeAsyncIterator()
            _ = await iterator.next()
            elapsed += 1
        }

        func fire() {
            let ready = waiting
            waiting = []
            ready.forEach { $0.finish() }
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
            case "status" where failsStatus: throw CocoaError(.fileReadUnknown)
            case "uninstall" where failsUninstall, "install" where failsInstall,
                 "authorize" where failsAuthorize: throw CocoaError(.fileWriteNoPermission)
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
    func testTransientStatusFailureDuringRetryContinuesBackoff() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        await waitUntil("The failed start schedules a retry") { retries.delays == [5] }
        helper.failsStatus = true
        await manager.refresh()
        retries.fire()
        await waitUntil("The failed status check schedules the next retry") { retries.delays == [5, 10] }
        XCTAssertEqual(manager.error, CocoaError(.fileReadUnknown).localizedDescription)
        XCTAssertEqual(helper.starts, 1)

        helper.failsStatus = false
        helper.connects = true
        retries.fire()
        await waitUntil("A later status check restores tracking") { manager.isActive }
        XCTAssertEqual(helper.starts, 2)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testRetryDoesNotJoinARefreshInvalidatedBySetup() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let requested = expectation(description: "Initial refresh is waiting for status")
        var response: CheckedContinuation<String, Never>?
        let manager = try makeManager(command: { arguments in
            if arguments.first == "status", response == nil {
                return await withCheckedContinuation {
                    response = $0
                    requested.fulfill()
                }
            }
            return try helper.run(arguments)
        }, start: {
            helper.starts += 1
            return helper.connects
        }, retries: retries)
        let initial = Task { await manager.refresh() }
        await fulfillment(of: [requested], timeout: 2)
        await manager.setup()
        await waitUntil("Failed setup schedules a retry") { retries.delays == [5] }
        helper.connects = true
        retries.fire()
        await waitUntil("The retry runs while the old status is still pending") { manager.isActive }
        response?.resume(returning: #"{"installed":false,"registered":false,"enabled":false,"selected":false}"#)
        await initial.value
        XCTAssertEqual(helper.starts, 2)
        XCTAssertTrue(manager.status.isReady)
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testRepeatedStatusFailuresExhaustRetryBudget() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.failsStatus = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        let expected: [TimeInterval] = [5, 10, 20, 40, 80]
        for attempt in 1...expected.count {
            await waitUntil("Status retry \(attempt) scheduled") { retries.delays == Array(expected.prefix(attempt)) }
            retries.fire()
            await waitUntil("Status retry \(attempt) ran") { helper.commands.count == attempt + 1 }
        }
        helper.failsStatus = false
        helper.connects = true
        await manager.refresh()
        XCTAssertEqual(retries.delays, expected)
        XCTAssertEqual(helper.starts, 0)
        await manager.retryAfterWake()
        XCTAssertTrue(manager.isActive)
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
    func testRetryReusesAHelperThatReconnectedDuringTheDelay() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        helper.connected = false
        manager.checkConnection()
        await waitUntil("The loss schedules a retry") { retries.delays == [5] }

        helper.connected = true
        helper.commands = []
        retries.fire()

        await waitUntil("The connection is recognized") { manager.isActive }
        XCTAssertEqual(helper.commands, ["status"])
        XCTAssertEqual(helper.starts, 1)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testSocketReadyRechecksSelectionAndPermissionBeforeRecovery() async throws {
        for enabled in [true, false] {
            let helper = FakeHelper(), retries = RetryGate()
            helper.connects = true
            let manager = try makeManager(helper, retries)
            await manager.restore()
            helper.connected = false
            manager.checkConnection()
            await waitUntil("The disconnect schedules a retry") { retries.delays == [5] }

            helper.commands = []
            helper.enabled = enabled
            helper.selected = !enabled
            helper.connected = true
            manager.checkConnection()
            XCTAssertFalse(manager.isActive)
            await waitUntil("Recovery reads fresh status") { !manager.status.selected || !manager.status.enabled }
            XCTAssertFalse(manager.isActive)
            XCTAssertEqual(helper.commands, ["status"])
            if enabled {
                XCTAssertNotNil(manager.error)
                XCTAssertEqual(retries.elapsed, 0)
                retries.fire()
                await waitUntil("An enabled helper can be selected on retry") { manager.isActive }
                XCTAssertEqual(helper.starts, 2)
            } else {
                XCTAssertNil(manager.error)
                await waitUntil("Losing permission cancels the pending retry") { retries.elapsed == 1 }
                XCTAssertEqual(helper.commands, ["status"])
                XCTAssertFalse(manager.isActive)
            }
        }
    }

    @MainActor
    func testSelectionLostDuringRepeatedReconnectKeepsAccessibilityAvailable() async throws {
        let helper = FakeHelper(), retries = RetryGate(), palette = CaretPalette()
        var confirmations = 0
        let manager = try makeManager(
            command: { try helper.run($0) }, start: {
                XCTAssertFalse(palette.isConnected)
                XCTAssertTrue(helper.selected)
                helper.starts += 1
                palette.receive(.ready)
                return true
            }, connected: { palette.isConnected }, confirm: {
                XCTAssertTrue(helper.selected)
                confirmations += 1
            }, stop: { palette.disconnect() }, retries: retries
        )
        let observation = palette.connectionChecks.sink { manager.checkConnection() }
        defer { observation.cancel() }
        await manager.restore()
        XCTAssertEqual(confirmations, 1)
        palette.disconnect()
        await waitUntil("The disconnect schedules a retry") { retries.delays == [5] }
        palette.receive(.ready)
        await waitUntil("The first reconnect is checked immediately") { manager.isActive }
        XCTAssertEqual(confirmations, 2)
        helper.commands = []

        palette.disconnect()
        await waitUntil("The next connection must wait") { retries.delays == [5, 10] }
        helper.selected = false
        palette.receive(.ready)
        palette.heartbeat()
        XCTAssertEqual(palette.connection.fallback(enabled: true, secureInput: false) { .waiting }, .available)
        XCTAssertEqual(confirmations, 2)
        XCTAssertTrue(helper.commands.isEmpty)
        retries.fire()
        await waitUntil("The retry selects and verifies a fresh connection") { manager.isActive }
        XCTAssertEqual(helper.starts, 2)
        XCTAssertEqual(confirmations, 3)
    }

    @MainActor
    func testSocketLossDuringRecoveryCheckKeepsTheRetry() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        var disconnectDuringStatus = false
        let manager = try makeManager(command: { arguments in
            if arguments.first == "status", disconnectDuringStatus { helper.connected = false }
            return try helper.run(arguments)
        }, start: {
            helper.starts += 1
            helper.connected = true
            return true
        }, connected: { helper.connected }, retries: retries)
        await manager.restore()
        helper.connected = false
        manager.checkConnection()
        await waitUntil("The disconnect schedules a retry") { retries.delays == [5] }

        disconnectDuringStatus = true
        helper.connected = true
        manager.checkConnection()
        await waitUntil("The socket disappears during the check") { !helper.connected }
        XCTAssertFalse(manager.isActive)
        disconnectDuringStatus = false
        retries.fire()
        await waitUntil("The retry restores tracking") { manager.isActive }
        XCTAssertEqual(helper.starts, 2)
    }

    @MainActor
    func testSocketRecoveryCountsStableTimeFromReadyDuringBackoff() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        helper.commands = []

        let delays: [TimeInterval] = [5, 10, 20, 40, 80]
        for attempt in 1...delays.count {
            retries.uptime += 1
            helper.connected = false
            manager.checkConnection()
            await waitUntil("Brief recoveries keep the backoff") { retries.delays == Array(delays.prefix(attempt)) }

            retries.uptime += 1
            helper.connected = true
            manager.checkConnection()
            if attempt == delays.count {
                retries.uptime += 59
                manager.checkConnection() // Another sample while verification is pending.
            }
            if attempt > 1 { retries.fire() }
            await waitUntil("Fresh status confirms recovery") { manager.isActive }
            XCTAssertNil(manager.error)
            await waitUntil("Only the first reconnect skips the delay") { retries.elapsed == attempt }
        }

        manager.checkConnection() // A subsequent sample must not restart the stability clock.
        retries.uptime += 21
        helper.connected = false
        manager.checkConnection()
        await waitUntil("The stable socket earns a fresh retry budget") { retries.delays == delays + [5] }
        XCTAssertEqual(helper.commands, Array(repeating: "status", count: delays.count))
        helper.connected = true
        manager.checkConnection()
        await waitUntil("A stable connection restores quick recovery") { manager.isActive }
        XCTAssertEqual(helper.starts, 1)
    }

    @MainActor
    func testSocketReplacementDuringDelayedStatusKeepsBackoff() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connected = true
        helper.selected = true
        var holdStatus = false
        var releaseStatus: CheckedContinuation<Void, Never>?
        var confirmations = 0
        let manager = try makeManager(command: { arguments in
            let result = try helper.run(arguments)
            if holdStatus {
                holdStatus = false
                await withCheckedContinuation { releaseStatus = $0 }
            }
            return result
        }, connected: { helper.connected }, confirm: { confirmations += 1 }, retries: retries)
        await manager.restore()
        XCTAssertEqual(confirmations, 1)
        helper.commands = []
        for attempt in 1...2 {
            helper.connected = false
            manager.checkConnection()
            await waitUntil("Disconnect schedules a retry") { retries.delays.count == attempt }
            helper.connected = true
            manager.checkConnection()
            if attempt == 1 {
                await waitUntil("The first reconnect is checked immediately") { manager.isActive }
            }
        }
        let early = expectation(description: "Second reconnect bypassed the delay")
        early.isInverted = true
        let observation = manager.$status.dropFirst().sink { _ in early.fulfill() }
        await fulfillment(of: [early], timeout: 0.1)
        observation.cancel()
        XCTAssertEqual(helper.commands, ["status"])
        XCTAssertEqual(confirmations, 2, "Only the first reconnect can start tracking before its delay")

        holdStatus = true
        retries.fire()
        await waitUntil("The delayed check is pending") { releaseStatus != nil }
        helper.connected = false
        manager.checkConnection()
        helper.connected = true
        manager.checkConnection()
        releaseStatus?.resume()
        await waitUntil("A replacement defers verification to the next retry") { retries.delays == [5, 10, 20] }
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(confirmations, 2, "The previous socket's status cannot enable the replacement")
        retries.fire()
        await waitUntil("The replacement is verified") { manager.isActive }
        XCTAssertEqual(confirmations, 3)
        XCTAssertEqual(helper.commands, ["status", "status", "status"])
    }

    @MainActor
    func testRetryAndWakeWaitForAllSuspensionsToEnd() async throws {
        let helper = FakeHelper(), retries = RetryGate(), palette = CaretPalette()
        var stops = 0
        let manager = try makeManager(command: { try helper.run($0) }, start: {
            helper.starts += 1
            helper.connected = true
            return true
        }, connected: { helper.connected }, suspended: { palette.isSuspended },
           stop: { stops += 1; palette.stop() }, retries: retries)
        await manager.restore()
        helper.connected = false
        helper.selected = false
        manager.checkConnection()
        await waitUntil("The disconnect schedules a retry") { retries.delays == [5] }
        helper.commands = []
        stops = 0
        palette.handleLifecycleEvent(reason: .displaySleep, suspended: true)
        palette.handleLifecycleEvent(reason: .inactiveSession, suspended: true)
        palette.handleLifecycleEvent(reason: .systemSleep, suspended: true)
        retries.fire()
        await waitUntil("The pending timer fires during suspension") { retries.elapsed == 1 }
        await manager.refresh()
        palette.handleLifecycleEvent(reason: .systemSleep, suspended: false)
        await manager.retryAfterWake()
        helper.connected = true
        manager.checkConnection()
        XCTAssertFalse(manager.isActive)
        helper.connected = false
        palette.handleLifecycleEvent(reason: .displaySleep, suspended: false)
        await manager.retryAfterWake()
        await manager.resume()
        XCTAssertEqual(stops, 0)
        XCTAssertTrue(helper.commands.isEmpty)
        XCTAssertEqual(helper.starts, 1)

        palette.handleLifecycleEvent(reason: .inactiveSession, suspended: false)
        await manager.retryAfterWake()
        XCTAssertTrue(manager.isActive)
        XCTAssertEqual(helper.starts, 2)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testWakeReusesHelperReconnectedDuringSuspensionUnlessVersionChanged() async throws {
        let bundled = root.appendingPathComponent("Bundled.app")
        try bundle(at: destination, version: "current")
        for updated in [false, true] {
            try bundle(at: bundled, version: "current")
            let helper = FakeHelper(), retries = RetryGate()
            var suspended = false
            let manager = CaretHelperManager(
                command: { arguments in
                    let result = try helper.run(arguments)
                    if arguments.first == "install" { try self.bundle(at: self.destination, version: "new") }
                    return result
                }, helperURL: bundled, installedURL: destination,
                startTracking: { helper.starts += 1; helper.connected = true; return true },
                isTrackingConnected: { helper.connected }, isTrackingSuspended: { suspended },
                stopTracking: { helper.connected = false }, retrySleep: { await retries.wait($0) })
            manager.updateAvailability(enhanced: true, allowed: true)
            await manager.restore()
            XCTAssertTrue(manager.isActive)
            helper.commands = []

            suspended = true
            helper.connected = false
            manager.checkConnection()
            helper.connected = true
            manager.checkConnection()
            XCTAssertFalse(manager.isActive)
            if updated { try bundle(at: bundled, version: "new") }

            suspended = false
            await manager.retryAfterWake()
            XCTAssertTrue(manager.isActive)
            XCTAssertNil(manager.error)
            XCTAssertEqual(helper.commands.first, "status")
            XCTAssertEqual(helper.commands.filter { $0 != "status" }, updated ? ["install", "start"] : [])
            XCTAssertEqual(helper.starts, updated ? 2 : 1)
            XCTAssertTrue(retries.delays.isEmpty)
        }
    }

    @MainActor
    func testWakeIgnoresPreSleepSelectionAndKeepsRetriesAfterStatusFailure() async throws {
        for failsWakeCheck in [false, true] {
            let helper = FakeHelper(), retries = RetryGate()
            let requested = expectation(description: "Pre-sleep status still shows the helper selected")
            var finishStatus: CheckedContinuation<Void, Never>?
            var holdStatus = false
            var suspended = false
            let manager = try makeManager(command: { arguments in
                let result = try helper.run(arguments)
                if arguments.first == "status", holdStatus {
                    holdStatus = false
                    await withCheckedContinuation {
                        finishStatus = $0
                        requested.fulfill()
                    }
                }
                return result
            }, start: {
                helper.connected = true
                return true
            }, connected: { helper.connected }, suspended: { suspended },
               stop: { helper.connected = false }, retries: retries)
            await manager.restore()
            XCTAssertTrue(manager.isActive)
            XCTAssertTrue(helper.selected)
            holdStatus = true
            let beforeSleep = Task { await manager.refresh() }
            await fulfillment(of: [requested], timeout: 2)

            suspended = true
            helper.connected = false
            manager.checkConnection()
            helper.connected = true
            manager.checkConnection()
            helper.selected = false
            helper.commands = []
            helper.failsStatus = failsWakeCheck
            suspended = false
            let wake = Task { await manager.retryAfterWake() }
            await waitUntil("Wake checks status independently") { manager.isActive || retries.delays == [5] }
            finishStatus?.resume()
            await beforeSleep.value
            await wake.value

            if failsWakeCheck {
                XCTAssertFalse(manager.isActive)
                XCTAssertNotNil(manager.error)
                helper.failsStatus = false
                retries.fire()
                await waitUntil("The retry reselects the helper") { manager.isActive }
            }
            XCTAssertEqual(helper.commands.filter { $0 == "start" }.count, 1)
            XCTAssertTrue(helper.selected)
            XCTAssertTrue(manager.isActive)
            XCTAssertNil(manager.error)
        }
    }

    @MainActor
    func testSocketAttachingDuringWakeNeedsItsOwnSelectionCheck() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let checking = expectation(description: "Wake status captured the previous selection")
        var finishStatus: CheckedContinuation<Void, Never>?
        var holdStatus = false
        var suspended = false
        let manager = try makeManager(command: { arguments in
            let result = try helper.run(arguments)
            if arguments.first == "status", holdStatus {
                holdStatus = false
                await withCheckedContinuation {
                    finishStatus = $0
                    checking.fulfill()
                }
            }
            return result
        }, start: {
            helper.connected = true
            return true
        }, connected: { helper.connected }, suspended: { suspended },
           stop: { helper.connected = false }, retries: retries)
        await manager.restore()
        suspended = true
        helper.connected = false
        manager.checkConnection()

        suspended = false
        holdStatus = true
        let wake = Task { await manager.retryAfterWake() }
        await fulfillment(of: [checking], timeout: 2)
        XCTAssertTrue(helper.selected)
        helper.commands = []
        helper.selected = false
        helper.connected = true
        manager.checkConnection()
        manager.checkConnection()
        await waitUntil("The new socket's selection is restored") { manager.isActive && helper.selected }
        finishStatus?.resume()
        await wake.value
        XCTAssertEqual(helper.commands.filter { $0 == "start" }.count, 1)
        XCTAssertTrue(manager.isActive)
        XCTAssertTrue(helper.selected)
        XCTAssertNil(manager.error)
        XCTAssertTrue(retries.delays.isEmpty)
    }

    @MainActor
    func testWakeRepeatsFinalSelectionCheckDuringRetryAndResume() async throws {
        try await verifyFinalSelectionCheck(after: .wake)
    }

    @MainActor
    func testSocketReplacementRepeatsFinalSelectionCheckDuringRetryAndResume() async throws {
        try await verifyFinalSelectionCheck(after: .replacement)
    }

    @MainActor
    func testSocketSamplesDoNotRepeatFinalSelectionCheckDuringRetryAndResume() async throws {
        try await verifyFinalSelectionCheck(after: .sample)
    }

    private enum TrackingEvent { case wake, replacement, sample }

    @MainActor
    private func verifyFinalSelectionCheck(after event: TrackingEvent) async throws {
        for resuming in [false, true] {
            let helper = FakeHelper(), retries = RetryGate()
            let checking = expectation(description: "Tracking started and the final status check is pending")
            var finishStatus: CheckedContinuation<Void, Never>?
            var suspended = false
            let manager = try makeManager(command: { arguments in
                let result = try helper.run(arguments)
                if arguments.first == "status", helper.starts == 2, finishStatus == nil {
                    await withCheckedContinuation {
                        finishStatus = $0
                        checking.fulfill()
                    }
                }
                return result
            }, start: {
                helper.starts += 1
                helper.connected = helper.connects
                return helper.connects
            }, connected: { helper.connected }, suspended: { suspended },
               stop: { helper.connected = false }, retries: retries)
            helper.connects = resuming
            await manager.restore()
            if !resuming { await waitUntil("A retry is scheduled") { retries.delays == [5] } }
            helper.connects = true
            let attempt = Task {
                if resuming { await manager.retryAfterWake() } else { retries.fire() }
            }
            await fulfillment(of: [checking], timeout: 2)
            XCTAssertTrue(helper.selected)
            XCTAssertTrue(helper.connected)
            XCTAssertEqual(manager.operation, .activating)

            helper.commands = []
            switch event {
            case .wake:
                suspended = true
                helper.selected = false
                suspended = false
                await manager.retryAfterWake()
            case .replacement:
                helper.connected = false
                manager.checkConnection()
                helper.selected = false
                helper.connected = true
                manager.checkConnection()
            case .sample:
                manager.checkConnection()
                manager.checkConnection()
            }
            XCTAssertTrue(helper.commands.isEmpty, "An in-flight operation owns the check")
            finishStatus?.resume()
            await attempt.value
            await waitUntil("The pending attempt ends") { !manager.isBusy }
            if event == .sample {
                XCTAssertTrue(manager.isActive)
                XCTAssertTrue(helper.commands.isEmpty)
                continue
            }
            XCTAssertEqual(helper.commands.first, "status")
            XCTAssertFalse(manager.isActive)
            XCTAssertFalse(manager.status.selected)

            let expected: [TimeInterval] = resuming ? [5] : [5, event == .wake ? 5 : 10]
            await waitUntil("Only wake resets the retry budget") { retries.delays == expected }
            retries.fire()
            await waitUntil("The next retry reselects the helper") { manager.isActive }
            XCTAssertTrue(helper.selected)
            XCTAssertFalse(helper.commands.contains("install"))
            XCTAssertFalse(helper.commands.contains("authorize"))
            XCTAssertNil(manager.error)
        }
    }

    @MainActor
    func testUnstableSocketDuringActivationReturnsToDelayedRetry() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        var remainingChanges = 12
        let manager = try makeManager(command: { arguments in
            if arguments.first == "status", helper.selected, remainingChanges > 0 {
                remainingChanges -= 1
                helper.connected.toggle()
            }
            return try helper.run(arguments)
        }, start: {
            helper.connected = true
            return true
        }, connected: { helper.connected }, retries: retries)

        await manager.restore()
        XCTAssertFalse(manager.isBusy)
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(helper.selected)
        XCTAssertGreaterThan(remainingChanges, 0)
        await waitUntil("Repeated socket changes defer activation") { retries.delays == [5] }

        remainingChanges = 0
        retries.fire()
        await waitUntil("A stable socket permits the next attempt") { manager.isActive }
        XCTAssertTrue(helper.selected)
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
            XCTAssertNil(manager.error, "Missing permission or installation supersedes a failed automatic start")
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
        await waitUntil("Cancelling the timer releases the sleeping task") { retries.elapsed == 1 }
        await manager.refresh()
        XCTAssertEqual(helper.starts, 1)

        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertEqual(helper.starts, 2)
        XCTAssertTrue(manager.isActive)
        XCTAssertNil(manager.error)
    }

    @MainActor
    func testExitDuringAutomaticStartStopsAfterTheStartFinishes() async throws {
        try await verifyExitDuringRetry(holdStart: true)
    }

    @MainActor
    func testExitDuringPostStartStatusStopsBeforeVerificationFinishes() async throws {
        try await verifyExitDuringRetry(holdStart: false)
    }

    @MainActor
    private func verifyExitDuringRetry(holdStart: Bool) async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let waiting = expectation(description: "Retry is waiting for the setup command")
        var release: CheckedContinuation<Void, Never>?
        var hold = false
        let manager = try makeManager(command: { arguments in
            if hold, holdStart ? arguments.first == "start" : arguments.first == "status" && helper.selected {
                hold = false
                await withCheckedContinuation {
                    release = $0
                    waiting.fulfill()
                }
            }
            return try helper.run(arguments)
        }, start: {
            helper.starts += 1
            return helper.connects
        }, retries: retries)
        await manager.restore()
        await waitUntil("The initial failure schedules a retry") { retries.delays == [5] }
        helper.commands = []
        helper.connects = true
        hold = true
        retries.fire()
        await fulfillment(of: [waiting], timeout: 2)
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(helper.selected, !holdStart)

        manager.stopSourceOnExit()
        manager.stopSourceOnExit()
        XCTAssertFalse(manager.canActivate)
        if holdStart {
            XCTAssertFalse(helper.commands.contains("stop"))
        } else {
            await waitUntil("Exit deselects the provisional source immediately") { !helper.selected }
        }
        release?.resume()
        await waitUntil("Exit finishes after the start command") { !manager.isBusy && !helper.selected }
        XCTAssertEqual(helper.commands.filter { $0 != "status" }, ["start", "stop"])
        XCTAssertEqual(helper.starts, 1)
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(retries.delays, [5])
    }

    @MainActor
    func testExitDuringAutomaticUpdateLeavesTheHelperDeselected() async throws {
        let update = root.appendingPathComponent("Update.app")
        try bundle(at: update, version: "new")
        try bundle(at: destination, version: "old")
        let helper = FakeHelper(), retries = RetryGate()
        helper.selected = true
        helper.failsStatus = true
        let installing = expectation(description: "The installer deselected the old helper")
        var finishInstall: CheckedContinuation<Void, Never>?
        let manager = CaretHelperManager(
            command: { arguments in
                if arguments.first == "install" {
                    let wasSelected = helper.selected
                    helper.selected = false
                    await withCheckedContinuation {
                        finishInstall = $0
                        installing.fulfill()
                    }
                    // The standalone installer restores the previous selection on return.
                    if wasSelected, !arguments.contains("--no-reselect") { helper.selected = true }
                }
                return try helper.run(arguments)
            }, helperURL: update, installedURL: destination,
            startTracking: { XCTFail("Tracking started after exit"); return false },
            isTrackingConnected: { false }, stopTracking: {}, retrySleep: { await retries.wait($0) })
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        await waitUntil("The failed status check schedules a retry") { retries.delays == [5] }
        helper.failsStatus = false
        retries.fire()
        await fulfillment(of: [installing], timeout: 2)
        XCTAssertEqual(manager.operation, .installing)
        manager.stopSourceOnExit()
        finishInstall?.resume()
        await waitUntil("The update finishes") { !manager.isBusy }
        XCTAssertFalse(helper.selected)
        XCTAssertFalse(helper.commands.contains("start"))
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(retries.delays, [5])
    }

    @MainActor
    func testExitCancelsBackoffWithoutStoppingAnUnselectedHelperAgain() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        await waitUntil("The failed start schedules a retry") { retries.delays == [5] }
        helper.commands = []
        manager.stopSourceOnExit()
        await waitUntil("Exit cancels the timer") { retries.elapsed == 1 }
        helper.connects = true
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        await manager.retryAfterWake()
        XCTAssertTrue(helper.commands.isEmpty)
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.canActivate)
    }

    @MainActor
    func testExitStopsAnActiveSourceOnlyOnce() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        XCTAssertTrue(manager.isActive)
        helper.commands = []
        manager.stopSourceOnExit()
        manager.stopSourceOnExit()
        await waitUntil("Exit stops the active source") { !helper.selected }
        XCTAssertEqual(helper.commands, ["stop"])
        XCTAssertFalse(manager.isActive)
        XCTAssertTrue(retries.delays.isEmpty)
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
        await waitUntil("The cancelled retry returns") { retries.elapsed == 1 }
        XCTAssertTrue(helper.commands.isEmpty)
        await manager.refresh()
        await manager.retryAfterWake()
        XCTAssertEqual(helper.starts, 1)
        XCTAssertFalse(manager.isActive)

        await manager.setup()
        XCTAssertTrue(manager.isActive, "The user can still turn it back on")
    }

    @MainActor
    func testFailedUninstallDeselectsTheHelperAfterARetryFinishes() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try makeManager(helper, retries)
        await manager.restore()
        await waitUntil("The failure schedules a retry") { retries.delays == [5] }
        helper.connects = true
        retries.fire()
        await waitUntil("The retry completes before removal is confirmed") { manager.isActive && !manager.isBusy }
        XCTAssertTrue(helper.selected)
        helper.failsUninstall = true
        helper.commands = []
        await manager.uninstall()
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(helper.selected)
        XCTAssertNotNil(manager.error)
        XCTAssertEqual(helper.commands.filter { ["uninstall", "stop"].contains($0) }, ["uninstall", "stop"])
    }

    @MainActor
    func testFailedUninstallDeselectsTheHelperSelectedByAnInFlightRetry() async throws {
        for cancelRemoval in [false, true] {
            let helper = FakeHelper(), retries = RetryGate()
            helper.failsUninstall = true
            let selected = expectation(description: "The retry selected the helper before tracking started")
            let confirmed = expectation(description: "Uninstall confirmed")
            var finishStart: CheckedContinuation<Void, Never>?
            let manager = try makeManager(command: { arguments in
                if arguments.first == "stop" { try Task.checkCancellation() }
                let result = try helper.run(arguments)
                if arguments.first == "start", helper.starts == 1 {
                    await withCheckedContinuation {
                        finishStart = $0
                        selected.fulfill()
                    }
                }
                return result
            }, start: {
                helper.starts += 1
                return false
            }, connected: { false }, retries: retries)
            await manager.restore()
            await waitUntil("The failed start schedules a retry") { retries.delays == [5] }
            helper.commands = []
            retries.fire()
            await fulfillment(of: [selected], timeout: 2)
            XCTAssertTrue(helper.selected)
            XCTAssertFalse(manager.isActive)
            let removal = Task {
                confirmed.fulfill()
                await manager.uninstall()
            }
            await fulfillment(of: [confirmed], timeout: 2)
            if cancelRemoval { removal.cancel() }
            finishStart?.resume()
            await removal.value
            XCTAssertEqual(helper.commands.filter { $0 != "status" }, ["start", "uninstall", "stop"])
            XCTAssertEqual(manager.error, CocoaError(.fileWriteNoPermission).localizedDescription)
            XCTAssertFalse(helper.selected)
            XCTAssertFalse(manager.status.selected)
            XCTAssertTrue(manager.status.installed)
            XCTAssertFalse(manager.isBusy)
            XCTAssertFalse(manager.isActive)
            await manager.refresh()
            await manager.retryAfterWake()
            XCTAssertEqual(helper.starts, 1)
            XCTAssertEqual(retries.delays, [5])
        }
    }

    @MainActor
    func testConfirmedUninstallWaitsForInFlightAutomaticActivation() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let activating = expectation(description: "Automatic activation is checking status")
        let confirmed = expectation(description: "Uninstall confirmed")
        var finishStatus: CheckedContinuation<Void, Never>?
        var holdActivation = false
        let manager = try makeManager(command: { arguments in
            if holdActivation, arguments.first == "status", helper.commands == ["status"] {
                holdActivation = false
                await withCheckedContinuation {
                    finishStatus = $0
                    activating.fulfill()
                }
            }
            if arguments.first == "uninstall" { helper.installed = false }
            return try helper.run(arguments)
        }, start: {
            helper.starts += 1
            return helper.connects
        }, retries: retries)
        await manager.restore()
        await waitUntil("The initial failure schedules a retry") { retries.delays == [5] }
        helper.commands = []
        helper.connects = true
        holdActivation = true
        retries.fire()
        await fulfillment(of: [activating], timeout: 2)
        XCTAssertEqual(manager.operation, .activating)

        let removal = Task {
            confirmed.fulfill()
            await manager.uninstall()
        }
        await fulfillment(of: [confirmed], timeout: 2)
        XCTAssertFalse(helper.commands.contains("uninstall"), "Removal must wait for the active command")
        finishStatus?.resume()
        await removal.value
        XCTAssertEqual(helper.commands.filter { $0 == "uninstall" }.count, 1)
        XCTAssertFalse(manager.status.installed)
        XCTAssertFalse(manager.isBusy)
        XCTAssertNil(manager.error)

        // A stale enabled/selected response must not undo the confirmed removal.
        helper.installed = true
        helper.selected = true
        await manager.refresh()
        await manager.retryAfterWake()
        manager.checkConnection()
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(helper.commands.contains("start"))
        XCTAssertEqual(helper.starts, 1)
        XCTAssertEqual(retries.delays, [5])
    }

    @MainActor
    func testFailedUpdateIsNotRetriedUntilSetup() async throws {
        let update = root.appendingPathComponent("Update.app")
        try bundle(at: update, version: "new")
        try bundle(at: destination, version: "old")
        let helper = FakeHelper(), retries = RetryGate()
        helper.failsInstall = true
        helper.connects = true
        var revokeDuringInstall = false
        var manager: CaretHelperManager!
        manager = CaretHelperManager(
            command: { arguments in
                if arguments.first == "install", revokeDuringInstall {
                    manager.updateAvailability(enhanced: true, allowed: false)
                }
                let result = try helper.run(arguments)
                if arguments.first == "install" { try self.bundle(at: self.destination, version: "new") }
                return result
            }, helperURL: update, installedURL: destination,
            startTracking: { helper.connected = true; return true },
            isTrackingConnected: { helper.connected }, stopTracking: { helper.connected = false },
            retrySleep: { await retries.wait($0) }, uptime: { retries.uptime })
        defer { manager = nil }
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertNotNil(manager.error)

        // Each install stops the helper and saves another backup.
        await manager.refresh()
        await manager.retryAfterWake()
        XCTAssertEqual(helper.commands.filter { $0 == "install" }.count, 1)
        XCTAssertEqual(retries.delays, [])

        revokeDuringInstall = true
        await manager.setup()
        XCTAssertFalse(manager.canActivate)
        revokeDuringInstall = false
        helper.failsInstall = false
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        await manager.retryAfterWake()
        XCTAssertEqual(helper.commands.filter { $0 == "install" }.count, 2)
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(manager.error, CocoaError(.fileWriteNoPermission).localizedDescription)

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
                if arguments[0] == "install" { manager.updateAvailability(enhanced: false, allowed: true) }
                return try helper.run(arguments)
            }, helperURL: update, installedURL: destination,
            startTracking: { true }, isTrackingConnected: { true }, stopTracking: {},
            retrySleep: { await retries.wait($0) }, uptime: { retries.uptime })
        defer { manager = nil }
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertEqual(helper.commands.filter { $0 == "install" }.count, 1)
        XCTAssertEqual(manager.error, CocoaError(.fileWriteNoPermission).localizedDescription)
        XCTAssertTrue(retries.delays.isEmpty)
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
    private func exhaustDisconnectRetries(_ helper: FakeHelper, _ retries: RetryGate) async throws -> CaretHelperManager {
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
        return manager
    }

    @MainActor
    func testHelperThatReconnectsByItselfIsActiveAgain() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try await exhaustDisconnectRetries(helper, retries)
        let starts = helper.starts
        helper.commands = []
        helper.connected = true
        manager.checkConnection()
        XCTAssertFalse(manager.isActive)
        await waitUntil("The recovered helper is still selected and enabled") { manager.isActive }
        XCTAssertNil(manager.error)
        XCTAssertEqual(helper.commands, ["status"])
        XCTAssertEqual(helper.starts, starts, "Nothing needed to be started")
        XCTAssertEqual(retries.delays, [5, 10, 20, 40, 80])
    }

    @MainActor
    func testFlappingHelperWaitsForStableSocketAfterRetriesRunOut() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let manager = try await exhaustDisconnectRetries(helper, retries)
        helper.connected = true
        manager.checkConnection()
        await waitUntil("The first reconnect is checked immediately") { manager.isActive }
        helper.commands = []

        let early = expectation(description: "A brief reconnect launched a status check")
        early.isInverted = true
        let observation = manager.$status.dropFirst().sink { _ in early.fulfill() }
        for _ in 0..<10 {
            helper.connected = false
            manager.checkConnection()
            helper.connected = true
            manager.checkConnection()
            retries.uptime += 59
            manager.checkConnection()
            await Task.yield()
        }
        await fulfillment(of: [early], timeout: 0.1)
        observation.cancel()
        XCTAssertTrue(helper.commands.isEmpty)
        XCTAssertFalse(manager.isActive)

        retries.uptime += 1
        manager.checkConnection()
        manager.checkConnection()
        await waitUntil("One minute of uninterrupted connection permits verification") { manager.isActive }
        XCTAssertEqual(helper.commands, ["status"])
        XCTAssertNil(manager.error)
        XCTAssertEqual(retries.delays, [5, 10, 20, 40, 80])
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
    func testLostPermissionReplacesTheDisconnectErrorAfterWake() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        var suspended = false
        let manager = try makeManager(command: { try helper.run($0) }, start: {
            helper.connected = true
            return true
        }, connected: { helper.connected }, suspended: { suspended }, retries: retries)
        await manager.restore()
        XCTAssertTrue(manager.isActive)
        suspended = true
        helper.connected = false
        manager.checkConnection()
        XCTAssertNotNil(manager.error)
        helper.enabled = false
        helper.commands = []
        suspended = false
        await manager.retryAfterWake()

        XCTAssertNil(manager.error)
        XCTAssertFalse(manager.status.enabled)
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(helper.commands, ["status"])
        XCTAssertTrue(retries.delays.isEmpty)
    }

    @MainActor
    func testLostPermissionSupersedesAnUnreadableStatusDuringRecovery() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.connects = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        helper.connected = false
        manager.checkConnection()
        await waitUntil("Disconnect schedules a retry") { retries.delays == [5] }
        helper.failsStatus = true
        retries.fire()
        await waitUntil("An unreadable status keeps the remaining retries") { retries.delays == [5, 10] }
        XCTAssertEqual(manager.error, CocoaError(.fileReadUnknown).localizedDescription)

        helper.failsStatus = false
        helper.enabled = false
        helper.commands = []
        await manager.refresh()
        await waitUntil("Permission loss cancels the second retry") { retries.elapsed == 2 }
        XCTAssertNil(manager.error)
        XCTAssertFalse(manager.status.enabled)
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(helper.commands, ["status"])
    }

    @MainActor
    func testStatusChecksPreserveThePermissionRequestFailure() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.enabled = false
        helper.failsAuthorize = true
        let manager = try makeManager(helper, retries)
        await manager.setup()
        let failure = CocoaError(.fileWriteNoPermission).localizedDescription
        XCTAssertEqual(manager.error, failure)
        helper.failsStatus = true
        await manager.refresh()
        XCTAssertEqual(manager.error, failure)
        helper.failsStatus = false
        await manager.refresh()
        XCTAssertEqual(manager.error, failure)
        XCTAssertFalse(manager.status.enabled)
        XCTAssertFalse(manager.isActive)
        XCTAssertTrue(retries.delays.isEmpty)
    }

    @MainActor
    func testFailedUninstallDeselectsAHelperAdoptedFromAnExistingConnection() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        helper.selected = true
        helper.connected = true
        helper.failsUninstall = true
        let manager = try makeManager(helper, retries)
        await manager.restore()
        XCTAssertTrue(manager.isActive)
        XCTAssertEqual(helper.commands, ["status"])
        await manager.uninstall()
        XCTAssertEqual(helper.commands, ["status", "uninstall", "stop", "status"])
        XCTAssertEqual(manager.error, CocoaError(.fileWriteNoPermission).localizedDescription)
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(helper.selected)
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
        defer { manager = nil }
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
        var enabled = false
        let retries = RetryGate()
        let manager = try makeManager(command: { arguments in
            if arguments.first == "authorize" { throw CocoaError(.userCancelled) }
            return "{\"installed\":true,\"registered\":true,\"enabled\":\(enabled),\"selected\":\(enabled)}"
        }, start: { starts += 1; return true }, retries: retries)
        await manager.setup()
        enabled = true
        await manager.refresh()
        await manager.retryAfterWake()
        await manager.resume()
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.isBusy)
        XCTAssertNotNil(manager.error)
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(retries.delays, [])
    }

    @MainActor
    func testSetupFailureDuringSleepRemainsVisibleAfterWakeWithoutRetrying() async throws {
        let failures = [
            ("install", "Could not install the helper."),
            ("authorize", "Permission request timed out."),
        ]
        for (command, message) in failures {
            let helper = FakeHelper(), retries = RetryGate()
            helper.installed = command != "install"
            helper.enabled = false
            var suspended = false
            let manager = try makeManager(command: { arguments in
                let result = try helper.run(arguments)
                if arguments.first == command {
                    suspended = true
                    throw NSError(domain: command, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
                }
                return result
            }, start: {
                XCTFail("Failed setup must require another explicit attempt")
                return false
            }, connected: { false }, suspended: { suspended }, retries: retries)
            await manager.setup()
            XCTAssertTrue(suspended)
            XCTAssertFalse(manager.isBusy)
            XCTAssertFalse(manager.isActive)

            helper.installed = true
            helper.enabled = true
            helper.commands = []
            suspended = false
            await manager.retryAfterWake()
            await manager.refresh()
            await manager.resume()
            XCTAssertEqual(manager.error, message)
            XCTAssertEqual(helper.commands, ["status"])
            XCTAssertFalse(manager.isActive)
            XCTAssertTrue(retries.delays.isEmpty)
        }
    }

    @MainActor
    func testSleepDuringInitialSetupCheckOnlyRequestsRetryForDisabledHelper() async throws {
        for (installed, enabled) in [(true, false), (true, true), (false, false)] {
            let helper = FakeHelper(), retries = RetryGate(), palette = CaretPalette()
            helper.installed = installed
            helper.enabled = enabled
            let manager = try makeManager(command: { arguments in
                if arguments.first == "authorize" { helper.enabled = true }
                let result = try helper.run(arguments)
                if helper.commands == ["status"] {
                    palette.handleLifecycleEvent(reason: .displaySleep, suspended: true)
                }
                return result
            }, start: {
                helper.connected = true
                return true
            }, connected: { helper.connected }, suspended: { palette.isSuspended }, retries: retries)

            await manager.setup()
            XCTAssertTrue(palette.isSuspended)
            XCTAssertFalse(manager.isBusy)
            XCTAssertFalse(manager.isActive)
            XCTAssertTrue(helper.commands.allSatisfy { $0 == "status" || $0 == "stop" })
            if enabled { XCTAssertNil(manager.error) }

            palette.handleLifecycleEvent(reason: .displaySleep, suspended: false)
            await manager.retryAfterWake()
            XCTAssertEqual(manager.isActive, enabled)
            XCTAssertFalse(helper.commands.contains("authorize"))
            XCTAssertTrue(retries.delays.isEmpty)
            if !installed {
                XCTAssertNil(manager.error)
                XCTAssertFalse(helper.commands.contains("install"))
                continue
            }
            if !enabled {
                XCTAssertEqual(manager.error, "Cursor Helper still needs permission. Retry setup to continue.".i18n())
                XCTAssertFalse(helper.commands.contains("start"))
                await manager.setup()
                XCTAssertEqual(helper.commands.filter { $0 == "authorize" }.count, 1)
            }
            XCTAssertTrue(manager.isActive)
            XCTAssertNil(manager.error)
            XCTAssertEqual(helper.commands.filter { $0 == "start" }.count, 1)
        }
    }

    @MainActor
    func testSleepAfterUpgradeShowsPermissionGuidanceOnlyForExplicitSetup() async throws {
        let update = root.appendingPathComponent("Update.app")
        try bundle(at: update, version: "new")
        try bundle(at: destination, version: "old")
        for explicit in [false, true] {
            let helper = FakeHelper(), retries = RetryGate()
            var suspended = false
            let manager = CaretHelperManager(
                command: { arguments in
                    if arguments.first == "install" {
                        helper.enabled = false
                        suspended = true
                    }
                    return try helper.run(arguments)
                }, helperURL: update, installedURL: destination,
                startTracking: { XCTFail("A disabled helper cannot track"); return false },
                isTrackingConnected: { false }, isTrackingSuspended: { suspended },
                stopTracking: {}, retrySleep: { await retries.wait($0) })
            manager.updateAvailability(enhanced: true, allowed: true)
            if explicit { await manager.setup() } else { await manager.restore() }
            XCTAssertTrue(suspended)
            suspended = false
            await manager.retryAfterWake()

            XCTAssertEqual(manager.error, explicit ? "Cursor Helper still needs permission. Retry setup to continue.".i18n() : nil)
            XCTAssertFalse(manager.isActive)
            XCTAssertEqual(helper.commands.filter { !["status", "stop"].contains($0) }, ["install"])
            XCTAssertTrue(retries.delays.isEmpty)
        }
    }

    @MainActor
    func testSleepDuringPermissionVerificationResumesApprovedSetupOnWake() async throws {
        try await verifyApprovedSetupAfterSleep(wakeBeforeReply: false)
    }

    @MainActor
    func testWakeDuringPermissionVerificationRechecksApprovalBeforeStarting() async throws {
        try await verifyApprovedSetupAfterSleep(wakeBeforeReply: true)
    }

    @MainActor
    private func verifyApprovedSetupAfterSleep(wakeBeforeReply: Bool) async throws {
        for alreadyInstalled in [true, false] {
            let helper = FakeHelper(), retries = RetryGate(), palette = CaretPalette()
            helper.installed = alreadyInstalled
            helper.enabled = false
            let checking = expectation(description: "Checking the newly approved permission")
            var finishCheck: CheckedContinuation<Void, Never>?
            let manager = try makeManager(command: { arguments in
                if arguments.first == "install" { helper.installed = true }
                if arguments.first == "authorize" { helper.enabled = true }
                let result = try helper.run(arguments)
                if arguments.first == "status", helper.enabled, finishCheck == nil {
                    await withCheckedContinuation {
                        finishCheck = $0
                        checking.fulfill()
                    }
                }
                return result
            }, start: {
                helper.starts += 1
                helper.connected = true
                return true
            }, connected: { helper.connected }, suspended: { palette.isSuspended }, retries: retries)
            let setup = Task { await manager.setup() }
            await fulfillment(of: [checking], timeout: 2)
            XCTAssertEqual(manager.operation, .permission)
            XCTAssertEqual(helper.commands.filter { $0 == "authorize" }.count, 1)
            palette.handleLifecycleEvent(reason: .displaySleep, suspended: true)
            if wakeBeforeReply {
                helper.commands = []
                palette.handleLifecycleEvent(reason: .displaySleep, suspended: false)
                await manager.retryAfterWake()
            }
            finishCheck?.resume()
            await setup.value
            XCTAssertFalse(manager.isBusy)
            if !wakeBeforeReply {
                XCTAssertFalse(manager.isActive)
                XCTAssertFalse(helper.commands.contains("start"))
                XCTAssertNil(manager.error)
                helper.commands = []
                palette.handleLifecycleEvent(reason: .displaySleep, suspended: false)
                await manager.retryAfterWake()
            }

            XCTAssertEqual(helper.commands.first, "status")
            XCTAssertEqual(helper.commands.filter { $0 != "status" }, ["start"])
            XCTAssertTrue(manager.isActive)
            XCTAssertEqual(helper.starts, 1)
            XCTAssertNil(manager.error)
            XCTAssertTrue(retries.delays.isEmpty)
        }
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
    func testSleepAfterFreshInstallRequiresExplicitRetryBeforePermission() async throws {
        for failsVerification in [false, true] {
            let helper = FakeHelper(), retries = RetryGate()
            helper.installed = false
            helper.enabled = false
            var suspended = false
            var verifyInstall = false
            var requests: [[String]] = []
            let manager = try makeManager(command: { arguments in
                switch arguments.first {
                case "install":
                    // Registration can look enabled and selected before the user approves.
                    helper.installed = true
                    helper.enabled = true
                    helper.selected = true
                    verifyInstall = true
                    if !failsVerification { suspended = true }
                case "status" where verifyInstall:
                    verifyInstall = false
                    if failsVerification {
                        suspended = true
                        throw CocoaError(.fileReadUnknown)
                    }
                case "authorize": requests.append(arguments)
                default: break
                }
                return try helper.run(arguments)
            }, start: {
                helper.connected = true
                return true
            }, connected: { helper.connected }, suspended: { suspended }, retries: retries)
            await manager.setup()
            XCTAssertTrue(suspended)
            XCTAssertFalse(manager.isBusy)
            suspended = false
            await manager.retryAfterWake()
            await manager.refresh()
            await manager.resume()
            XCTAssertTrue(requests.isEmpty)
            XCTAssertFalse(helper.commands.contains("start"))
            XCTAssertFalse(manager.isActive)
            XCTAssertTrue(retries.delays.isEmpty)
            if failsVerification {
                XCTAssertEqual(manager.error, CocoaError(.fileReadUnknown).localizedDescription)
            } else {
                XCTAssertEqual(manager.error, "Cursor Helper still needs permission. Retry setup to continue.".i18n())
            }

            await manager.setup()
            XCTAssertEqual(helper.commands.filter { $0 == "install" }.count, 1)
            XCTAssertEqual(requests, [["authorize", "--reopen-settings", "--after-install"]])
            XCTAssertTrue(manager.isActive)
            XCTAssertNil(manager.error)
        }
    }

    @MainActor
    func testFreshInstallRequestsConsentDespiteTransientEnabledStatus() async throws {
        for failure in ["status", "authorize"] {
            var installed = false
            var shouldFail = true
            var authorized = false
            var requests: [[String]] = []
            var starts = 0
            let retries = RetryGate()
            let manager = try makeManager(command: { arguments in
                switch arguments.first {
                case "install": installed = true
                case "status" where installed && failure == "status" && shouldFail:
                    shouldFail = false
                    throw CocoaError(.fileReadUnknown)
                case "authorize":
                    requests.append(arguments)
                    if shouldFail {
                        shouldFail = false
                        throw CocoaError(.userCancelled)
                    }
                    authorized = true
                case "start": XCTAssertTrue(authorized, "Must not select the helper without permission")
                default: break
                }
                return "{\"installed\":\(installed),\"registered\":\(installed),\"enabled\":\(installed),\"selected\":\(installed)}"
            }, start: { starts += 1; return true }, retries: retries)
            let request = ["authorize", "--reopen-settings", "--after-install"]
            await manager.setup()
            await manager.refresh()
            await manager.retryAfterWake()
            await manager.resume()
            XCTAssertEqual(requests, failure == "status" ? [] : [request])
            XCTAssertEqual(retries.delays, [])
            XCTAssertEqual(starts, 0)
            XCTAssertFalse(manager.isActive)
            XCTAssertNotNil(manager.error)

            await manager.setup()
            XCTAssertEqual(requests, failure == "status" ? [request] : [request, request])
            XCTAssertTrue(manager.isActive)
            XCTAssertEqual(starts, 1)
            XCTAssertNil(manager.error)
        }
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
        }, start: { connected = true; return true }, confirm: { XCTFail("Permission was revoked") })
        await manager.setup()
        XCTAssertFalse(manager.isActive)
        XCTAssertNotNil(manager.error)
    }

    @MainActor
    func testHelperReplacedWhileConnectingCannotStartTracking() async throws {
        let helper = FakeHelper(), retries = RetryGate()
        let bundled = root.appendingPathComponent("Bundled.app")
        try bundle(at: bundled, version: "current")
        try bundle(at: destination, version: "current")
        let manager = CaretHelperManager(
            command: { arguments in
                if arguments.first == "status", helper.connected {
                    try self.bundle(at: self.destination, version: "different")
                }
                return try helper.run(arguments)
            }, helperURL: bundled, installedURL: destination,
            startTracking: { helper.connected = true; return true },
            isTrackingConnected: { helper.connected },
            confirmConnection: { XCTFail("The connected helper's version changed during startup") },
            stopTracking: { helper.connected = false }, retrySleep: { await retries.wait($0) })
        manager.updateAvailability(enhanced: true, allowed: true)
        await manager.restore()
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(helper.connected)
        XCTAssertFalse(helper.selected)
        XCTAssertEqual(helper.commands.filter { $0 != "status" }, ["start", "stop"])
        await waitUntil("A failed verification waits for the next retry") { retries.delays == [5] }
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
    func testRevokingAccessibilityDuringFreshSetupDefersOnlyApprovedActivation() async throws {
        enum Step: CaseIterable { case install, verifyInstall, authorize, verifyPermission }
        for step in Step.allCases {
            let helper = FakeHelper(), retries = RetryGate()
            helper.installed = false
            var revokeAfter: Step? = step
            var manager: CaretHelperManager!
            manager = try makeManager(command: { arguments in
                let current: Step?
                switch arguments.first {
                case "install":
                    helper.installed = true
                    current = .install
                case "authorize": current = .authorize
                case "status" where helper.installed:
                    current = helper.commands.contains("authorize") ? .verifyPermission : .verifyInstall
                default: current = nil
                }
                if ["install", "authorize", "start"].contains(arguments[0]) {
                    XCTAssertTrue(manager.canActivate, "Unexpected \(arguments[0]) while Accessibility is disabled")
                }
                let result = try helper.run(arguments)
                if let current, current == revokeAfter {
                    revokeAfter = nil
                    manager.updateAvailability(enhanced: true, allowed: false)
                }
                return result
            }, start: {
                helper.connected = true
                return true
            }, connected: { helper.connected }, retries: retries)
            defer { manager = nil }
            await manager.setup()
            let approved = step == .authorize || step == .verifyPermission
            XCTAssertFalse(manager.canActivate)
            XCTAssertEqual(helper.commands.contains("authorize"), approved)
            XCTAssertFalse(helper.commands.contains("start"))
            XCTAssertFalse(manager.isActive)

            manager.updateAvailability(enhanced: true, allowed: true)
            await manager.restore()
            XCTAssertEqual(manager.isActive, approved)
            if !approved {
                XCTAssertFalse(helper.commands.contains("authorize"))
                XCTAssertEqual(manager.error, "Cursor Helper still needs permission. Retry setup to continue.".i18n())
                await manager.setup()
            }
            XCTAssertTrue(manager.isActive)
            XCTAssertEqual(helper.commands.filter { $0 != "status" && $0 != "stop" }, ["install", "authorize", "start"])
            XCTAssertNil(manager.error)
            XCTAssertTrue(retries.delays.isEmpty)
        }
    }

    @MainActor
    func testRevokingAccessibilityDuringSetupPreventsInstallAndPermissionRequest() async throws {
        for installed in [false, true] {
            var manager: CaretHelperManager!
            var stopped = false
            manager = try makeManager(command: { arguments in
                switch arguments.first {
                case "status" where !stopped:
                    // Abort before rechecking a connection that is being torn down.
                    if manager.canActivate {
                        manager.updateAvailability(enhanced: true, allowed: false)
                    } else {
                        XCTFail("Repeated activation status after Accessibility was revoked")
                    }
                case "stop":
                    stopped = true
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
        await manager.retryAfterWake()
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
    func testRefreshQueuedByAStatusReplyDoesNotJoinTheFinishedCheck() async throws {
        let helper = FakeHelper()
        helper.enabled = false
        let manager = try makeManager(helper, RetryGate())
        var next: Task<Void, Never>?
        let observation = manager.$status.dropFirst().first().sink { _ in
            // A retry can already be queued when the worker returns, before
            // the original caller gets a chance to resume on the main actor.
            next = Task { @MainActor in
                helper.installed = false
                await manager.refresh()
            }
        }
        defer { observation.cancel() }

        await manager.refresh()
        let queued = try XCTUnwrap(next)
        await queued.value
        XCTAssertEqual(helper.commands, ["status", "status"])
        XCTAssertFalse(manager.status.installed)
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
