import AppKit
import Combine
import CoreData
import Foundation

enum SettingsSyncScope: String, CaseIterable, Codable, Hashable, Identifiable {
    case rulesAndShortcuts
    case indicatorAndAppearance
    case generalAndSystem

    static let defaultEnabledScopes: Set<SettingsSyncScope> = [
        .rulesAndShortcuts,
        .indicatorAndAppearance,
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rulesAndShortcuts:
            return "Sync Scope Rules & Shortcuts".i18n()
        case .indicatorAndAppearance:
            return "Sync Scope Indicator & Appearance".i18n()
        case .generalAndSystem:
            return "Sync Scope System & Behavior".i18n()
        }
    }

    var description: String {
        switch self {
        case .rulesAndShortcuts:
            return "Sync Scope Rules & Shortcuts Description".i18n()
        case .indicatorAndAppearance:
            return "Sync Scope Indicator & Appearance Description".i18n()
        case .generalAndSystem:
            return "Sync Scope System & Behavior Description".i18n()
        }
    }
}

enum SettingsSyncStatus: Equatable {
    case disabled
    case synced(Date?)
    case syncing
    case error(String)

    var isEnabled: Bool {
        if case .disabled = self {
            return false
        }
        return true
    }

    var shortLabel: String {
        switch self {
        case .disabled:
            return "Sync Status Off".i18n()
        case .synced:
            return "Synced".i18n()
        case .syncing:
            return "Syncing…".i18n()
        case .error:
            return "Sync Error".i18n()
        }
    }

    var errorMessage: String? {
        if case let .error(message) = self {
            return message
        }
        return nil
    }
}

enum SettingsSyncManualResult: Equatable {
    case synced
    case noChanges
    case syncing
    case failed
}

enum SettingsSyncResolution {
    case createNew
    case loadFromFile
    case overwriteWithCurrent
}

enum SettingsSyncError: LocalizedError {
    case fileNotFound
    case parentDirectoryMissing
    case invalidPreferences
    case iCloudDriveAccessDenied
    case cloudFilePending

    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "Sync file not found.".i18n()
        case .parentDirectoryMissing:
            return "Sync parent directory does not exist.".i18n()
        case .invalidPreferences:
            return "Unable to save imported settings.".i18n()
        case .iCloudDriveAccessDenied:
            return "iCloud Drive Access Denied".i18n()
        case .cloudFilePending:
            return "Sync Cloud File Pending".i18n()
        }
    }
}

private final class SettingsSyncFilePresenter: NSObject, NSFilePresenter {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let onExternalChange: () -> Void
    private let onMoved: () -> Void
    private let onDeletion: () -> Void

    init(
        url: URL,
        operationQueue: OperationQueue,
        onExternalChange: @escaping () -> Void,
        onMoved: @escaping () -> Void,
        onDeletion: @escaping () -> Void
    ) {
        presentedItemURL = url
        presentedItemOperationQueue = operationQueue
        self.onExternalChange = onExternalChange
        self.onMoved = onMoved
        self.onDeletion = onDeletion
        super.init()
    }

    func presentedItemDidChange() {
        onExternalChange()
    }

    func presentedItemDidMove(to _: URL) {
        onMoved()
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
        onDeletion()
    }
}

private final class DirectoryMonitor {
    let directoryURL: URL
    private let fileDescriptor: CInt
    private let source: DispatchSourceFileSystemObject

    init?(
        directoryURL: URL,
        queue: DispatchQueue,
        onChange: @escaping (DispatchSource.FileSystemEvent) -> Void
    ) {
        let descriptor = open(directoryURL.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }

        self.directoryURL = directoryURL
        fileDescriptor = descriptor
        let fsSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .extend, .attrib, .revoke],
            queue: queue
        )
        source = fsSource
        fsSource.setEventHandler { [weak fsSource] in
            onChange(fsSource?.data ?? [])
        }
        fsSource.setCancelHandler {
            close(descriptor)
        }
        fsSource.resume()
    }

    deinit {
        source.cancel()
    }

    func invalidate() {
        source.cancel()
    }
}

enum SettingsSyncLocationKind: Equatable {
    case cloudDrive(name: String, relativePath: String)
    case custom(displayPath: String)
}

@MainActor
final class SettingsSyncManager: ObservableObject {
    private struct FileFingerprint: Equatable {
        let systemFileNumber: NSNumber?
        let modificationDate: Date?
        let size: NSNumber?
        let linkSystemFileNumber: NSNumber?
        let linkDestination: String?
    }

    static let defaultFileName = "settings.json"
    static let iCloudDriveRelativeRoot = "Library/Mobile Documents/com~apple~CloudDocs"
    static let iCloudDrivePresetFolder = "InputSourcePro"
    static let iCloudDriveDisplayPrefix = "iCloud Drive"

    static let filePathDefaultsKey = "settingsSyncFilePath"
    static let enabledScopesDefaultsKey = "settingsSyncEnabledScopes"
    static let lastSyncedAtDefaultsKey = "settingsSyncLastSyncedAt"
    static let lastSyncedSemanticHashDefaultsKey = "settingsSyncLastSyncedSemanticHash"
    static let syncedRequiresAccessibilityDefaultsKey = "settingsSyncRequiresAccessibility"
    private static let syncedShortcutIDsDefaultsKey = "settingsSyncShortcutIDs"
    private static let lastBackupDefaultsKey = "settingsSyncLastBackup"
    private static let lastLocalPreferencesDefaultsKey = "settingsSyncLastLocalPreferences"
    private static let pendingImportsDefaultsKey = "settingsSyncPendingImports"
    private static let pendingPushDefaultsKey = "settingsSyncPendingPush"
    private static let awaitingRepairDefaultsKey = "settingsSyncAwaitingFileRepair"
    private static let shortcutDefaultsPrefix = "KeyboardShortcuts_"

    @Published private(set) var fileURL: URL?
    @Published private(set) var enabledScopes: Set<SettingsSyncScope>
    @Published private(set) var status: SettingsSyncStatus = .disabled
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var syncedRequiresAccessibilityPermission = false

    private weak var preferencesVM: PreferencesVM?
    private let userDefaults: UserDefaults
    private let shortcutUserDefaults: UserDefaults
    private let fileManager: FileManager
    private let homeDirectory: String
    private let debounceInterval: TimeInterval
    private let incomingDebounceInterval: TimeInterval
    private let fallbackCheckInterval: TimeInterval?
    private let isAccessibilityGrantedProvider: (() -> Bool)?
    private var onAfterImport: (() -> Void)?

    private let presenterQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "pro.inputsource.settings-sync.presenter"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let directoryMonitorQueue = DispatchQueue(
        label: "pro.inputsource.settings-sync.directory-monitor",
        qos: .utility
    )

    private var filePresenter: SettingsSyncFilePresenter?
    private var directoryMonitors: [DirectoryMonitor] = []
    private var localObserversBag = CancelBag()
    private var isObservingLocalChanges = false

    private var lastSyncedSemanticHash: String?
    private var lastSyncedBackup: SettingsBackup?
    private var lastProcessedDataHash: String?
    private var lastObservedFileFingerprint: FileFingerprint?
    private var syncedShortcutIDs: Set<String> {
        Set(userDefaults.stringArray(forKey: Self.syncedShortcutIDsDefaultsKey) ?? [])
    }

    private var lastShortcutDefaultsSnapshot: [String: Data] = [:]
    private var needsWatcherRefresh = false

