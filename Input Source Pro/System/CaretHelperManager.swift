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

    private enum Issue {
        case connection(Error)
        case status(Error)
        case operation(Error)
    }

    @Published private(set) var status = Status()
    @Published private(set) var operation: Operation?
    @Published private var issue: Issue?
    @Published private(set) var isActive = false
    private(set) var canActivate = false
    private var subscriptions = Set<AnyCancellable>()
    private var configured = false
    private var runningProcess: Process?
    private var startProcess: (process: Process, exited: DispatchSemaphore)?
    private enum Selection { case idle, starting, selected }
    private var selection = Selection.idle
    private var isTerminating = false
    private var refreshTask: (revision: Int, task: Task<Void, Never>)?
    private var stopTask: Task<Void, Never>?
    private var pendingUninstall: CheckedContinuation<Void, Never>?
    /// Cancellation, uninstall and failed installs or permission requests require an explicit setup.
    private var setupCancelled = false
    // Registration can briefly report enabled and selected before the user grants consent.
    private var needsInitialPermission = false
    private var retryTask: Task<Void, Never>?
    private var failedAttempts = 0
    private enum ReconnectCheck { case immediate, waitingForStability, checked }
    private var reconnectCheck = ReconnectCheck.immediate
    private var connectedSince: TimeInterval?
    private static let maxRetries = 5
    private var revision = 0
    private let command: (([String]) async throws -> String)?
    private let helperURL: URL?
    private let installedURL: URL
    private let startTracking: @MainActor () async -> Bool
    private let isTrackingConnected: @MainActor () -> Bool
    private let confirmConnection: @MainActor () -> Void
    private let isTrackingSuspended: @MainActor () -> Bool
    private let stopTrackingAction: @MainActor () -> Void
    private let retrySleep: (TimeInterval) async throws -> Void
    private let uptime: () -> TimeInterval

    var isBusy: Bool { operation != nil }

    var error: String? {
        switch issue {
        case .connection(let error), .status(let error), .operation(let error): return error.localizedDescription
        case nil: return nil
        }
    }

    private var trackingAvailable: Bool {
        canActivate && !isTrackingSuspended()
    }

    private var requiresExplicitSetup: Bool {
        needsInitialPermission || operation == .installing || operation == .permission
    }

    private var canRecover: Bool {
        trackingAvailable && !setupCancelled && !needsInitialPermission
    }

    private var canStartAutomatically: Bool {
        canRecover && !isActive && retryTask == nil && failedAttempts <= Self.maxRetries
    }

    init(command: (([String]) async throws -> String)? = nil,
         helperURL: URL? = nil, installedURL: URL? = nil,
         startTracking: @escaping @MainActor () async -> Bool = { await CaretPalette.shared.startAndWaitForConnection() },
         isTrackingConnected: @escaping @MainActor () -> Bool = { CaretPalette.shared.isConnected },
         confirmConnection: @escaping @MainActor () -> Void = { CaretPalette.shared.confirmConnection() },
         isTrackingSuspended: @escaping @MainActor () -> Bool = { CaretPalette.shared.isSuspended },
         stopTracking: @escaping @MainActor () -> Void = { CaretPalette.shared.stop() },
         retrySleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.command = command
        self.helperURL = helperURL
        self.installedURL = installedURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Input Methods/Cursor Helper.app")
        self.startTracking = startTracking
        self.isTrackingConnected = isTrackingConnected
        self.confirmConnection = confirmConnection
        self.isTrackingSuspended = isTrackingSuspended
        self.stopTrackingAction = stopTracking
        self.retrySleep = retrySleep
        self.uptime = uptime
    }

    deinit {
        retryTask?.cancel()
    }

    func configure(preferences: PreferencesVM, permissions: PermissionsVM) {
        guard !configured, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        configured = true
        // Keep observing even while tracking is stopped between retries.
        let lifecycleEvents: [(Notification.Name, CaretPalette.Suspension.Reason, Bool)] = [
            (NSWorkspace.willSleepNotification, .systemSleep, true),
            (NSWorkspace.didWakeNotification, .systemSleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true),
            (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false),
        ]
        for (name, reason, suspended) in lifecycleEvents {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in
                    CaretPalette.shared.handleLifecycleEvent(reason: reason, suspended: suspended)
                    if !CaretPalette.shared.isSuspended { Task { await self?.retryAfterWake() } }
                }
                .store(in: &subscriptions)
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
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.stopSourceOnExit() }
            .store(in: &subscriptions)
        CaretPalette.shared.connectionChecks
            .sink { [weak self] in self?.checkConnection() }
            .store(in: &subscriptions)
    }

    func checkConnection() {
        let connected = isTrackingConnected()
        guard canActivate else { return }
        let changed = recordConnection(connected)
        if changed {
            // A new socket needs fresh selection status, even during a wake check or activation.
            if connected || isBusy { revision += 1 }
        } else {
            // Once retries run out, the listener's timer can confirm a stable socket.
            guard reconnectCheck == .waitingForStability, failedAttempts > Self.maxRetries,
                  connectionIsStable else { return }
        }
        guard !isBusy else { return }
        if connected {
            guard !isActive, canRecover else { return }
            if changed, reconnectCheck != .immediate {
                // Only the first reconnect can bypass backoff. A replacement may have
                // invalidated a retry's in-flight status check, so keep a retry pending.
                reconnectCheck = .waitingForStability
                scheduleRetry()
                return
            }
            reconnectCheck = .checked
            let requestedRevision = revision
            Task {
                guard requestedRevision == self.revision, self.canRecover else { return }
                await self.refresh()
            }
            return
        }
        guard isActive else { return }
        isActive = false
        issue = .connection(Failure("Cursor Helper disconnected. Choose Set up to reconnect it."))
        scheduleRetry()
    }

    private var connectionIsStable: Bool {
        guard let connectedSince else { return false }
        return uptime() - connectedSince >= 60
    }

    /// Regular connection checks must not restart the stability clock.
    @discardableResult
    private func recordConnection(_ connected: Bool) -> Bool {
        guard connected != (connectedSince != nil) else { return false }
        if connected {
            connectedSince = uptime()
        } else {
            if isActive, connectionIsStable { resetRetries() }
            connectedSince = nil
        }
        return true
    }

    private func stopTracking() {
        // The palette publishes a disconnect synchronously when stopped.
        recordConnection(false)
        isActive = false
        stopTrackingAction()
    }

    func updateAvailability(enhanced: Bool, allowed: Bool) {
        guard !isTerminating else { return }
        canActivate = enhanced && allowed
        guard !canActivate else { return }
        resetRetries()
        stopTracking()
        guard stopTask == nil, !isBusy else { return }
        stopTask = Task {
            defer { stopTask = nil }
            guard !canActivate else { return }
            do { try await stopSource() }
            catch { if !canActivate { issue = .operation(error) } }
        }
    }

    private func waitForStop() async {
        while let stopTask = stopTask { await stopTask.value }
    }

    func refresh() async {
        guard !isTerminating else { return }
        if let refreshTask, refreshTask.revision == revision {
            await refreshTask.task.value
            return
        }
        guard !isBusy else { return }
        let requestedRevision = revision
        let task = Task {
            // A retry can run before this caller resumes. Only share a check
            // while its worker can still act on the result.
            defer {
                if refreshTask?.revision == requestedRevision { refreshTask = nil }
            }
            await refreshStatus(requestedRevision)
        }
        refreshTask = (requestedRevision, task)
        await task.value
    }

    private func refreshStatus(_ requestedRevision: Int) async {
        await waitForStop()
        guard !isBusy, requestedRevision == revision, !isTrackingSuspended() else { return }
        do {
            let newStatus = try await readStatus()
            guard !isBusy, requestedRevision == revision, !isTrackingSuspended() else { return }
            status = newStatus
            if case .status = issue { issue = nil }
            if !status.isReady {
                // Let setup show what is missing. An enabled but deselected source still needs its retry.
                if case .connection = issue { issue = nil }
                resetRetries()
            }
            if !status.isReady || !status.selected {
                if !status.selected { selection = .idle }
                stopTracking()
            } else if !isActive, canRecover, verifyConnection() {
                retryTask?.cancel()
                retryTask = nil
            }
            if status.isReady, canStartAutomatically {
                await activate(allowPermission: false)
            }
        } catch {
            guard requestedRevision == revision, !isTrackingSuspended() else { return }
            scheduleRetry()
            // A background check must not hide an install, authorization or removal failure.
            if case .operation = issue { return }
            issue = .status(error)
        }
    }

    func retryAfterWake() async {
        guard !isTrackingSuspended() else { return }
        // Neither a refresh nor an activation started before sleep can confirm selection after wake.
        revision += 1
        guard canRecover else { return }
        resetRetries()
        guard !isBusy else { return }
        if isActive { await resume() } else { await refresh() }
    }

    /// Called immediately after a fresh status check for the current socket.
    private func verifyConnection() -> Bool {
        guard status.isReady, status.selected, isTrackingConnected(),
              let helper = try? bundledHelper(), Self.sameVersion(helper, installedURL) else { return false }
        recordConnection(true)
        selection = .selected
        isActive = true
        issue = nil
        confirmConnection()
        return true
    }

    private func resetRetries() {
        retryTask?.cancel()
        retryTask = nil
        failedAttempts = 0
        reconnectCheck = .immediate
    }

    /// Retries after 5, 10, 20, 40 and 80 seconds, then waits for a wake, a settings change or the user.
    private func scheduleRetry() {
        guard canStartAutomatically else { return }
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
        guard !isBusy, trackingAvailable else { return }
        revision += 1
        operation = .activating
        defer { finishActivation() }
        await waitForStop()
        guard trackingAvailable, pendingUninstall == nil else { return }
        issue = nil
        setupCancelled = false
        do {
            try await checkActivationStatus(allowPermission: allowPermission)
            let helper = try bundledHelper()
            if !status.installed || !Self.sameVersion(helper, installedURL) {
                // Automatic activation must never reinstall a removed helper.
                guard status.installed || allowPermission else {
                    throw Failure("The cursor helper is missing. Choose Set up to install it again.")
                }
                if !status.installed { needsInitialPermission = true }
                operation = .installing
                stopTracking()
                // Only startSource() may select the helper. An install can outlive this app.
                _ = try await run(["install", helper.path, "--no-reselect"])
                operation = .activating
                try await checkActivationStatus(allowPermission: allowPermission)
            }
            if needsInitialPermission || !status.enabled {
                guard allowPermission else {
                    throw Failure.permissionRequired
                }
                operation = .permission
                var arguments = ["authorize"]
                if reopenSettings { arguments.append("--reopen-settings") }
                if needsInitialPermission { arguments.append("--after-install") }
                _ = try await run(arguments)
                guard !setupCancelled else { throw CancellationError() }
                try await checkActivationStatus()
            }
            guard status.isReady else {
                throw Failure("Cursor support could not start. Check Enhanced Mode and the helper permission, then try again.")
            }
            needsInitialPermission = false
            operation = .activating
            guard trackingAvailable else { throw CancellationError() }
            try await startSource()
            try await checkActivationStatus()
            guard status.isReady, status.selected else {
                throw Failure("The cursor helper could not start. Try again.")
            }
            let started = await startTracking()
            guard started else {
                throw Failure("Cursor Helper did not connect. Choose Try again to restart cursor support.")
            }
            try await checkActivationStatus()
            guard verifyConnection() else {
                throw Failure("The cursor helper could not start. Try again.")
            }
        } catch {
            await abortActivation(error, explicitSetup: allowPermission)
        }
    }

    func resume() async {
        await waitForStop()
        guard canRecover, !isBusy else { return }
        revision += 1
        operation = .activating
        defer { finishActivation() }
        do {
            try await checkActivationStatus()
            guard status.isReady else { throw Failure.permissionRequired }
            if !status.selected { try await startSource() }
            try await checkActivationStatus()
            let reconnectFailure = Failure("Cursor Helper could not reconnect. Choose Set up to try again.")
            guard status.isReady, status.selected else { throw reconnectFailure }
            let connected = await startTracking()
            try await checkActivationStatus()
            guard connected, verifyConnection() else { throw reconnectFailure }
        } catch {
            await abortActivation(error)
        }
    }

    private func checkActivationStatus(allowPermission: Bool = false) async throws {
        // Recheck after a wake or a socket change. A persistently unstable connection
        // must return to the normal retry delay instead of launching status commands forever.
        for _ in 0...Self.maxRetries {
            recordConnection(isTrackingConnected())
            let requestedRevision = revision
            let result: Result<Status, Error>
            do { result = .success(try await readStatus()) }
            catch { result = .failure(error) }
            let available = trackingAvailable
            guard !isTerminating, !setupCancelled else { throw CancellationError() }
            // Stopping tracking can itself change the connection. Cancel a
            // suspended activation before considering another status check.
            guard available || requiresExplicitSetup else {
                // Wake can resume an approved helper, but only the user can retry a missed prompt.
                if allowPermission, canActivate, requestedRevision == revision, case .success(let current) = result,
                   current.installed, current.registered, !current.enabled {
                    status = current
                    issue = .operation(Failure.permissionRequired)
                }
                throw CancellationError()
            }
            guard requestedRevision == revision else { continue }
            if available, recordConnection(isTrackingConnected()) { continue }
            status = try result.get()
            // Finish verifying an existing approval, but never open a new prompt while unavailable.
            if !available, operation != .permission {
                throw Failure.permissionRequired
            }
            return
        }
        throw Failure("The cursor helper could not start. Try again.")
    }

    private func abortActivation(_ error: Error, explicitSetup: Bool = false) async {
        guard !isTerminating, pendingUninstall == nil else { return }
        stopTracking()
        // Only tracking can recover automatically when availability returns.
        if !setupCancelled, !(error is CancellationError), requiresExplicitSetup || trackingAvailable {
            issue = explicitSetup || requiresExplicitSetup ? .operation(error) : .connection(error)
        }
        // Every install stops the helper and saves another backup, so do not repeat a failed one by itself.
        if requiresExplicitSetup { setupCancelled = true }
        try? await stopSource()
        if let current = try? await readStatus() { status = current }
        scheduleRetry()
    }

    private func finishActivation() {
        guard let pendingUninstall else {
            operation = nil
            return
        }
        self.pendingUninstall = nil
        operation = .removing
        pendingUninstall.resume()
    }

    private func startSource() async throws {
        selection = .starting
        defer {
            startProcess = nil
            if selection == .starting {
                // Even a failed start can have selected the source before reporting an error.
                selection = .selected
                if isTerminating { deselectOnExit() }
            }
        }
        _ = try await run(["start"])
    }

    private func stopSource() async throws {
        _ = try await run(["stop"])
        selection = .idle
    }

    func stopSourceOnExit() {
        guard !isTerminating else { return }
        isTerminating = true
        canActivate = false
        revision += 1
        resetRetries()
        let needsStop = isActive || selection != .idle
        stopTracking()
        guard needsStop else { return }
        if selection == .starting {
            // A custom command finishes in startSource(). AppKit can exit as soon as this callback
            // returns, so reap the actual setup start child here before launching a fresh stop.
            guard let startProcess else { return }
            let child = startProcess.process
            if child.isRunning {
                child.terminate()
                if startProcess.exited.wait(timeout: .now() + .milliseconds(250)) == .timedOut, child.isRunning {
                    kill(child.processIdentifier, SIGKILL)
                    _ = startProcess.exited.wait(timeout: .now() + .milliseconds(250))
                }
            }
        }
        deselectOnExit()
    }

    private func deselectOnExit() {
        selection = .idle
        if let command {
            Task { _ = try? await command(["stop"]) }
            return
        }
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CaretPalette/setup")
        process.arguments = ["stop"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() }
        catch { NSLog("Could not stop cursor helper: %@", error.localizedDescription) }
    }

    func uninstall() async {
        guard operation != .removing, pendingUninstall == nil else { return }
        resetRetries()
        setupCancelled = true
        revision += 1
        // The confirmation can outlive a retry delay. Let its in-flight command finish first.
        if isBusy {
            await withCheckedContinuation { pendingUninstall = $0 }
        } else {
            operation = .removing
        }
        defer { operation = nil }
        await waitForStop()
        issue = nil
        stopTracking()
        do {
            _ = try await run(["uninstall"])
            selection = .idle
            status = try await readStatus()
            guard !status.installed else { throw Failure("The helper could not be removed. Try again.") }
        } catch {
            issue = .operation(error)
            if selection == .selected {
                // Removal can fail before deselection. Use a fresh process even if the
                // retry already finished or the caller cancelled the uninstall.
                try? await Task { try await stopSource() }.value
            }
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
        guard !isTerminating else { throw CancellationError() }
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
        let startExited = arguments.first == "start" ? DispatchSemaphore(value: 0) : nil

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
                    startExited?.signal()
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
                    if let startExited { startProcess = (process, startExited) }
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
        static var permissionRequired: Failure {
            Failure("Cursor Helper still needs permission. Retry setup to continue.".i18n())
        }

        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }
}
