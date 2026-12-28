import AppKit
import Combine

@MainActor
final class CaretHelperManager: ObservableObject {
    static let shared = CaretHelperManager()

    struct Status: Decodable, Equatable {
        var installed = false
        var registered = false
        var enabled = false
        var selected = false
        var isReady: Bool { installed && registered && enabled }
    }

    enum Operation: Equatable {
        case installing, permission, activating, removing
        var title: String {
            switch self {
            case .installing: return "Installing Cursor Helper…".i18n()
            case .permission: return "Waiting for permission…".i18n()
            case .activating: return "Starting cursor support…".i18n()
            case .removing: return "Uninstalling Cursor Helper…".i18n()
            }
        }
    }

    @Published private(set) var status = Status()
    @Published private(set) var operation: Operation?
    @Published private(set) var error: String?
    @Published private(set) var isActive = false
    private(set) var canActivate = false
    private var subscriptions = Set<AnyCancellable>()
    private var configured = false
    private var runningProcess: Process?
    private var refreshTask: Task<Void, Never>?
    private var stopTask: Task<Void, Never>?
    /// The user cancelled setup or chose to uninstall, or an update failed: only the next setup may start the helper.
    private var setupCancelled = false
    private var retryTask: Task<Void, Never>?
    private var failedAttempts = 0
    private var activeSince: TimeInterval?
    private static let maxRetries = 5
    private var revision = 0
    private let command: (([String]) async throws -> String)?
    private let helperURL: URL?
    private let installedURL: URL?
    private let startTracking: @MainActor () async -> Bool
    private let isTrackingConnected: @MainActor () -> Bool
    private let stopTracking: @MainActor () -> Void
    private let retrySleep: (TimeInterval) async throws -> Void
    private let uptime: () -> TimeInterval

    var isBusy: Bool { operation != nil }

    init(command: (([String]) async throws -> String)? = nil,
         helperURL: URL? = nil, installedURL: URL? = nil,
         startTracking: @escaping @MainActor () async -> Bool = { await CaretPalette.shared.startAndWaitForConnection() },
         isTrackingConnected: @escaping @MainActor () -> Bool = { CaretPalette.shared.isConnected },
         stopTracking: @escaping @MainActor () -> Void = { CaretPalette.shared.stop() },
         retrySleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.command = command
        self.helperURL = helperURL
        self.installedURL = installedURL
        self.startTracking = startTracking
        self.isTrackingConnected = isTrackingConnected
        self.stopTracking = stopTracking
        self.retrySleep = retrySleep
        self.uptime = uptime
    }