    private var isApplyingIncoming = false
    private var scopesAwaitingRepair = Set<SettingsSyncScope>() {
        didSet {
            guard scopesAwaitingRepair != oldValue else { return }
            if scopesAwaitingRepair.isEmpty {
                userDefaults.removeObject(forKey: Self.awaitingRepairDefaultsKey)
            } else {
                userDefaults.set(scopesAwaitingRepair.map(\.rawValue).sorted(), forKey: Self.awaitingRepairDefaultsKey)
            }
        }
    }
    private(set) var pendingLocalPush = false {
        didSet {
            guard pendingLocalPush != oldValue else { return }
            if pendingLocalPush {
                userDefaults.set(true, forKey: Self.pendingPushDefaultsKey)
            } else {
                userDefaults.removeObject(forKey: Self.pendingPushDefaultsKey)
            }
        }
    }
    private var scopesAwaitingImport = Set<SettingsSyncScope>() {
        didSet {
            guard scopesAwaitingImport != oldValue else { return }
            if scopesAwaitingImport.isEmpty {
                userDefaults.removeObject(forKey: Self.pendingImportsDefaultsKey)
            } else {
                userDefaults.set(scopesAwaitingImport.map(\.rawValue).sorted(), forKey: Self.pendingImportsDefaultsKey)
            }
        }
    }
    private var outgoingWorkItem: DispatchWorkItem?
    private var incomingWorkItem: DispatchWorkItem?

    init(
        preferencesVM: PreferencesVM,
        userDefaults: UserDefaults = .standard,
        shortcutUserDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        homeDirectory: String = NSHomeDirectory(),
        debounceInterval: TimeInterval = 0.75,
        incomingDebounceInterval: TimeInterval = 0.15,
        fallbackCheckInterval: TimeInterval? = 300,
        isAccessibilityGrantedProvider: (() -> Bool)? = nil,
        onAfterImport: (() -> Void)? = nil
    ) {
        self.preferencesVM = preferencesVM
        self.userDefaults = userDefaults
        self.shortcutUserDefaults = shortcutUserDefaults
        self.fileManager = fileManager
        self.homeDirectory = homeDirectory
        self.debounceInterval = debounceInterval
        self.incomingDebounceInterval = incomingDebounceInterval
        self.fallbackCheckInterval = fallbackCheckInterval
        self.isAccessibilityGrantedProvider = isAccessibilityGrantedProvider
        self.onAfterImport = onAfterImport

        enabledScopes = Self.loadEnabledScopes(from: userDefaults)
        lastSyncedAt = userDefaults.object(forKey: Self.lastSyncedAtDefaultsKey) as? Date
        lastSyncedSemanticHash = userDefaults.string(forKey: Self.lastSyncedSemanticHashDefaultsKey)
        syncedRequiresAccessibilityPermission = userDefaults.bool(forKey: Self.syncedRequiresAccessibilityDefaultsKey)

        if let storedPath = userDefaults.string(forKey: Self.filePathDefaultsKey), !storedPath.isEmpty {
            fileURL = URL(fileURLWithPath: storedPath)
            if let scopes = userDefaults.stringArray(forKey: Self.awaitingRepairDefaultsKey) {
                scopesAwaitingRepair = enabledScopes.intersection(scopes.compactMap(SettingsSyncScope.init(rawValue:)))
            } else if userDefaults.bool(forKey: Self.awaitingRepairDefaultsKey) {
                scopesAwaitingRepair = enabledScopes
            }
            pendingLocalPush = userDefaults.bool(forKey: Self.pendingPushDefaultsKey)
            if let data = userDefaults.data(forKey: Self.lastBackupDefaultsKey) {
                lastSyncedBackup = try? PreferencesVM.decodeSettingsBackup(from: data)
            }
            let pending = userDefaults.stringArray(forKey: Self.pendingImportsDefaultsKey) ?? []
            scopesAwaitingImport = enabledScopes.intersection(pending.compactMap(SettingsSyncScope.init(rawValue:)))
            status = .synced(lastSyncedAt)
        }
    }

    deinit {
        if let presenter = filePresenter {
            NSFileCoordinator.removeFilePresenter(presenter)
        }
        directoryMonitors.forEach { $0.invalidate() }
        outgoingWorkItem?.cancel()
        incomingWorkItem?.cancel()
    }

    func configure(onAfterImport: @escaping () -> Void) {
        self.onAfterImport = onAfterImport
    }

    var displayPath: String? {
        fileURL.map { Self.displayPath(for: $0, homeDirectory: homeDirectory) }
    }

    var locationKind: SettingsSyncLocationKind? {
        fileURL.map { Self.locationKind(for: $0, homeDirectory: homeDirectory) }
    }