    func configure(preferences: PreferencesVM, permissions: PermissionsVM) {
        guard !configured, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        configured = true
        CaretPalette.shared.resumeSource = { [weak self] in
            Task { await self?.resume() }
        }
        preferences.$preferences.map(\.isEnhancedModeEnabled)
            .combineLatest(permissions.$isAccessibilityEnabled)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] enhanced, allowed in
                guard let self = self else { return }
                self.updateAvailability(enhanced: enhanced, allowed: allowed)
                Task { await self.restore() }
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            // The temporary input window activates this app on every CJKV switch; only a user visit needs a status check.
            .filter { _ in !InputSourceSwitcher.isHandlingTemporaryInputWindowActivation }
            .sink { [weak self] _ in Task { await self?.refresh() } }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in Task { await self?.retryAfterWake() } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.stopSourceOnExit() }
            .store(in: &subscriptions)
        CaretPalette.shared.changes
            .sink { [weak self] in self?.checkConnection() }
            .store(in: &subscriptions)
    }

    func checkConnection() {
        guard canActivate, !isBusy else { return }
        if !isActive, failedAttempts > 0, isTrackingConnected() {
            // The helper was still running and connected again by itself.
            retryTask?.cancel()
            retryTask = nil
            isActive = true
            activeSince = uptime()
            error = nil
            return
        }
        guard isActive, !isTrackingConnected() else { return }
        isActive = false
        error = "Cursor Helper disconnected. Choose Set up to reconnect it."
        scheduleRetry()
    }

    func updateAvailability(enhanced: Bool, allowed: Bool) {
        canActivate = enhanced && allowed
        guard !canActivate else { return }
        resetRetries()
        stopTracking()
        isActive = false
        guard stopTask == nil, !isBusy else { return }
        stopTask = Task {
            defer { stopTask = nil }
            guard !canActivate else { return }
            do { _ = try await run(["stop"]) }
            catch { if !canActivate { self.error = error.localizedDescription } }
        }
    }

    private func waitForStop() async {
        while let stopTask = stopTask { await stopTask.value }
    }

    func refresh() async {
        if let refreshTask = refreshTask {
            await refreshTask.value
            return
        }
        guard !isBusy else { return }
        let task = Task { await self.refreshStatus() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func refreshStatus() async {
        await waitForStop()
        guard !isBusy else { return }
        let requestedRevision = revision
        do {
            let newStatus = try await readStatus()
            guard !isBusy, requestedRevision == revision else { return }
            status = newStatus
            if !status.isReady || !status.selected {
                // Stopping publishes a disconnect synchronously; it must not be taken for a lost helper.
                isActive = false
                stopTracking()
            }
            if !status.isReady, failedAttempts > 0 {
                // Setup says what is missing now; the lost connection no longer matters.
                error = nil
                resetRetries()
            }
            if status.isReady, canActivate, !isActive, !setupCancelled,
               error == nil || (retryTask == nil && failedAttempts <= Self.maxRetries) {
                await activate(allowPermission: false)
            }
        } catch {
            guard requestedRevision == revision else { return }
            self.error = error.localizedDescription
            // Reading the status failed during a retry: that used up the attempt, not the rest of them.
            if canActivate, !isActive, !isBusy, !setupCancelled, retryTask == nil, failedAttempts > 0 { scheduleRetry() }
        }
    }

    func retryAfterWake() async {
        resetRetries()
        // While tracking runs, CaretPalette asks for `resume()` itself.
        if !isActive { await refresh() }
    }

    private func resetRetries() {
        retryTask?.cancel()
        retryTask = nil
        failedAttempts = 0
    }

    /// Retries after 5, 10, 20, 40 and 80 seconds, then waits for a wake, a settings change or the user.
    private func scheduleRetry() {
        // A helper that connects but soon crashes again must still run out of retries.
        if let activeSince = activeSince, uptime() - activeSince >= 60 { failedAttempts = 0 }
        activeSince = nil
        retryTask?.cancel()
        retryTask = nil
        failedAttempts += 1
        guard failedAttempts <= Self.maxRetries else { return }
        let delay = 5 * pow(2, Double(failedAttempts - 1))
        retryTask = Task { [weak self, retrySleep] in
            try? await retrySleep(delay)
            guard !Task.isCancelled, let self = self else { return }
            self.retryTask = nil
            await self.refresh()
        }
    }

    func setup() async {
        resetRetries()
        await activate(allowPermission: true, reopenSettings: true)
    }

    func cancelPermissionRequest() {
        guard operation == .permission else { return }
        setupCancelled = true
        runningProcess?.terminate()
    }

    func restore() async {
        await refresh()
    }

    private func activate(allowPermission: Bool, reopenSettings: Bool = false) async {
        guard !isBusy, canActivate else { return }
        revision += 1
        operation = .activating
        defer { operation = nil }
        await waitForStop()
        guard canActivate else { return }
        error = nil
        setupCancelled = false
        do {
            try await checkActivationStatus()
            let needsInitialPermission = !status.installed
            let helper = try bundledHelper()
            let installed = installedURL ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Input Methods/Cursor Helper.app")
            if !status.installed || !Self.sameVersion(helper, installed) {
                // Automatic activation must never reinstall a removed helper.
                guard status.installed || allowPermission else {
                    throw Failure("The cursor helper is missing. Choose Set up to install it again.")
                }
                operation = .installing
                stopTracking()
                isActive = false
                _ = try await run(["install", helper.path])
                operation = .activating
                try await checkActivationStatus()
            }
            if needsInitialPermission || !status.enabled {
                guard allowPermission else {
                    throw Failure("Cursor support needs permission. Choose Set up to allow the helper.")
                }
                operation = .permission
                var arguments = ["authorize"]
                if reopenSettings { arguments.append("--reopen-settings") }
                if needsInitialPermission { arguments.append("--after-install") }
                _ = try await run(arguments)
                guard !setupCancelled else { return }
                try await checkActivationStatus()
            }
            guard status.isReady else {
                throw Failure("Cursor support could not start. Check Enhanced Mode and the helper permission, then try again.")
            }
            operation = .activating
            _ = try await run(["start"])
            try await checkActivationStatus()
            guard status.isReady, status.selected else {
                throw Failure("The cursor helper could not start. Try again.")
            }
            let started = await startTracking()
            guard started else {
                throw Failure("Cursor Helper did not connect. Choose Try again to restart cursor support.")
            }
            try await checkActivationStatus()
            guard status.isReady, status.selected, isTrackingConnected() else {
                throw Failure("The cursor helper could not start. Try again.")
            }
            isActive = true
            activeSince = uptime()
        } catch {
            await abortActivation(error)
        }
    }

    func resume() async {
        await waitForStop()
        guard canActivate, !isBusy else { return }
        revision += 1
        operation = .activating
        defer { operation = nil }
        do {
            try await checkActivationStatus()
            guard status.isReady else { throw Failure("Cursor support needs permission. Choose Set up to allow the helper.") }
            if !status.selected { _ = try await run(["start"]) }
            try await checkActivationStatus()
            let reconnectFailure = Failure("Cursor Helper could not reconnect. Choose Set up to try again.")
            guard status.isReady, status.selected else { throw reconnectFailure }
            let connected = await startTracking()
            try await checkActivationStatus()
            guard status.isReady, status.selected, connected, isTrackingConnected() else { throw reconnectFailure }
            isActive = true
            activeSince = uptime()
            error = nil
        } catch {
            await abortActivation(error)
        }
    }

    private func checkActivationStatus() async throws {
        status = try await readStatus()
        guard canActivate, !setupCancelled else { throw CancellationError() }
    }

    private func abortActivation(_ error: Error) async {
        stopTracking()
        isActive = false
        if canActivate, !setupCancelled { self.error = error.localizedDescription }
        // A failed install stops the helper and may save another backup each time, and a permission is only asked for
        // when the user chooses to: neither is repeated, or worked around, without them.
        if operation == .installing || operation == .permission { setupCancelled = true }
        _ = try? await run(["stop"])
        if let current = try? await readStatus() { status = current }
        if canActivate, !setupCancelled { scheduleRetry() }
    }

    private func stopSourceOnExit() {
        guard isActive else { return }
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CaretPalette/setup")
        process.arguments = ["stop"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() }
        catch { NSLog("Could not stop cursor helper: %@", error.localizedDescription) }
    }

    func uninstall() async {
        if operation == .activating || operation == .installing {
            // An automatic start may have begun while the user was confirming. It stops at its next check.
            setupCancelled = true
            for await operation in $operation.values where operation == nil { break }
        }
        guard !isBusy else { return }
        operation = .removing
        setupCancelled = true
        revision += 1
        defer { operation = nil }
        await waitForStop()
        error = nil
        stopTracking()
        isActive = false
        do {
            _ = try await run(["uninstall"])
            status = try await readStatus()
            guard !status.installed else { throw Failure("The helper could not be removed. Try again.") }
        } catch {
            self.error = error.localizedDescription
            if let current = try? await readStatus() { status = current }
        }
    }

    static func sameVersion(_ first: URL, _ second: URL) -> Bool {
        // Build-generated source fingerprint also detects updates within a single app version.
        guard let firstInfo = NSDictionary(contentsOf: first.appendingPathComponent("Contents/Info.plist")),
              let secondInfo = NSDictionary(contentsOf: second.appendingPathComponent("Contents/Info.plist")),
              let version = firstInfo["ISPCaretBuild"] as? String else { return false }
        return version == secondInfo["ISPCaretBuild"] as? String
    }

    private func bundledHelper() throws -> URL {
        let url = helperURL ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CaretPalette/ISP Palette Control.app")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("This copy of the app is missing its cursor helper. Reinstall the app and try again.")
        }
        return url
    }

    private func readStatus() async throws -> Status {
        try JSONDecoder().decode(Status.self, from: Data(try await run(["status", "--json"]).utf8))
    }

    private func run(_ arguments: [String]) async throws -> String {
        if let command = command { return try await command(arguments) }
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CaretPalette/setup")
        let process = Process()
        let pipe = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = errors

        let outputBuffer = PipeDataBuffer()
        let errorBuffer = PipeDataBuffer()
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outputBuffer.setData(pipe.fileHandleForReading.readDataToEndOfFile())
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errorBuffer.setData(errors.fileHandleForReading.readDataToEndOfFile())
            ioGroup.leave()
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { [weak self] proc in
                    ioGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        Task { @MainActor [weak self] in
                            if self?.runningProcess === proc {
                                self?.runningProcess = nil
                            }
                        }
                        let output = outputBuffer.getData()
                        let diagnostics = errorBuffer.getData()
                        let message = String(decoding: output, as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        guard proc.terminationStatus == 0 else {
                            let detail = String(decoding: diagnostics, as: UTF8.self)
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if proc.terminationReason == .uncaughtSignal {
                                continuation.resume(throwing: Failure("The cursor setup tool stopped unexpectedly (signal \(proc.terminationStatus)). Close and reopen the app, then try again."))
                            } else {
                                continuation.resume(throwing: Failure(detail.isEmpty ? "The cursor helper could not complete this action. Try again." : detail))
                            }
                            return
                        }

                        continuation.resume(returning: message)
                    }
                }

                do {
                    try process.run()
                    runningProcess = process
                } catch {
                    process.terminationHandler = nil
                    try? pipe.fileHandleForWriting.close()
                    try? errors.fileHandleForWriting.close()
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private final class PipeDataBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func setData(_ newData: Data) {
            lock.withLock { data = newData }
        }

        func getData() -> Data {
            lock.withLock { data }
        }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }
}