    static func relativeTimeDescription(
        since date: Date,
        now: Date = Date(),
        locale: Locale = .current
    ) -> String {
        if abs(now.timeIntervalSince(date)) < 60 {
            return "Sync Just Now".i18n()
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        formatter.locale = locale
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func locationKind(for url: URL, homeDirectory: String = NSHomeDirectory()) -> SettingsSyncLocationKind {
        let path = url.standardizedFileURL.path
        let home = URL(fileURLWithPath: homeDirectory, isDirectory: true).standardizedFileURL.path

        func cloudMatch(root: String, name: String) -> SettingsSyncLocationKind? {
            if path == root {
                return .cloudDrive(name: name, relativePath: "")
            }
            if path.hasPrefix(root + "/") {
                return .cloudDrive(name: name, relativePath: String(path.dropFirst(root.count + 1)))
            }
            return nil
        }

        let iCloudRoot = iCloudDriveRootURL(homeDirectory: homeDirectory).standardizedFileURL.path
        if let match = cloudMatch(root: iCloudRoot, name: iCloudDriveDisplayPrefix) {
            return match
        }

        // macOS File Provider CloudStorage roots (~/Library/CloudStorage/<Provider>[-account]/...)
        let cloudStorageRoot = home + "/Library/CloudStorage"
        if path.hasPrefix(cloudStorageRoot + "/") {
            let afterRoot = path.dropFirst(cloudStorageRoot.count + 1)
            let parts = afterRoot.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            if let folderSubstring = parts.first {
                let folder = String(folderSubstring)
                let relative = parts.count > 1 ? String(parts[1]) : ""
                let lower = folder.lowercased()
                let providerName: String?
                if lower == "onedrive" || lower.hasPrefix("onedrive-") {
                    providerName = "OneDrive"
                } else if lower == "googledrive" || lower.hasPrefix("googledrive-") {
                    providerName = "Google Drive"
                } else if lower == "dropbox" || lower.hasPrefix("dropbox-") {
                    providerName = "Dropbox"
                } else if lower == "box-box" || lower.hasPrefix("box-") {
                    providerName = "Box"
                } else if lower == "protondrive" || lower.hasPrefix("protondrive-") {
                    providerName = "Proton Drive"
                } else {
                    providerName = nil
                }
                if let providerName {
                    return .cloudDrive(name: providerName, relativePath: relative)
                }
            }
        }

        let directProviders: [(prefix: String, name: String, exactOrDash: Bool)] = [
            ("OneDrive", "OneDrive", true),
            ("Google Drive", "Google Drive", false),
            ("Dropbox", "Dropbox", false),
            ("Box", "Box", false),
            ("pCloud Drive", "pCloud Drive", false),
        ]
        if path.hasPrefix(home + "/") {
            let afterHome = path.dropFirst(home.count + 1)
            let parts = afterHome.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            if let folderSubstring = parts.first {
                let folder = String(folderSubstring)
                let relative = parts.count > 1 ? String(parts[1]) : ""
                for provider in directProviders {
                    let isMatch: Bool
                    if folder == provider.prefix {
                        isMatch = true
                    } else if provider.exactOrDash && folder.hasPrefix(provider.prefix + " - ") {
                        isMatch = true
                    } else if provider.prefix == "Dropbox" && folder.hasPrefix("Dropbox (") {
                        isMatch = true
                    } else {
                        isMatch = false
                    }
                    if isMatch {
                        return .cloudDrive(name: provider.name, relativePath: relative)
                    }
                }
            }
        }

        if path == home {
            return .custom(displayPath: "~")
        }
        if path.hasPrefix(home + "/") {
            return .custom(displayPath: "~" + path.dropFirst(home.count))
        }
        return .custom(displayPath: url.path)
    }

    var isAccessibilityGranted: Bool {
        if let isAccessibilityGrantedProvider {
            return isAccessibilityGrantedProvider()
        }
        return preferencesVM?.permissionsVM.isAccessibilityEnabled ?? false
    }

    var iCloudDrivePresetURL: URL {
        Self.iCloudDrivePresetURL(homeDirectory: homeDirectory)
    }

    func isICloudDriveAvailable() -> Bool {
        Self.isICloudDriveAvailable(homeDirectory: homeDirectory, fileManager: fileManager)
    }

    static func iCloudDriveRootURL(homeDirectory: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .standardizedFileURL
            .appendingPathComponent(iCloudDriveRelativeRoot, isDirectory: true)
    }

    static func iCloudDrivePresetURL(homeDirectory: String = NSHomeDirectory()) -> URL {
        iCloudDriveRootURL(homeDirectory: homeDirectory)
            .appendingPathComponent(iCloudDrivePresetFolder, isDirectory: true)
            .appendingPathComponent(defaultFileName, isDirectory: false)
    }

    static func isICloudDriveAvailable(
        homeDirectory: String = NSHomeDirectory(),
        fileManager: FileManager = .default
    ) -> Bool {
        var isDirectory: ObjCBool = false
        let rootURL = iCloudDriveRootURL(homeDirectory: homeDirectory)
        return fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    static func isInsideICloudDrive(_ url: URL, homeDirectory: String = NSHomeDirectory()) -> Bool {
        let targetPath = url.standardizedFileURL.path
        let rootPath = iCloudDriveRootURL(homeDirectory: homeDirectory).standardizedFileURL.path
        return targetPath == rootPath || targetPath.hasPrefix(rootPath + "/")
    }

    static func iCloudPlaceholderURL(for url: URL) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).icloud", isDirectory: false)
    }

    private func cloudDownloadTarget(for location: URL) -> URL? {
        let url = resolveSymlinkTarget(for: location)
        let placeholder = Self.iCloudPlaceholderURL(for: url)
        if fileManager.fileExists(atPath: placeholder.path) {
            return url
        }
        if fileManager.fileExists(atPath: url.path),
           let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus == .notDownloaded
        {
            return url
        }
        return nil
    }

    func configFileOrCloudPlaceholderExists(at url: URL) -> Bool {
        let normalized = Self.normalizeConfigURL(url, fileManager: fileManager)
        return fileManager.fileExists(atPath: normalized.path)
            || cloudDownloadTarget(for: normalized) != nil
    }

    private func requestCloudDownloadIfNeeded(for location: URL) -> Bool {
        guard let url = cloudDownloadTarget(for: location) else { return false }
        if location == fileURL {
            lastObservedFileFingerprint = nil
        }
        let placeholder = Self.iCloudPlaceholderURL(for: url)
        if fileManager.fileExists(atPath: placeholder.path) {
            try? fileManager.startDownloadingUbiquitousItem(at: placeholder)
        }
        try? fileManager.startDownloadingUbiquitousItem(at: url)
        return true
    }

    static func userFacingError(
        _ error: Error,
        for url: URL,
        homeDirectory: String = NSHomeDirectory()
    ) -> Error {
        guard isInsideICloudDrive(url, homeDirectory: homeDirectory) else { return error }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == CocoaError.fileReadNoPermission.rawValue
            || nsError.code == CocoaError.fileWriteNoPermission.rawValue
        {
            return SettingsSyncError.iCloudDriveAccessDenied
        }
        if nsError.domain == NSPOSIXErrorDomain,
           nsError.code == Int(EPERM) || nsError.code == Int(EACCES)
        {
            return SettingsSyncError.iCloudDriveAccessDenied
        }
        return error
    }

    var statusTooltip: String {
        guard let fileURL else { return "" }
        let pathText = displayPath ?? fileURL.path
        switch status {
        case .disabled:
            return ""
        case let .synced(date):
            if let date {
                let formatted = Self.tooltipDateFormatter.string(from: date)
                return "\(pathText)\n\(String(format: "Last updated %@".i18n(), formatted))"
            }
            return pathText
        case .syncing:
            return "\(pathText)\n\("Syncing…".i18n())"
        case let .error(message):
            return "\(pathText)\n\(message)"
        }
    }

    static func normalizeConfigURL(_ url: URL, fileManager: FileManager = .default) -> URL {
        let expandedURL: URL
        if url.path.hasPrefix("~") {
            let expandedPath = (url.path as NSString).expandingTildeInPath
            expandedURL = URL(fileURLWithPath: expandedPath, isDirectory: url.hasDirectoryPath)
        } else {
            expandedURL = url
        }

        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: expandedURL.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue {
                return expandedURL
                    .standardizedFileURL
                    .appendingPathComponent(defaultFileName, isDirectory: false)
            }
            return expandedURL.standardizedFileURL
        }

        if expandedURL.hasDirectoryPath {
            return expandedURL
                .standardizedFileURL
                .appendingPathComponent(defaultFileName, isDirectory: false)
        }

        if expandedURL.pathExtension.lowercased() == "json" {
            return expandedURL.standardizedFileURL
        }

        return expandedURL
            .standardizedFileURL
            .appendingPathComponent(defaultFileName, isDirectory: false)
    }

    static func displayPath(for url: URL, homeDirectory: String = NSHomeDirectory()) -> String {
        switch locationKind(for: url, homeDirectory: homeDirectory) {
        case let .cloudDrive(name, relativePath):
            return relativePath.isEmpty ? name : "\(name)/\(relativePath)"
        case let .custom(displayPath):
            return displayPath
        }
    }

    func start() {
        guard let fileURL else {
            status = .disabled
            return
        }

        rememberAccessibilityFallback()
        attachLocalObservers()
        attachFileWatchers(for: fileURL)
        performIncomingSync()
    }

    func flushPendingAndStop() {
        if pendingLocalPush, fileURL != nil {
            flushOutgoingSync()
        }
        detachAllObserversAndWatchers()
    }

    func link(url: URL, resolution: SettingsSyncResolution) throws {
        guard let preferencesVM else { return }
        let normalizedURL = Self.normalizeConfigURL(url, fileManager: fileManager)
        let activePresenter = normalizedURL == fileURL ? filePresenter : nil

        switch resolution {
        case .loadFromFile:
            if requestCloudDownloadIfNeeded(for: normalizedURL) {
                guard fileURL == nil else { throw SettingsSyncError.cloudFilePending }
                activateSync(
                    at: normalizedURL,
                    lastSyncedAt: nil,
                    lastSyncedSemanticHash: nil,
                    lastSyncedBackup: nil,
                    lastProcessedDataHash: nil,
                    requiresAccessibility: false,
                    initialStatus: .syncing
                )
                return
            }

            let fingerprint = currentFileFingerprint(for: normalizedURL)
            let data: Data
            do {
                data = try coordinatedReadData(from: normalizedURL, presenter: activePresenter)
            } catch {
                throw Self.userFacingError(error, for: normalizedURL, homeDirectory: homeDirectory)
            }
            let incoming = try validatedBackupForSync(from: data)
            let scopes = enabledScopes
            let allowEnhancedMode = isAccessibilityGranted
            let requiresAccessibility = scopes.contains(.generalAndSystem)
                && incoming.preferences.isEnhancedModeEnabled == true
                && !allowEnhancedMode

            try applyIncomingBackupLocally(incoming, scopes: scopes, from: normalizedURL)

            let now = Date()
            let semanticHash = try incoming.semanticHash()
            activateSync(
                at: normalizedURL,
                lastSyncedAt: now,
                lastSyncedSemanticHash: semanticHash,
                lastSyncedBackup: incoming,
                lastProcessedDataHash: data.sha256(),
                fingerprint: fingerprint,
                requiresAccessibility: requiresAccessibility
            )

        case .createNew, .overwriteWithCurrent:
            if resolution == .overwriteWithCurrent, requestCloudDownloadIfNeeded(for: normalizedURL) {
                throw SettingsSyncError.cloudFilePending
            }
            var backup = try preferencesVM.makeSettingsBackup(forSync: true)
            try backup.prepareForSync(scopes: Set(SettingsSyncScope.allCases))
            let data = try PreferencesVM.encodeSettingsBackup(backup)
            let fingerprint: FileFingerprint?
            do {
                fingerprint = try coordinatedWriteData(
                    data,
                    to: normalizedURL,
                    presenter: activePresenter,
                    condition: resolution == .createNew ? .create : .overwrite,
                    createParentDirectory: true
                )
            } catch {
                throw Self.userFacingError(error, for: normalizedURL, homeDirectory: homeDirectory)
            }

            let now = Date()
            let semanticHash = try backup.semanticHash()
            activateSync(
                at: normalizedURL,
                lastSyncedAt: now,
                lastSyncedSemanticHash: semanticHash,
                lastSyncedBackup: backup,
                lastProcessedDataHash: data.sha256(),
                fingerprint: fingerprint,
                requiresAccessibility: false
            )
        }
    }

    func stopSyncing() {
        detachAllObserversAndWatchers()
        scopesAwaitingRepair.removeAll()
        pendingLocalPush = false
        scopesAwaitingImport.removeAll()
        needsWatcherRefresh = false
        fileURL = nil
        lastSyncedAt = nil
        lastSyncedSemanticHash = nil
        lastSyncedBackup = nil
        lastProcessedDataHash = nil
        lastObservedFileFingerprint = nil
        syncedRequiresAccessibilityPermission = false
        status = .disabled

        userDefaults.removeObject(forKey: Self.syncedShortcutIDsDefaultsKey)
        userDefaults.removeObject(forKey: Self.lastBackupDefaultsKey)
        userDefaults.removeObject(forKey: Self.lastLocalPreferencesDefaultsKey)
        userDefaults.removeObject(forKey: Self.filePathDefaultsKey)
        userDefaults.removeObject(forKey: Self.lastSyncedAtDefaultsKey)
        userDefaults.removeObject(forKey: Self.lastSyncedSemanticHashDefaultsKey)
        userDefaults.removeObject(forKey: Self.syncedRequiresAccessibilityDefaultsKey)
    }

    func setScope(_ scope: SettingsSyncScope, enabled: Bool) {
        let wasEnabled = enabledScopes.contains(scope)
        guard wasEnabled != enabled else { return }

        if enabled {
            enabledScopes.insert(scope)
            if fileURL != nil {
                scopesAwaitingImport.insert(scope)
            }
        } else {
            enabledScopes.remove(scope)
            scopesAwaitingImport.remove(scope)
            scopesAwaitingRepair.remove(scope)
            if scope == .generalAndSystem {
                setRequiresAccessibilityPermission(false)
            }
        }
        Self.saveEnabledScopes(enabledScopes, to: userDefaults)

        if fileURL != nil, enabled || status.errorMessage != nil {
            lastProcessedDataHash = nil
            performIncomingSync()
        }
    }

    func revealInFinder() {
        guard let fileURL else { return }
        if fileManager.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            let parent = fileURL.deletingLastPathComponent()
            if fileManager.fileExists(atPath: parent.path) {
                NSWorkspace.shared.open(parent)
            }
        }
    }

    @discardableResult
    func syncNow() -> SettingsSyncManualResult {
        guard let fileURL, let preferencesVM else { return .noChanges }

        if requestCloudDownloadIfNeeded(for: fileURL) {
            status = .syncing
            return .syncing
        }

        if lastSyncedSemanticHash == nil {
            return performIncomingSync()
        }

        if pendingLocalPush || !fileManager.fileExists(atPath: fileURL.path) {
            return flushOutgoingSync(recreateMissingFile: true)
        }

        if !scopesAwaitingImport.isEmpty {
            return performIncomingSync()
        }

        guard !enabledScopes.isEmpty else {
            status = .synced(lastSyncedAt)
            return .noChanges
        }

        do {
            let fingerprint = currentFileFingerprint(for: fileURL)
            let data = try coordinatedReadData(from: fileURL, presenter: filePresenter)
            let incoming = try decodeLinkedBackup(data)
            let incomingHash = try incoming.semanticHash()

            if incomingHash == lastSyncedSemanticHash {
                let localBackup = try preferencesVM.makeSettingsBackup(forSync: true)
                let (effectiveLocal, scopesToApply) = try mergeForOutgoing(existing: incoming, local: localBackup)
                if try !scopesToApply.isEmpty || effectiveLocal.semanticHash() != incomingHash {
                    return flushOutgoingSync()
                } else {
                    lastProcessedDataHash = data.sha256()
                    lastObservedFileFingerprint = fingerprint
                    lastSyncedBackup = incoming
                    scopesAwaitingRepair.removeAll()
                    setRequiresAccessibilityPermission(
                        enabledScopes.contains(.generalAndSystem)
                            && incoming.preferences.isEnhancedModeEnabled == true
                            && !isAccessibilityGranted
                    )
                    status = .synced(lastSyncedAt)
                    return .noChanges
                }
            } else {
                return performIncomingSync()
            }
        } catch {
            let friendlyError = Self.userFacingError(error, for: fileURL, homeDirectory: homeDirectory)
            status = .error(friendlyError.localizedDescription)
            return .failed
        }
    }

    func handleLocalChange() {
        guard !isApplyingIncoming,
              !(preferencesVM?.isSyncingPreviewAppearance ?? false),
              fileURL != nil,
              !enabledScopes.isEmpty
        else { return }

        rememberAccessibilityFallback()
        pendingLocalPush = true
        outgoingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.flushOutgoingSync()
            }
        }
        outgoingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    @discardableResult
    func flushOutgoingSync(recreateMissingFile: Bool = false) -> SettingsSyncManualResult {
        outgoingWorkItem?.cancel()
        outgoingWorkItem = nil

        guard let fileURL, let preferencesVM, !isApplyingIncoming else {
            pendingLocalPush = false
            return .noChanges
        }
        guard !enabledScopes.isEmpty else {
            pendingLocalPush = false
            return .noChanges
        }

        if requestCloudDownloadIfNeeded(for: fileURL) {
            pendingLocalPush = true
            status = .syncing
            return .syncing
        }

        if lastSyncedSemanticHash == nil {
            return performIncomingSync()
        }
        status = .syncing

        var retryOnFailure = true
        do {
            let localBackup = try preferencesVM.makeSettingsBackup(forSync: true)
            let existing: SettingsBackup
            let existingData: Data?
            let fingerprint = currentFileFingerprint(for: fileURL)
            if fileManager.fileExists(atPath: fileURL.path) {
                let data = try coordinatedReadData(from: fileURL, presenter: filePresenter)
                existing = try decodeLinkedBackup(data)
                existingData = data
            } else {
                guard var previous = lastSyncedBackup else {
                    throw SettingsSyncError.fileNotFound
                }
                retryOnFailure = try !locallyChangedScopes(localBackup, since: previous).isEmpty
                let parent = resolveSymlinkTarget(for: fileURL).deletingLastPathComponent()
                guard fileManager.fileExists(atPath: parent.path) else {
                    throw SettingsSyncError.parentDirectoryMissing
                }
                guard recreateMissingFile || retryOnFailure else {
                    pendingLocalPush = false
                    status = .error(SettingsSyncError.fileNotFound.localizedDescription)
                    return .noChanges
                }
                try previous.prepareForSync(scopes: enabledScopes)
                if syncedRequiresAccessibilityPermission {
                    previous.preferences.isEnhancedModeEnabled = true
                }
                existing = previous
                existingData = nil
            }

            var (merged, scopesToApply) = try mergeForOutgoing(existing: existing, local: localBackup)
            try merged.prepareForSync(scopes: enabledScopes)
            let requiresAccessibility = enabledScopes.contains(.generalAndSystem)
                && merged.preferences.isEnhancedModeEnabled == true
                && !isAccessibilityGranted

            if !scopesToApply.isEmpty {
                try applyIncomingBackupLocally(merged, scopes: scopesToApply, from: fileURL)
                lastShortcutDefaultsSnapshot = currentShortcutDefaultsSnapshot()
            }

            let mergedHash = try merged.semanticHash()
            let existingHash = try existing.semanticHash()
            if let existingData, existingHash == mergedHash {
                lastProcessedDataHash = existingData.sha256()
                lastObservedFileFingerprint = fingerprint
                lastSyncedSemanticHash = mergedHash
                lastSyncedBackup = merged
                if !scopesToApply.isEmpty {
                    lastSyncedAt = Date()
                }
                setRequiresAccessibilityPermission(requiresAccessibility)
                persistSyncMetadata()
                status = .synced(lastSyncedAt)
                return scopesToApply.isEmpty ? .noChanges : .synced
            }

            if !scopesToApply.isEmpty {
                let importedScopes = try scopesToApply.filter { scope in
                    try merged.semanticHash(scopes: [scope]) == existing.semanticHash(scopes: [scope])
                }
                lastSyncedBackup = existing
                lastSyncedSemanticHash = existingHash
                lastProcessedDataHash = existingData?.sha256()
                setRequiresAccessibilityPermission(requiresAccessibility)
                persistSyncMetadata(importedBeforeWrite: importedScopes)
            }

            let data = try PreferencesVM.encodeSettingsBackup(merged)
            let writtenFingerprint = try coordinatedWriteData(
                data,
                to: fileURL,
                presenter: filePresenter,
                condition: existingData.map(WriteCondition.unchanged) ?? .create,
                createParentDirectory: false
            )

            let now = Date()
            lastProcessedDataHash = data.sha256()
            lastObservedFileFingerprint = writtenFingerprint
            lastSyncedSemanticHash = mergedHash
            lastSyncedBackup = merged
            lastSyncedAt = now
            lastShortcutDefaultsSnapshot = currentShortcutDefaultsSnapshot()
            setRequiresAccessibilityPermission(requiresAccessibility)
            persistSyncMetadata()
            status = .synced(now)
            return .synced
        } catch {
            pendingLocalPush = retryOnFailure
            let friendlyError = Self.userFacingError(error, for: fileURL, homeDirectory: homeDirectory)
            status = .error(friendlyError.localizedDescription)
            return .failed
        }
    }

    func handleExternalFileEvent(requiresWatcherRefresh: Bool = false) {
        guard fileURL != nil else { return }
        if requiresWatcherRefresh {
            needsWatcherRefresh = true
        }

        incomingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.performIncomingSync()
            }
        }
        incomingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + incomingDebounceInterval, execute: workItem)
    }

    func performFallbackCheckIfNeeded() {
        guard let fileURL else { return }
        refreshFileWatchersIfNeeded(for: fileURL)

        if requestCloudDownloadIfNeeded(for: fileURL) {
            status = .syncing
            return
        }

        if !fileManager.fileExists(atPath: fileURL.path) {
            performIncomingSync()
            return
        }
        let fingerprint = currentFileFingerprint(for: fileURL)
        if let fingerprint, fingerprint == lastObservedFileFingerprint, status.errorMessage == nil {
            return
        }
        performIncomingSync()
    }

    @discardableResult
    func performIncomingSync() -> SettingsSyncManualResult {
        incomingWorkItem?.cancel()
        incomingWorkItem = nil

        guard let fileURL, let preferencesVM else { return .noChanges }
        if needsWatcherRefresh {
            needsWatcherRefresh = false
            attachFileWatchers(for: fileURL)
        } else {
            refreshFileWatchersIfNeeded(for: fileURL)
        }

        guard !enabledScopes.isEmpty else {
            status = .synced(lastSyncedAt)
            return .noChanges
        }

        if requestCloudDownloadIfNeeded(for: fileURL) {
            status = .syncing
            return .syncing
        }

        guard fileManager.fileExists(atPath: fileURL.path) else {
            lastObservedFileFingerprint = nil
            let parent = resolveSymlinkTarget(for: fileURL).deletingLastPathComponent()
            let parentExists = fileManager.fileExists(atPath: parent.path)
            if parentExists, pendingLocalPush, outgoingWorkItem == nil,
               lastSyncedBackup != nil, lastSyncedSemanticHash != nil
            {
                return flushOutgoingSync()
            }
            let missingError: SettingsSyncError = parentExists ? .fileNotFound : .parentDirectoryMissing
            status = .error(missingError.localizedDescription)
            return .failed
        }

        do {
            let fingerprint = currentFileFingerprint(for: fileURL)
            let data = try coordinatedReadData(from: fileURL, presenter: filePresenter)
            let dataHash = data.sha256()
            let retryPending = pendingLocalPush && (lastObservedFileFingerprint == nil || status.errorMessage != nil)
            if !retryPending, dataHash == lastProcessedDataHash,
               let fingerprint,
               fingerprint == lastObservedFileFingerprint
            {
                if case .error = status, !pendingLocalPush {
                    status = .synced(lastSyncedAt)
                }
                return .noChanges
            }

            let incoming = try decodeLinkedBackup(data)
            let incomingHash = try incoming.semanticHash()

            if pendingLocalPush, lastSyncedSemanticHash != nil,
               retryPending || !scopesAwaitingImport.isEmpty || dataHash != lastProcessedDataHash
            {
                return flushOutgoingSync()
            }

            let allowEnhancedMode = isAccessibilityGranted
            let requiresAccessibility = enabledScopes.contains(.generalAndSystem)
                && incoming.preferences.isEnhancedModeEnabled == true
                && !allowEnhancedMode

            let localBackup = try preferencesVM.makeSettingsBackup(forSync: true)
            let localComparable: SettingsBackup
            if let lastSyncedBackup, !scopesAwaitingImport.contains(.rulesAndShortcuts) {
                localComparable = Self.preservingForeignShortcutState(
                    from: lastSyncedBackup,
                    onto: localBackup,
                    local: localBackup
                )
            } else {
                localComparable = localBackup
            }

            let effectiveIncoming = incoming.effectiveImport(
                onto: localComparable,
                scopes: enabledScopes,
                allowEnhancedMode: allowEnhancedMode
            )

            var changedScopes = try enabledScopes.filter { scope in
                try effectiveIncoming.semanticHash(scopes: [scope]) != localComparable.semanticHash(scopes: [scope])
            }
            if enabledScopes.contains(.rulesAndShortcuts),
               !syncedShortcutIDs.isSubset(of: incoming.keyboardShortcuts.keys)
            {
                changedScopes.insert(.rulesAndShortcuts)
            }
            if changedScopes.isEmpty {
                lastProcessedDataHash = dataHash
                lastObservedFileFingerprint = fingerprint
                lastSyncedSemanticHash = incomingHash
                lastSyncedBackup = incoming
                setRequiresAccessibilityPermission(requiresAccessibility)
                persistSyncMetadata()
                status = .synced(lastSyncedAt)
                return .noChanges
            }

            let wasInError: Bool
            if case .error = status {
                wasInError = true
            } else {
                wasInError = false
            }

            try applyIncomingBackupLocally(incoming, scopes: changedScopes, from: fileURL)

            if wasInError {
                attachFileWatchers(for: fileURL)
            }

            let now = Date()
            lastProcessedDataHash = dataHash
            lastObservedFileFingerprint = fingerprint
            lastSyncedSemanticHash = incomingHash
            lastSyncedBackup = incoming
            lastSyncedAt = now
            lastShortcutDefaultsSnapshot = currentShortcutDefaultsSnapshot()
            setRequiresAccessibilityPermission(requiresAccessibility)
            persistSyncMetadata()
            status = .synced(now)
            return .synced
        } catch {
            let friendlyError = Self.userFacingError(error, for: fileURL, homeDirectory: homeDirectory)
            status = .error(friendlyError.localizedDescription)
            return .failed
        }
    }

    private func validatedBackupForSync(from data: Data) throws -> SettingsBackup {
        var backup = try PreferencesVM.decodeSettingsBackup(from: data)
        try backup.prepareForSync(scopes: enabledScopes)
        return backup
    }

    private func decodeLinkedBackup(_ data: Data) throws -> SettingsBackup {
        do {
            return try validatedBackupForSync(from: data)
        } catch {
            if pendingLocalPush, let base = lastSyncedBackup, let preferencesVM {
                if let changes = try? locallyChangedScopes(preferencesVM.makeSettingsBackup(forSync: true), since: base) {
                    scopesAwaitingRepair.formUnion(enabledScopes.subtracting(changes))
                }
            } else {
                scopesAwaitingRepair.formUnion(enabledScopes)
            }
            lastProcessedDataHash = nil
            throw error
        }
    }

    private func applyIncomingBackupLocally(
        _ incoming: SettingsBackup,
        scopes: Set<SettingsSyncScope>,
        from url: URL
    ) throws {
        guard let preferencesVM, !scopes.isEmpty else { return }
        isApplyingIncoming = true
        defer { isApplyingIncoming = false }

        var backup = incoming
        if backup.preferences.isAutoAppearanceMode == true {
            backup.preferences.appearanceMode = nil
        }
        if let current = preferencesVM.preferences.terminalRules, let incomingRules = backup.preferences.terminalRules {
            let completed = current.filter { !$0.normalizedProgram.isEmpty }
            var rules = incomingRules
            if rules.count == completed.count {
                for index in rules.indices {
                    rules[index].id = completed[index].id
                    rules[index].createdAt = completed[index].createdAt
                }
            }
            if rules == completed {
                backup.preferences.terminalRules = current
            } else {
                let incomingIDs = Set(incomingRules.map(\.id))
                let drafts = current.filter { $0.normalizedProgram.isEmpty && !incomingIDs.contains($0.id) }
                backup.preferences.terminalRules = incomingRules + drafts
            }
        }
        try preferencesVM.importSettingsBackup(
            backup,
            scopes: scopes,
            resetUndoHistory: scopes.contains(.rulesAndShortcuts),
            allowEnhancedMode: isAccessibilityGranted,
            onlyReplaceChangedRecords: true,
            previouslySyncedShortcutIDs: url == fileURL ? syncedShortcutIDs : []
        )
        scopesAwaitingImport.subtract(scopes)
        outgoingWorkItem?.cancel()
        outgoingWorkItem = nil
        if scopes.contains(.rulesAndShortcuts) {
            onAfterImport?()
        }
    }

    private func resolveSymlinkTarget(for url: URL) -> URL {
        var current = url
        var visited: Set<String> = [current.path]

        for _ in 0 ..< 32 {
            guard let destination = try? fileManager.destinationOfSymbolicLink(atPath: current.path) else {
                break
            }
            let next: URL
            if destination.hasPrefix("/") {
                next = URL(fileURLWithPath: destination).standardizedFileURL
            } else {
                next = URL(
                    fileURLWithPath: destination,
                    relativeTo: current.deletingLastPathComponent().resolvingSymlinksInPath()
                ).standardizedFileURL
            }
            if !visited.insert(next.path).inserted {
                break
            }
            current = next
        }
        return current
    }

    private func currentFileFingerprint(for url: URL) -> FileFingerprint? {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
            let linkAttrs = try? fileManager.attributesOfItem(atPath: url.path)
            let resolvedURL = resolveSymlinkTarget(for: url)
            guard let targetAttrs = try? fileManager.attributesOfItem(atPath: resolvedURL.path) else {
                return nil
            }
            return FileFingerprint(
                systemFileNumber: targetAttrs[.systemFileNumber] as? NSNumber,
                modificationDate: targetAttrs[.modificationDate] as? Date,
                size: targetAttrs[.size] as? NSNumber,
                linkSystemFileNumber: linkAttrs?[.systemFileNumber] as? NSNumber,
                linkDestination: resolvedURL.path
            )
        }

        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return FileFingerprint(
            systemFileNumber: attrs[.systemFileNumber] as? NSNumber,
            modificationDate: attrs[.modificationDate] as? Date,
            size: attrs[.size] as? NSNumber,
            linkSystemFileNumber: nil,
            linkDestination: nil
        )
    }

    private static func locallyControllableShortcutIDs(
        existing: SettingsBackup,
        local: SettingsBackup
    ) -> Set<String> {
        Set(InputSource.sources.flatMap { [$0.persistentIdentifier, $0.id] })
            .union(existing.hotKeyGroups.compactMap(\.id))
            .union(local.hotKeyGroups.compactMap(\.id))
            .union([
                PreferencesVM.functionKeysToggleShortcutId,
                PreferencesVM.showCurrentInputSourceShortcutId,
            ])
    }

    private static func preservingForeignShortcutState(
        from existing: SettingsBackup,
        onto candidate: SettingsBackup,
        local: SettingsBackup
    ) -> SettingsBackup {
        let controllable = locallyControllableShortcutIDs(existing: existing, local: local)

        var shortcuts = candidate.keyboardShortcuts
        for (id, shortcut) in existing.keyboardShortcuts where !controllable.contains(id) {
            shortcuts[id] = shortcut
        }

        var prefs = candidate.preferences
        prefs.shortcutOwnerIDs?.formIntersection(controllable)
        if let existingOwners = existing.preferences.shortcutOwnerIDs {
            let foreignOwners = existingOwners.subtracting(controllable)
            if !foreignOwners.isEmpty {
                prefs.shortcutOwnerIDs = (prefs.shortcutOwnerIDs ?? []).union(foreignOwners)
            }
        }

        guard shortcuts != candidate.keyboardShortcuts || prefs != candidate.preferences else {
            return candidate
        }

        return SettingsBackup(
            schemaVersion: candidate.schemaVersion,
            app: candidate.app,
            exportedAt: candidate.exportedAt,
            preferences: prefs,
            appRules: candidate.appRules,
            browserRules: candidate.browserRules,
            keyboardConfigs: candidate.keyboardConfigs,
            hotKeyGroups: candidate.hotKeyGroups,
            keyboardShortcuts: shortcuts
        )
    }

    private var preserveEnhancedMode: Bool {
        !isAccessibilityGranted || syncedRequiresAccessibilityPermission
    }

    private func locallyChangedScopes(
        _ local: SettingsBackup,
        since snapshot: SettingsBackup
    ) throws -> Set<SettingsSyncScope> {
        let writableScopes = enabledScopes.subtracting(scopesAwaitingImport)
        var base = snapshot
        try base.prepareForSync(scopes: writableScopes)
        let current = Self.preservingForeignShortcutState(from: base, onto: local, local: local)
        var previous = base
        if let lastLocalPreferences {
            previous.preferences = lastLocalPreferences
            previous = Self.preservingForeignShortcutState(from: base, onto: previous, local: local)
        }
        if let owners = current.preferences.shortcutOwnerIDs, let sharedOwners = base.preferences.shortcutOwnerIDs {
            let changedOwners = owners.symmetricDifference(previous.preferences.shortcutOwnerIDs ?? [])
            if changedOwners.isDisjoint(with: owners.symmetricDifference(sharedOwners)) {
                previous.preferences.shortcutOwnerIDs = owners
            }
        }
        if preserveEnhancedMode {
            previous.preferences.isEnhancedModeEnabled = current.preferences.isEnhancedModeEnabled
        }
        return try writableScopes.filter { scope in
            try current.semanticHash(scopes: [scope]) != previous.semanticHash(scopes: [scope])
        }
    }

    private func mergeForOutgoing(
        existing: SettingsBackup,
        local: SettingsBackup
    ) throws -> (merged: SettingsBackup, scopesToApply: Set<SettingsSyncScope>) {
        var scopesToWriteFromLocal = enabledScopes.subtracting(scopesAwaitingImport)
        var scopesToApply = scopesAwaitingImport

        if lastSyncedBackup == nil, try existing.semanticHash() != lastSyncedSemanticHash {
            return (existing, enabledScopes)
        }

        if let base = lastSyncedBackup, try existing.semanticHash() != lastSyncedSemanticHash {
            let localChanges = try locallyChangedScopes(local, since: base)
            for scope in scopesToWriteFromLocal {
                let remoteChanged = try existing.semanticHash(scopes: [scope]) != base.semanticHash(scopes: [scope])
                if remoteChanged && (!localChanges.contains(scope) || scopesAwaitingRepair.contains(scope)) {
                    scopesToWriteFromLocal.remove(scope)
                    scopesToApply.insert(scope)
                }
            }
        }

        var merged = existing.merging(from: local, scopes: scopesToWriteFromLocal)
        if merged.preferences.isAutoAppearanceMode == true, existing.preferences.isAutoAppearanceMode == true {
            merged.preferences.appearanceMode = existing.preferences.appearanceMode
        }

        if scopesToWriteFromLocal.contains(.rulesAndShortcuts) {
            merged = Self.preservingForeignShortcutState(
                from: existing,
                onto: merged,
                local: local
            )
            let changedForeignShortcut = merged.keyboardShortcuts.contains { id, shortcut in
                local.keyboardShortcuts[id] == nil && lastSyncedBackup?.keyboardShortcuts[id] != shortcut
            }
            if changedForeignShortcut || !syncedShortcutIDs.isSubset(of: existing.keyboardShortcuts.keys) {
                scopesToApply.insert(.rulesAndShortcuts)
            }
        }

        if enabledScopes.contains(.generalAndSystem), preserveEnhancedMode,
           let remoteEnhancedMode = existing.preferences.isEnhancedModeEnabled
        {
            merged.preferences.isEnhancedModeEnabled = remoteEnhancedMode
            if local.preferences.isEnhancedModeEnabled != (remoteEnhancedMode && isAccessibilityGranted) {
                scopesToApply.insert(.generalAndSystem)
            }
        }
        return (merged, scopesToApply)
    }

    private func rememberAccessibilityFallback() {
        if enabledScopes.contains(.generalAndSystem), !isAccessibilityGranted,
           lastSyncedBackup?.preferences.isEnhancedModeEnabled == true,
           !syncedRequiresAccessibilityPermission
        {
            setRequiresAccessibilityPermission(true)
        }
    }

    private func setRequiresAccessibilityPermission(_ required: Bool) {
        if syncedRequiresAccessibilityPermission != required {
            syncedRequiresAccessibilityPermission = required
        }
        userDefaults.set(required, forKey: Self.syncedRequiresAccessibilityDefaultsKey)
    }

    private func activateSync(
        at url: URL,
        lastSyncedAt: Date?,
        lastSyncedSemanticHash: String?,
        lastSyncedBackup: SettingsBackup?,
        lastProcessedDataHash: String?,
        fingerprint: FileFingerprint? = nil,
        requiresAccessibility: Bool,
        initialStatus: SettingsSyncStatus? = nil
    ) {
        outgoingWorkItem?.cancel()
        outgoingWorkItem = nil
        incomingWorkItem?.cancel()
        incomingWorkItem = nil
        pendingLocalPush = false
        scopesAwaitingImport.removeAll()
        needsWatcherRefresh = false

        if url != fileURL {
            userDefaults.removeObject(forKey: Self.syncedShortcutIDsDefaultsKey)
        }
        fileURL = url
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncedSemanticHash = lastSyncedSemanticHash
        self.lastSyncedBackup = lastSyncedBackup
        self.lastProcessedDataHash = lastProcessedDataHash
        lastObservedFileFingerprint = fingerprint
        lastShortcutDefaultsSnapshot = currentShortcutDefaultsSnapshot()
        setRequiresAccessibilityPermission(requiresAccessibility)
        status = initialStatus ?? .synced(lastSyncedAt)

        userDefaults.set(url.path, forKey: Self.filePathDefaultsKey)
        persistSyncMetadata()

        attachLocalObservers()
        attachFileWatchers(for: url)
    }

    private var lastLocalPreferences: SettingsBackupPreferences? {
        guard let data = userDefaults.data(forKey: Self.lastLocalPreferencesDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
    }

    private func persistSyncMetadata(importedBeforeWrite: Set<SettingsSyncScope>? = nil) {
        scopesAwaitingRepair.removeAll()
        pendingLocalPush = importedBeforeWrite != nil
        if let lastSyncedBackup {
            let data = try? PreferencesVM.encodeSettingsBackup(lastSyncedBackup)
            userDefaults.set(data, forKey: Self.lastBackupDefaultsKey)
            if let preferencesVM {
                let previous = importedBeforeWrite == nil ? nil : lastLocalPreferences
                let local = (previous ?? SettingsBackupPreferences()).merging(
                    from: SettingsBackupPreferences(preferencesVM.preferences, forSync: true),
                    scopes: importedBeforeWrite ?? enabledScopes
                )
                userDefaults.set(try? JSONEncoder().encode(local), forKey: Self.lastLocalPreferencesDefaultsKey)
            }
            if enabledScopes.contains(.rulesAndShortcuts) {
                let ids = lastSyncedBackup.keyboardShortcuts.keys.filter { !$0.isEmpty }
                userDefaults.set(ids.sorted(), forKey: Self.syncedShortcutIDsDefaultsKey)
            }
            scopesAwaitingImport.removeAll()
        } else {
            userDefaults.removeObject(forKey: Self.lastBackupDefaultsKey)
            userDefaults.removeObject(forKey: Self.lastLocalPreferencesDefaultsKey)
        }
        if let lastSyncedAt {
            userDefaults.set(lastSyncedAt, forKey: Self.lastSyncedAtDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.lastSyncedAtDefaultsKey)
        }
        if let lastSyncedSemanticHash {
            userDefaults.set(lastSyncedSemanticHash, forKey: Self.lastSyncedSemanticHashDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.lastSyncedSemanticHashDefaultsKey)
        }
    }

    private func attachLocalObservers() {
        guard !isObservingLocalChanges, let preferencesVM else { return }
        isObservingLocalChanges = true
        lastShortcutDefaultsSnapshot = currentShortcutDefaultsSnapshot()

        preferencesVM.$preferences
            .dropFirst()
            .sink { [weak self] _ in
                self?.handleLocalChange()
            }
            .store(in: localObserversBag)

        NotificationCenter.default.publisher(
            for: .NSManagedObjectContextDidSave,
            object: preferencesVM.container.viewContext
        )
        .sink { [weak self] _ in
            self?.handleLocalChange()
        }
        .store(in: localObserversBag)

        preferencesVM.localSettingsDidChange
            .sink { [weak self] in
                self?.handleLocalChange()
            }
            .store(in: localObserversBag)

        NotificationCenter.default.publisher(
            for: UserDefaults.didChangeNotification,
            object: shortcutUserDefaults
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            guard let self, self.fileURL != nil, !self.isApplyingIncoming else { return }
            let snapshot = self.currentShortcutDefaultsSnapshot()
            guard snapshot != self.lastShortcutDefaultsSnapshot else { return }
            self.lastShortcutDefaultsSnapshot = snapshot
            self.handleLocalChange()
        }
        .store(in: localObserversBag)

        preferencesVM.permissionsVM.$isAccessibilityEnabled
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] granted in
                guard let self, self.fileURL != nil, self.enabledScopes.contains(.generalAndSystem) else { return }
                if granted, self.syncedRequiresAccessibilityPermission {
                    self.lastProcessedDataHash = nil
                    self.performIncomingSync()
                } else if !granted {
                    self.rememberAccessibilityFallback()
                    self.lastProcessedDataHash = nil
                    self.performIncomingSync()
                }
            }
            .store(in: localObserversBag)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.performFallbackCheckIfNeeded()
            }
            .store(in: localObserversBag)

        if let fallbackCheckInterval, fallbackCheckInterval > 0 {
            Timer.publish(
                every: fallbackCheckInterval,
                tolerance: min(fallbackCheckInterval * 0.1, 30),
                on: .main,
                in: .common
            )
            .autoconnect()
            .sink { [weak self] _ in
                self?.performFallbackCheckIfNeeded()
            }
            .store(in: localObserversBag)
        }
    }

    private func desiredWatchDirectories(for url: URL) -> [URL] {
        let candidates: [URL] = [
            url.deletingLastPathComponent().standardizedFileURL,
            resolveSymlinkTarget(for: url).deletingLastPathComponent().standardizedFileURL,
            url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL,
        ]
        var directories: [URL] = []

        for candidate in candidates {
            var dir = candidate
            while !fileManager.fileExists(atPath: dir.path) {
                let parent = dir.deletingLastPathComponent().standardizedFileURL
                if parent.path == dir.path {
                    break
                }
                dir = parent
            }
            if fileManager.fileExists(atPath: dir.path), !directories.contains(dir) {
                directories.append(dir)
            }
        }
        return directories
    }

    private func refreshFileWatchersIfNeeded(for url: URL) {
        let desired = desiredWatchDirectories(for: url)
        let current = directoryMonitors.map(\.directoryURL)
        if current != desired {
            attachFileWatchers(for: url)
        }
    }

    private func attachFileWatchers(for url: URL) {
        detachFileWatchers()

        let presenter = SettingsSyncFilePresenter(
            url: url,
            operationQueue: presenterQueue,
            onExternalChange: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleExternalFileEvent()
                }
            },
            onMoved: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleExternalFileEvent(requiresWatcherRefresh: true)
                }
            },
            onDeletion: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleExternalFileEvent(requiresWatcherRefresh: true)
                }
            }
        )
        filePresenter = presenter
        NSFileCoordinator.addFilePresenter(presenter)

        for directory in desiredWatchDirectories(for: url) {
            if let monitor = DirectoryMonitor(
                directoryURL: directory,
                queue: directoryMonitorQueue,
                onChange: { [weak self] flags in
                    let invalidated = !flags.intersection([.delete, .rename, .revoke]).isEmpty
                    Task { @MainActor [weak self] in
                        self?.handleExternalFileEvent(requiresWatcherRefresh: invalidated)
                    }
                }
            ) {
                directoryMonitors.append(monitor)
            }
        }
    }

    private func detachFileWatchers() {
        if let presenter = filePresenter {
            NSFileCoordinator.removeFilePresenter(presenter)
            filePresenter = nil
        }
        directoryMonitors.forEach { $0.invalidate() }
        directoryMonitors.removeAll()
    }

    private func detachAllObserversAndWatchers() {
        outgoingWorkItem?.cancel()
        outgoingWorkItem = nil
        incomingWorkItem?.cancel()
        incomingWorkItem = nil
        detachFileWatchers()
        localObserversBag.cancel()
        isObservingLocalChanges = false
    }

    private func coordinatedReadData(from url: URL, presenter: NSFilePresenter?) throws -> Data {
        var coordinationError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator(filePresenter: presenter)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            readResult = Result { try Data(contentsOf: coordinatedURL) }
        }
        if let coordinationError {
            throw coordinationError
        }
        return try (readResult ?? .failure(SettingsSyncError.fileNotFound)).get()
    }

    private enum WriteCondition {
        case create
        case unchanged(Data)
        case overwrite
    }

    private func coordinatedWriteData(
        _ data: Data,
        to url: URL,
        presenter: NSFilePresenter?,
        condition: WriteCondition,
        createParentDirectory: Bool
    ) throws -> FileFingerprint? {
        let writeTarget = resolveSymlinkTarget(for: url)
        let parent = writeTarget.deletingLastPathComponent()
        if createParentDirectory, !fileManager.fileExists(atPath: parent.path) {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        var coordinationError: NSError?
        var writeError: Error?
        var writtenFingerprint: FileFingerprint?
        let coordinator = NSFileCoordinator(filePresenter: presenter)
        coordinator.coordinate(writingItemAt: writeTarget, options: .forReplacing, error: &coordinationError) { coordinatedURL in
            do {
                guard self.cloudDownloadTarget(for: coordinatedURL) == nil else {
                    throw CocoaError(.fileWriteFileExists)
                }
                switch condition {
                case .create:
                    let temporary = coordinatedURL.deletingLastPathComponent()
                        .appendingPathComponent(".\(UUID().uuidString).tmp")
                    try data.write(to: temporary, options: .withoutOverwriting)
                    if renamex_np(temporary.path, coordinatedURL.path, UInt32(RENAME_EXCL)) != 0 {
                        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                        try? self.fileManager.removeItem(at: temporary)
                        throw error
                    }
                case let .unchanged(expected):
                    guard try Data(contentsOf: coordinatedURL) == expected else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    try data.write(to: coordinatedURL, options: .atomic)
                case .overwrite:
                    try data.write(to: coordinatedURL, options: .atomic)
                }
                let fingerprint = self.currentFileFingerprint(for: url)
                if (try? Data(contentsOf: url)) == data {
                    writtenFingerprint = fingerprint
                }
            } catch {
                writeError = error
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        if let writeError {
            throw writeError
        }
        return writtenFingerprint
    }

    private func currentShortcutDefaultsSnapshot() -> [String: Data] {
        var snapshot: [String: Data] = [:]
        for (key, value) in shortcutUserDefaults.dictionaryRepresentation()
        where key.hasPrefix(Self.shortcutDefaultsPrefix)
        {
            if let data = value as? Data {
                snapshot[key] = data
            } else if let string = value as? String {
                snapshot[key] = Data(string.utf8)
            }
        }
        return snapshot
    }

    private static func loadEnabledScopes(from userDefaults: UserDefaults) -> Set<SettingsSyncScope> {
        guard let rawValues = userDefaults.stringArray(forKey: enabledScopesDefaultsKey) else {
            return SettingsSyncScope.defaultEnabledScopes
        }
        return Set(rawValues.compactMap(SettingsSyncScope.init(rawValue:)))
    }

    private static func saveEnabledScopes(_ scopes: Set<SettingsSyncScope>, to userDefaults: UserDefaults) {
        userDefaults.set(scopes.map(\.rawValue).sorted(), forKey: enabledScopesDefaultsKey)
    }

    private static let tooltipDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
}
