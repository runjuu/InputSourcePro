import AppKit
import AXSwift
import Carbon
import Combine
import CombineExt
import KeyboardShortcuts
import LaunchAtLogin
import Sparkle
import SwiftUI

@MainActor
final class RuntimeRuleChangeNotifier: ObservableObject {
    enum Scope {
        case all, browser, terminal
    }

    @Published private(set) var version = 0
    private let subject = PassthroughSubject<Scope, Never>()

    var scopedChanges: AnyPublisher<Scope, Never> {
        subject.eraseToAnyPublisher()
    }

    var changes: AnyPublisher<Void, Never> {
        subject.mapToVoid().eraseToAnyPublisher()
    }

    func notify(_ scope: Scope = .all) {
        version += 1
        subject.send(scope)
    }
}

@MainActor
final class PreferencesVM: ObservableObject {
    // Core Data's generated subclasses need one shared model across persistent and in-memory stores.
    static let managedObjectModel = NSPersistentContainer(name: "Main").managedObjectModel

    @Published
    private(set) var preferences = Preferences()

    @Published
    var keyboardConfigs: [KeyboardConfig] = []

    var permissionsVM: PermissionsVM

    private let appIconController: AppIconController?
    @Published private(set) var appIconIssue: AppIconController.Issue?

    private let updateDefaults: UserDefaults
    private lazy var updateChannel = UpdateChannelSettings(defaults: updateDefaults)
    let updateUserDriverDelegate = UpdateUserDriverDelegate()

    var receivesBetaUpdates: Bool {
        get { updateChannel.receivesBetaUpdates }
        set {
            let previous = updateChannel.receivesBetaUpdates
            guard previous != newValue else { return }
            objectWillChange.send()
            updateChannel.receivesBetaUpdates = newValue
            undoManager.registerUndo(withTarget: self) { $0.receivesBetaUpdates = previous }
        }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? false }
        set {
            guard let updater, updater.automaticallyChecksForUpdates else { return }
            let previous = updater.automaticallyDownloadsUpdates
            guard previous != newValue else { return }
            updater.automaticallyDownloadsUpdates = newValue
            undoManager.registerUndo(withTarget: self) { $0.automaticallyDownloadsUpdates = previous }
        }
    }

    var automaticallyRestartsAfterUpdate: Bool {
        get { updateChannel.automaticallyRestartsAfterUpdate }
        set {
            let previous = updateChannel.automaticallyRestartsAfterUpdate
            guard previous != newValue else { return }
            objectWillChange.send()
            updateChannel.automaticallyRestartsAfterUpdate = newValue
            undoManager.registerUndo(withTarget: self) { $0.automaticallyRestartsAfterUpdate = previous }
        }
    }

    var canAutomaticallyRestartAfterUpdate: Bool {
        updater?.automaticallyChecksForUpdates == true && automaticallyDownloadsUpdates
    }

    var isInstallingSilently: Bool {
        updater != nil && updateChannel.isInstallingSilently
    }

    private var updaterController: SPUStandardUpdaterController?
    private(set) var updater: SPUUpdater?

    private(set) var isUserInitiatedUpdateSessionInProgress = false
    private(set) var updateCheckGeneration = 0

    var isUpdateUIInProgress: Bool {
        isUserInitiatedUpdateSessionInProgress || updateUserDriverDelegate.isPresentingUpdateUI
    }

    var cancelBag = CancelBag()

    var appKeyboardCache = AppKeyboardCache()

    /// The latest program seen in each terminal's focused pane, kept for runtime only.
    var terminalPrograms: [Terminal: TerminalProgram] = [:]

    /// The terminal whose floating panel has focus (`TerminalPanelFocus`); it
    /// stands in for the frontmost app.
    var terminalPanel: NSRunningApplication?

    /// The tty of the latest reading of each terminal's focused pane, shell readings included.
    var terminalTTYs: [Terminal: String] = [:]

    /// Panes whose program controls the input source (`isp:` commands); runtime only.
    var terminalControl = TerminalControlTracker<InputSource>()
    var hasDeferredTerminalReturn: () -> Bool = { false }
    var focusForSilentRestart: () -> SilentUpdateFocus? = { nil }

    let runtimeRuleChangeNotifier = RuntimeRuleChangeNotifier()
    let undoManager = UndoManager()
    let undoRedoChanges = PassthroughSubject<Void, Never>()
    let localSettingsDidChange = PassthroughSubject<Void, Never>()
    private let inputSourceNotificationCenter: NotificationCenter
    private(set) lazy var enabledInputSourceChanges = inputSourceNotificationCenter
        .publisher(for: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String))
        .mapToVoid()
        .receive(on: DispatchQueue.main)
        .handleEvents(receiveOutput: { [weak self] in self?.migrateShortcutPreferencesIfNeed() })
        .share()
        .eraseToAnyPublisher()

    lazy var settingsSync = SettingsSyncManager(preferencesVM: self)

    private struct ContinuousEdit {
        let id: UUID
        var before: SettingsBackupPreferences
        var after: SettingsBackupPreferences

        mutating func append(before next: SettingsBackupPreferences, after latest: SettingsBackupPreferences) {
            if after != next {
                next.restoreSnapshot(to: &before, replacing: after)
            }
            after = latest
        }
    }

    private var continuousEditID: UUID?
    private var pendingContinuousEdit: ContinuousEdit?
    private(set) var isSyncingPreviewAppearance = false

    var runtimeRuleChanges: AnyPublisher<Void, Never> {
        runtimeRuleChangeNotifier.changes
    }

    let container: NSPersistentContainer
    let mainStorage: MainStorage

    let versionStr = Bundle.main.displayVersion

    let buildStr = "\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown")"

    @Published
    var canChecksForUpdates = false

    @Published
    private(set) var updateStatus: UpdateStatus = .unchecked

    @Published
    private(set) var updateCheckFrequency: UpdateCheckFrequency = .manual

    init(
        permissionsVM: PermissionsVM,
        container: NSPersistentContainer,
        appIconController: AppIconController? = nil,
        inputSourceNotificationCenter: NotificationCenter = DistributedNotificationCenter.default(),
        updateDefaults: UserDefaults = .standard
    ) {
        self.updateDefaults = updateDefaults
        self.permissionsVM = permissionsVM
        self.container = container
        self.appIconController = appIconController
        mainStorage = MainStorage(container: container)
        self.inputSourceNotificationCenter = inputSourceNotificationCenter

        container.viewContext.undoManager = undoManager
        terminalControl.setEnabledTerminals(preferences.enabledTerminals.compactMap(Terminal.init(rawValue:)))
        updateUserDriverDelegate.onUpdatePresentationStateChanged = { [weak self] isPresenting in
            guard let self, isPresenting else { return }
            self.updateCheckGeneration += 1
        }
        watchKeyboardConfigsChange()

        if let appIconController {
            appIconIssue = appIconController.restore(preferences.appIconChoice)
            $preferences
                .map(\.appIconChoice)
                .removeDuplicates()
                .dropFirst()
                .map(appIconController.apply)
                .assign(to: &$appIconIssue)
        }

        enabledInputSourceChanges
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: cancelBag)

        Publishers.Merge(
            NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange, object: undoManager),
            NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange, object: undoManager)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            guard let self else { return }
            let context = self.container.viewContext
            if context.hasChanges {
                let changed = [context.insertedObjects, context.updatedObjects, context.deletedObjects].joined()
                let appRulesChanged = changed.contains { $0 is AppRule }
                let browserRulesChanged = changed.contains { $0 is BrowserRule }
                if self.saveContext(), appRulesChanged || browserRulesChanged {
                    self.notifyRuntimeRulesChanged(appRulesChanged ? .all : .browser)
                }
            }
            self.undoRedoChanges.send(())
        }
        .store(in: cancelBag)
    }

    convenience init(permissionsVM: PermissionsVM) {
        self.init(
            permissionsVM: permissionsVM,
            container: NSPersistentContainer(name: "Main", managedObjectModel: Self.managedObjectModel),
            appIconController: AppIconController()
        )

        setupAutoUpdate { channel, driver in
            let controller = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: channel, userDriverDelegate: driver
            )
            self.updaterController = controller
            return controller.updater
        }

        // TODO: - Move to MainStorage
        container.loadPersistentStores { _, error in
            if let error = error {
                print("Core Data 'Main' failed to load: \(error.localizedDescription)")
            } else {
                self.undoManager.disableUndoRegistration()
                self.migrateHotKeyGroupsIfNeed()
                self.migrateKeyboardConfigIdentifiersIfNeed()
                self.mainStorage.refresh()
                self.undoManager.enableUndoRegistration()
                self.resetUndoHistory()
            }
        }

        observeLaunchAtLogin { enabled in
            if LaunchAtLogin.isEnabled != enabled {
                LaunchAtLogin.isEnabled = enabled
            }
        }

        undoManager.disableUndoRegistration()
        if preferences.prevInstalledBuildVersion == 0 {
            for filterApp in filterApps(NSWorkspace.shared.runningApplications) {
                addAppCustomization(filterApp)
            }
        }

        cleanRemovedAppCustomizationIfNeed()
        migratePreferncesIfNeed()
        migrateShortcutPreferencesIfNeed()
        undoManager.enableUndoRegistration()
        resetUndoHistory()
    }

    func observeLaunchAtLogin(_ apply: @escaping (Bool) -> Void) {
        $preferences
            .map(\.isLaunchAtLogin)
            .removeDuplicates()
            .sink(receiveValue: apply)
            .store(in: cancelBag)
    }

    func retryAppIconUpdate() {
        appIconIssue = appIconController?.apply(preferences.appIconChoice)
    }

    func binding<Value>(_ path: WritableKeyPath<Preferences, Value>) -> Binding<Value> {
        Binding(
            get: { self.preferences[keyPath: path] },
            set: { value in self.update { $0[keyPath: path] = value } }
        )
    }

    func update(undoable: Bool = true, _ change: (inout Preferences) -> Void) {
        let before = undoable && undoManager.isUndoRegistrationEnabled ? SettingsBackupPreferences(preferences) : nil
        var draft = preferences
        change(&draft)
        let after = before.map { _ in SettingsBackupPreferences(draft) }

        terminalControl.setEnabledTerminals(draft.enabledTerminals.compactMap(Terminal.init(rawValue:)))
        preferences = draft

        guard let before, let after, before != after else { return }
        recordPreferencesUndo(before: before, after: after)
        if undoManager.isUndoing || undoManager.isRedoing,
           before.terminalRules != after.terminalRules || before.enabledTerminals != after.enabledTerminals {
            notifyRuntimeRulesChanged(.terminal)
        }
    }

    func disableEnhancedModeIfUnavailable() {
        guard !permissionsVM.isAccessibilityEnabled, preferences.isEnhancedModeEnabled else { return }
        update(undoable: false) { $0.isEnhancedModeEnabled = false }
    }

    func syncPreviewAppearance(with colorScheme: ColorScheme) {
        let mode: Preferences.AppearanceMode = colorScheme == .dark ? .dark : .light
        guard preferences.isAutoAppearanceMode, preferences.appearanceMode != mode else { return }
        isSyncingPreviewAppearance = true
        defer { isSyncingPreviewAppearance = false }
        update(undoable: false) { $0.appearanceMode = mode }
    }

    func resetUndoHistory() {
        undoManager.removeAllActions()
        pendingContinuousEdit = nil
    }

    func withContinuousEdit(_ id: UUID?, change: () -> Void) {
        continuousEditID = id
        defer { continuousEditID = nil }
        change()
    }

    func endContinuousEdit(_ id: UUID) {
        guard let edit = pendingContinuousEdit, edit.id == id else { return }
        pendingContinuousEdit = nil
        guard edit.before != edit.after else { return }
        if edit.before.effectiveSliderSettings == edit.after.effectiveSliderSettings {
            let current = SettingsBackupPreferences(preferences)
            var original = edit.before
            current.restoreSnapshot(to: &original, replacing: edit.after)
            update(undoable: false) { original.restoreSnapshot(to: &$0, replacing: current) }
            return
        }
        registerPreferencesUndo(before: edit.before, after: edit.after)
    }

    func registerKeyboardShortcutUndo(for name: KeyboardShortcuts.Name, restoring shortcut: KeyboardShortcuts.Shortcut?) {
        let current = KeyboardShortcuts.getShortcut(for: name)
        guard current != shortcut else { return }

        localSettingsDidChange.send()
        undoManager.registerUndo(withTarget: self) { vm in
            KeyboardShortcuts.setShortcut(shortcut, for: name)
            vm.registerKeyboardShortcutUndo(for: name, restoring: current)
        }
    }

    private func recordPreferencesUndo(before: SettingsBackupPreferences, after: SettingsBackupPreferences) {
        if let edit = pendingContinuousEdit {
            if edit.id == continuousEditID {
                pendingContinuousEdit?.append(before: before, after: after)
                return
            }
            endContinuousEdit(edit.id)
        }

        if let continuousEditID {
            pendingContinuousEdit = ContinuousEdit(id: continuousEditID, before: before, after: after)
        } else {
            registerPreferencesUndo(before: before, after: after)
        }
    }

    private func registerPreferencesUndo(before: SettingsBackupPreferences, after: SettingsBackupPreferences) {
        undoManager.registerUndo(withTarget: self) { vm in
            vm.update { draft in
                var target = before
                var replacing = after
                if before.isAutoAppearanceMode != after.isAutoAppearanceMode {
                    replacing.appearanceMode = draft.appearanceMode
                }
                if before.isEnhancedModeEnabled != after.isEnhancedModeEnabled,
                   !vm.permissionsVM.isAccessibilityEnabled {
                    target.isEnhancedModeEnabled = false
                }
                target.restoreSnapshot(to: &draft, replacing: replacing)
            }
        }
    }

    func notifyRuntimeRulesChanged(_ scope: RuntimeRuleChangeNotifier.Scope = .all) {
        runtimeRuleChangeNotifier.notify(scope)
    }

    @discardableResult
    func saveContext(_ callback: (() -> Void)? = nil) -> Bool {
        if let callback = callback {
            callback()
        }

        return save()

        func save() -> Bool {
            do {
                try container.viewContext.save()
                return true
            } catch {
                print("saveAppCustomization error: \(error.localizedDescription)")
                return false
            }
        }
    }
}

private extension SettingsBackupPreferences {
    var effectiveSliderSettings: Self {
        var settings = self
        let size = indicatorSize ?? .medium
        let spacing = indicatorPositionSpacing ?? .s
        settings.indicatorSize = size
        settings.indicatorCustomSize = indicatorCustomSize.map { Preferences.resolvedHeight($0, preset: size) }
        settings.indicatorPositionSpacing = spacing
        settings.indicatorCustomSpacing = indicatorCustomSpacing.map { Preferences.resolvedSpacing($0, preset: spacing) }
        settings.indicatorGlassCornerRoundness = indicatorGlassCornerRoundness.map {
            Preferences.resolvedRoundness($0, for: .iconAndTitle)
        }
        settings.indicatorIconGlassCornerRoundness = indicatorIconGlassCornerRoundness.map {
            Preferences.resolvedRoundness($0, for: .icon)
        }
        settings.indicatorAnimationSpeed = indicatorAnimationSpeed.map(Preferences.clampedIndicatorAnimationSpeed)
        settings.indicatorHideDelay = indicatorHideDelay.map(Preferences.clampedIndicatorHideDelay)
        return settings
    }
}

enum CJKVFixStrategy: String, CaseIterable, Codable, Equatable, Identifiable {
    case previousInputSourceShortcut
    case temporaryInputWindow // Adapted from https://github.com/laishulu/macism
    case directActivation

    var id: String { rawValue }

    static let defaultStrategy: CJKVFixStrategy = .previousInputSourceShortcut

    var name: String {
        switch self {
        case .temporaryInputWindow:
            return "CJKV Fix Method Switching Focus".i18n()
        case .previousInputSourceShortcut:
            return "CJKV Fix Method Shortcut Simulation".i18n()
        case .directActivation:
            return "CJKV Fix Method Direct Activation".i18n()
        }
    }

    var explanation: String {
        switch self {
        case .temporaryInputWindow:
            return "CJKV Fix Method Switching Focus Description".i18n()
        case .previousInputSourceShortcut:
            return "CJKV Fix Method Shortcut Simulation Description".i18n()
        case .directActivation:
            return "CJKV Fix Method Direct Activation Description".i18n()
        }
    }
}

extension PreferencesVM {
    private func watchKeyboardConfigsChange() {
        mainStorage.keyboardConfigs
            .assign(to: &$keyboardConfigs)
    }
}

extension PreferencesVM {
    func setupAutoUpdate(makeUpdater: (UpdateChannelSettings, UpdateUserDriverDelegate) -> SPUUpdater) {
        updateChannel.$status.assign(to: &$updateStatus)
        updateUserDriverDelegate.updateChannel = updateChannel
        updateChannel.isAutomaticRestartEnabled = { [weak self] in
            guard let self else { return false }
            return self.automaticallyRestartsAfterUpdate && self.canAutomaticallyRestartAfterUpdate
        }

        updateChannel.focusForSilentRestart = { [weak self] in self?.focusForSilentRestart() }
        updateChannel.restartCoordinator.hasPendingTerminalReturn = { [weak self] in
            guard let self else { return false }
            return self.terminalControl.hasPendingReturn() || self.hasDeferredTerminalReturn()
        }

        let updater = makeUpdater(updateChannel, updateUserDriverDelegate)
        self.updater = updater

        updater.publisher(for: \.sessionInProgress)
            .filter { !$0 }
            .sink { [weak self] _ in
                self?.isUserInitiatedUpdateSessionInProgress = false
                self?.updateUserDriverDelegate.reset()
            }
            .store(in: cancelBag)

        updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(updater.publisher(for: \.updateCheckInterval))
            .map { UpdateCheckFrequency.from(automaticallyChecks: $0, interval: $1) }
            .removeDuplicates()
            .assign(to: &$updateCheckFrequency)

        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .combineLatest(updater.publisher(for: \.automaticallyChecksForUpdates))
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.objectWillChange.send()
                self?.updateChannel.automaticInstallationChanged(enabled)
            }
            .store(in: cancelBag)

        updater.publisher(for: \.canCheckForUpdates)
            .debounce(for: 0.5, scheduler: DispatchQueue.main)
            .combineLatest(updateChannel.restartCoordinator.canPrioritizeManualCheck)
            .map { $0 || $1 }
            .removeDuplicates()
            .assign(to: &$canChecksForUpdates)
    }

    func consumeSilentUpdateRestart(now: Date = Date(), preserveKeyboard: (SilentUpdateFocus) -> Void = { _ in }) -> Bool {
        updateChannel.consumeSilentUpdateRestart(
            currentBuild: preferences.buildVersion, previousBuild: preferences.prevInstalledBuildVersion,
            now: now, preserveKeyboard: preserveKeyboard
        )
    }

    func checkUpdates() {
        guard let updater else { return }
        guard updater.canCheckForUpdates else {
            updateChannel.restartCoordinator.prioritizeManualCheck(with: updater) { [weak self] in
                self?.checkUpdates()
            }
            return
        }
        updateCheckGeneration += 1
        isUserInitiatedUpdateSessionInProgress = true
        updater.checkForUpdates()
        if !updater.sessionInProgress {
            isUserInitiatedUpdateSessionInProgress = false
        }
    }

    func setUpdateCheckFrequency(_ frequency: UpdateCheckFrequency) {
        let automatic = frequency != .manual
        setUpdateSchedule(automatic: automatic, interval: automatic ? TimeInterval(frequency.rawValue) : nil)
    }

    private func setUpdateSchedule(automatic: Bool, interval: TimeInterval?) {
        guard let updater else { return }
        let previousAutomatic = updater.automaticallyChecksForUpdates
        let previousInterval = updater.updateCheckInterval
        let nextInterval = interval ?? previousInterval
        guard automatic != previousAutomatic || nextInterval != previousInterval else { return }

        if nextInterval != previousInterval {
            updater.updateCheckInterval = nextInterval
        }
        if automatic != updater.automaticallyChecksForUpdates {
            updater.automaticallyChecksForUpdates = automatic
        }
        undoManager.registerUndo(withTarget: self) { vm in
            vm.setUpdateSchedule(automatic: previousAutomatic, interval: previousInterval)
        }
    }
}

enum UpdateCheckFrequency: Int, CaseIterable, Identifiable {
    case manual = 0
    case daily = 86400
    case weekly = 604800
    case monthly = 2592000

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .manual:
            return "Manually".i18n()
        case .daily:
            return "Daily".i18n()
        case .weekly:
            return "Weekly".i18n()
        case .monthly:
            return "Monthly".i18n()
        }
    }

    static func from(automaticallyChecks: Bool, interval: TimeInterval) -> UpdateCheckFrequency {
        guard automaticallyChecks else { return .manual }
        let candidates: [UpdateCheckFrequency] = [.daily, .weekly, .monthly]
        return candidates.min {
            abs(Double($0.rawValue) - interval) < abs(Double($1.rawValue) - interval)
        } ?? .daily
    }
}

extension PreferencesVM {
    func getBrowserURL(_ bundleIdentifier: String?, application: Application?) -> URL? {
        guard preferences.isEnhancedModeEnabled,
              permissionsVM.isAccessibilityEnabled,
              let bundleIdentifier,
              let browser = Browser(rawValue: bundleIdentifier),
              isBrowserEnabled(browser)
        else { return nil }

        guard let application,
              let focusedWindow: UIElement = try? application.attribute(.focusedWindow)
        else { return browser.fallbackTabURL }

        return browser.getCurrentTabURL(
            focusedWindow: focusedWindow,
            focusedElement: try? application.attribute(.focusedUIElement)
        )
    }

    func filterApps(_ apps: [NSRunningApplication]) -> [NSRunningApplication] {
        let isDetectSpotlightLikeApp = preferences.isEnhancedModeEnabled

        return apps.filter { app in
            (isDetectSpotlightLikeApp && NSApplication.isFloatingApp(app.bundleIdentifier))
                || app.activationPolicy == .regular
        }
    }
}

struct Preferences {
    enum AppearanceMode: String, CaseIterable, Codable, Equatable {
        case dark = "Dark"
        case light = "Light"
    }

    private enum Key {
        static let prevInstalledBuildVersion = "prevInstalledBuildVersion"

        static let isLaunchAtLogin = "isLaunchAtLogin"
        static let isShowIconInMenuBar = "isShowIconInMenuBar"
        static let appIconChoice = "appIconChoice"
        static let isEnhancedModeEnabled = "isDetectSpotlightLikeApp"
        static let isCJKVFixEnabled = "isCJKVFixEnabled"
        static let cJKVFixStrategy = "cJKVFixStrategy"

        static let systemWideDefaultKeyboardId = "systemWideDefaultKeyboardId"
        static let isFunctionKeysEnabled = "isFunctionKeysEnabled"

        static let browserAddressDefaultKeyboardId = "browserAddressDefaultKeyboardId"
        static let isActiveWhenLongpressLeftMouse = "isActiveWhenLongpressLeftMouse"
        static let isActiveWhenFocusedElementChanges = "isActiveWhenFocusedElementChanges"
        static let isActiveWhenSwitchApp = "isActiveWhenSwitchApp"
        static let isHideWhenSwitchAppWithForceKeyboard = "isHideWhenSwitchAppWithForceKeyboard"
        static let isActiveWhenSwitchInputSource = "isActiveWhenSwitchInputSource"

        static let isRestorePreviouslyUsedInputSource = "isRestorePreviouslyUsedInputSource"

        static let isEnableURLSwitchForSafari = "isEnableURLSwitchForSafari"
        static let isEnableURLSwitchForSafariTechnologyPreview = "isEnableURLSwitchForSafariTechnologyPreview"
        static let isEnableURLSwitchForChrome = "isEnableURLSwitchForChrome"
        static let isEnableURLSwitchForChromium = "isEnableURLSwitchForChromium"
        static let isEnableURLSwitchForArc = "isEnableURLSwitchForArc"
        static let isEnableURLSwitchForEdge = "isEnableURLSwitchForEdge"
        static let isEnableURLSwitchForBrave = "isEnableURLSwitchForBrave"
        static let isEnableURLSwitchForBraveBeta = "isEnableURLSwitchForBraveBeta"
        static let isEnableURLSwitchForBraveNightly = "isEnableURLSwitchForBraveNightly"
        static let isEnableURLSwitchForVivaldi = "isEnableURLSwitchForVivaldi"
        static let isEnableURLSwitchForOpera = "isEnableURLSwitchForOpera"
        static let isEnableURLSwitchForThorium = "isEnableURLSwitchForThorium"
        static let isEnableURLSwitchForFirefox = "isEnableURLSwitchForFirefox"
        static let isEnableURLSwitchForFirefoxDeveloperEdition = "isEnableURLSwitchForFirefoxDeveloperEdition"
        static let isEnableURLSwitchForFirefoxNightly = "isEnableURLSwitchForFirefoxNightly"
        static let isEnableURLSwitchForZen = "isEnableURLSwitchForZen"
        static let isEnableURLSwitchForDia = "isEnableURLSwitchForDia"
        static let isEnableURLSwitchForHelium = "isEnableURLSwitchForHelium"
        static let isEnableURLSwitchForComet = "isEnableURLSwitchForComet"
        static let isEnableURLSwitchForAside = "isEnableURLSwitchForAside"
        static let isEnableURLSwitchForWhale = "isEnableURLSwitchForWhale"
        static let isEnableURLSwitchForEgoLite = "isEnableURLSwitchForEgoLite"

        static let terminalRules = "terminalRules"
        static let enabledTerminals = "enabledTerminals"

        static let shortcutOwnerIDs = "shortcutOwnerIDs"
        static let shortcutTriggerMode = "shortcutTriggerMode"
        static let singleModifierTrigger = "singleModifierTrigger"
        static let shortcutModeInputSourceMapping = "shortcutModeInputSourceMapping"
        static let shortcutModeGroupMapping = "shortcutModeGroupMapping"
        static let singleModifierTriggerInputSourceMapping = "singleModifierTriggerInputSourceMapping"
        static let singleModifierTriggerGroupMapping = "singleModifierTriggerGroupMapping"
        static let singleModifierInputSourceMapping = "singleModifierInputSourceMapping"
        static let singleModifierGroupMapping = "singleModifierGroupMapping"

        static let functionKeysToggleShortcutMode = "functionKeysToggleShortcutMode"
        static let functionKeysToggleSingleModifierTrigger = "functionKeysToggleSingleModifierTrigger"
        static let functionKeysToggleModifierCombo = "functionKeysToggleModifierCombo"

        static let showCurrentInputSourceShortcutMode = "showCurrentInputSourceShortcutMode"
        static let showCurrentInputSourceSingleModifierTrigger = "showCurrentInputSourceSingleModifierTrigger"
        static let showCurrentInputSourceModifierCombo = "showCurrentInputSourceModifierCombo"

        static let isAutoAppearanceMode = "isAutoAppearanceMode"
        static let appearanceMode = "appearanceMode"
        static let isShowInputSourcesLabel = "isShowInputSourcesLabel"
        static let indicatorBackground = "indicatorBackground"
        static let indicatorForgeground = "indicatorForgeground"

        static let tryToDisplayIndicatorNearCursor = "tryToDisplayIndicatorNearCursor"
        static let isEnableAlwaysOnIndicator = "isEnableAlwaysOnIndicator"
        static let isAlwaysDisplayIndicatorNearMouse = "isAlwaysDisplayIndicatorNearMouse"

        static let indicatorPosition = "indicatorPosition"
        static let indicatorPositionAlignment = "indicatorPositionAlignment"
        static let indicatorPositionSpacing = "indicatorPositionSpacing"
        static let indicatorCustomSpacing = "indicatorCustomSpacing"
        static let indicatorCaretPosition = "indicatorCaretPosition"

        static let indicatorSize = "indicatorSize"
        static let indicatorCustomSize = "indicatorCustomSize"
        static let indicatorOpacity = "indicatorOpacity"
        static let indicatorGlassStyle = "indicatorGlassStyle"
        static let indicatorGlassTint = "indicatorGlassTint"
        static let indicatorGlassCornerRoundness = "indicatorGlassCornerRoundness"
        static let indicatorIconGlassCornerRoundness = "indicatorIconGlassCornerRoundness"
        static let isIndicatorAlwaysActiveGlass = "isIndicatorAlwaysActiveGlass"
        static let indicatorAnimationStyle = "indicatorAnimationStyle"
        static let indicatorAnimationSpeed = "indicatorAnimationSpeed"
        static let indicatorHideDelay = "indicatorHideDelay"
        static let indicatorCapsLockGlassStyle = "indicatorCapsLockGlassStyle"
        static let isShowCapsLockStatus = "isShowCapsLockStatus"
        static let isKeepCapsLockIndicatorVisible = "isKeepCapsLockIndicatorVisible"
        static let indicatorInfo = "indicatorInfo"
    }

    init() {}

    @UserDefault(Preferences.Key.prevInstalledBuildVersion)
    var prevInstalledBuildVersion = 0

    // MARK: - General

    @UserDefault(Preferences.Key.isLaunchAtLogin)
    var isLaunchAtLogin = LaunchAtLogin.isEnabled

    @UserDefault(Preferences.Key.isShowIconInMenuBar)
    var isShowIconInMenuBar = true

    @UserDefault(Preferences.Key.appIconChoice)
    private var appIconRaw = AppIconChoice.original.rawValue

    var appIconChoice: AppIconChoice {
        get { AppIconChoice(rawValue: appIconRaw) ?? .original }
        set { appIconRaw = newValue.rawValue }
    }

    @UserDefault(Preferences.Key.isEnhancedModeEnabled)
    var isEnhancedModeEnabled = false

    @UserDefault(Preferences.Key.isCJKVFixEnabled)
    var isCJKVFixEnabled = false

    @UserDefault(Preferences.Key.cJKVFixStrategy)
    private var cJKVFixStrategyRaw = CJKVFixStrategy.defaultStrategy.rawValue

    var cJKVFixStrategy: CJKVFixStrategy {
        get {
            return CJKVFixStrategy(rawValue: cJKVFixStrategyRaw) ?? CJKVFixStrategy.defaultStrategy
        }

        set {
            cJKVFixStrategyRaw = newValue.rawValue
        }
    }

    // MARK: - Triggers

    @UserDefault(Preferences.Key.isActiveWhenLongpressLeftMouse)
    var isActiveWhenLongpressLeftMouse = true

    @UserDefault(Preferences.Key.isActiveWhenSwitchApp)
    var isActiveWhenSwitchApp = true

    @UserDefault(Preferences.Key.isHideWhenSwitchAppWithForceKeyboard)
    var isHideWhenSwitchAppWithForceKeyboard = false

    @UserDefault(Preferences.Key.isActiveWhenSwitchInputSource)
    var isActiveWhenSwitchInputSource = true

    @UserDefault(Preferences.Key.isActiveWhenFocusedElementChanges)
    var isActiveWhenFocusedElementChanges = true

    // MARK: - Input Source

    @UserDefault(Preferences.Key.isRestorePreviouslyUsedInputSource)
    var isRestorePreviouslyUsedInputSource = false

    @UserDefault(Preferences.Key.isFunctionKeysEnabled)
    var isFunctionKeysEnabled = FKeyMode.defaultIsFunctionKeysEnabled()

    var functionKeyMode: FKeyMode {
        get { FKeyMode(isFunctionKeysEnabled: isFunctionKeysEnabled) }
        set { isFunctionKeysEnabled = newValue.isFunctionKeysEnabled }
    }

    // MARK: - Shortcuts

    @CodableUserDefault(Preferences.Key.shortcutOwnerIDs)
    var shortcutOwnerIDs = Set<String>()

    @CodableUserDefault(Preferences.Key.shortcutTriggerMode)
    var shortcutTriggerMode = ShortcutTriggerMode.keyboardShortcut

    @CodableUserDefault(Preferences.Key.singleModifierTrigger)
    var singleModifierTrigger = SingleModifierTrigger.singlePress

    @CodableUserDefault(Preferences.Key.shortcutModeInputSourceMapping)
    var shortcutModeInputSourceMapping = [String: ShortcutTriggerMode]()

    @CodableUserDefault(Preferences.Key.shortcutModeGroupMapping)
    var shortcutModeGroupMapping = [String: ShortcutTriggerMode]()

    @CodableUserDefault(Preferences.Key.singleModifierTriggerInputSourceMapping)
    var singleModifierTriggerInputSourceMapping = [String: SingleModifierTrigger]()

    @CodableUserDefault(Preferences.Key.singleModifierTriggerGroupMapping)
    var singleModifierTriggerGroupMapping = [String: SingleModifierTrigger]()

    @CodableUserDefault(Preferences.Key.singleModifierInputSourceMapping)
    var singleModifierInputSourceMapping = [String: ModifierCombo]()

    @CodableUserDefault(Preferences.Key.singleModifierGroupMapping)
    var singleModifierGroupMapping = [String: ModifierCombo]()

    // MARK: - Function Keys Toggle Shortcut

    @CodableUserDefault(Preferences.Key.functionKeysToggleShortcutMode)
    var functionKeysToggleShortcutMode = ShortcutTriggerMode.keyboardShortcut

    @CodableUserDefault(Preferences.Key.functionKeysToggleSingleModifierTrigger)
    var functionKeysToggleSingleModifierTrigger = SingleModifierTrigger.singlePress

    @CodableUserDefault(Preferences.Key.functionKeysToggleModifierCombo)
    var functionKeysToggleModifierCombo = ModifierCombo(keys: [])

    @CodableUserDefault(Preferences.Key.showCurrentInputSourceShortcutMode)
    var showCurrentInputSourceShortcutMode = ShortcutTriggerMode.keyboardShortcut

    @CodableUserDefault(Preferences.Key.showCurrentInputSourceSingleModifierTrigger)
    var showCurrentInputSourceSingleModifierTrigger = SingleModifierTrigger.singlePress

    @CodableUserDefault(Preferences.Key.showCurrentInputSourceModifierCombo)
    var showCurrentInputSourceModifierCombo = ModifierCombo(keys: [])

    // MARK: - App Rules

    @UserDefault(Preferences.Key.systemWideDefaultKeyboardId)
    var systemWideDefaultKeyboardId = ""

    // MARK: - Browser Rules

    @UserDefault(Preferences.Key.browserAddressDefaultKeyboardId)
    var browserAddressDefaultKeyboardId = ""

    @UserDefault(Preferences.Key.isEnableURLSwitchForSafari)
    var isEnableURLSwitchForSafari = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForSafariTechnologyPreview)
    var isEnableURLSwitchForSafariTechnologyPreview = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForChrome)
    var isEnableURLSwitchForChrome = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForChromium)
    var isEnableURLSwitchForChromium = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForArc)
    var isEnableURLSwitchForArc = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForEdge)
    var isEnableURLSwitchForEdge = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForBrave)
    var isEnableURLSwitchForBrave = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForBraveBeta)
    var isEnableURLSwitchForBraveBeta = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForBraveNightly)
    var isEnableURLSwitchForBraveNightly = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForVivaldi)
    var isEnableURLSwitchForVivaldi = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForOpera)
    var isEnableURLSwitchForOpera = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForThorium)
    var isEnableURLSwitchForThorium = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForFirefox)
    var isEnableURLSwitchForFirefox = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForFirefoxDeveloperEdition)
    var isEnableURLSwitchForFirefoxDeveloperEdition = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForFirefoxNightly)
    var isEnableURLSwitchForFirefoxNightly = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForZen)
    var isEnableURLSwitchForZen = false
    
    @UserDefault(Preferences.Key.isEnableURLSwitchForDia)
    var isEnableURLSwitchForDia = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForHelium)
    var isEnableURLSwitchForHelium = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForComet)
    var isEnableURLSwitchForComet = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForAside)
    var isEnableURLSwitchForAside = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForWhale)
    var isEnableURLSwitchForWhale = false

    @UserDefault(Preferences.Key.isEnableURLSwitchForEgoLite)
    var isEnableURLSwitchForEgoLite = false

    // MARK: - Terminal Rules

    @CodableUserDefault(Preferences.Key.terminalRules)
    var terminalRules = [TerminalRule]()

    /// Bundle identifiers of the terminals Terminal Rules apply to.
    @UserDefault(Preferences.Key.enabledTerminals)
    var enabledTerminals = [String]()

    // MARK: - Appearance

    @available(*, deprecated, message: "Use indicatorInfo instead")
    @UserDefault(Preferences.Key.isShowInputSourcesLabel)
    var isShowInputSourcesLabel = true

    @UserDefault(Preferences.Key.isShowCapsLockStatus)
    var isShowCapsLockStatus = true

    @UserDefault(Preferences.Key.isKeepCapsLockIndicatorVisible)
    var isKeepCapsLockIndicatorVisible = false

    @CodableUserDefault(Preferences.Key.indicatorInfo)
    var indicatorInfo = IndicatorInfo.iconAndTitle

    @CodableUserDefault(Preferences.Key.indicatorSize)
    var indicatorSize = IndicatorSize.medium

    @UserDefault(Preferences.Key.indicatorCustomSize)
    var indicatorCustomSize: Double = 0

    @UserDefault(Preferences.Key.indicatorOpacity)
    var indicatorOpacity: Double = 1.0

    @CodableUserDefault(Preferences.Key.indicatorGlassStyle)
    var indicatorGlassStyle = IndicatorGlassStyle.clear

    @UserDefault(Preferences.Key.indicatorGlassTint)
    var indicatorGlassTint: Double = 0.5

    @UserDefault(Preferences.Key.indicatorGlassCornerRoundness)
    var indicatorGlassCornerRoundness: Double = 0.5

    @UserDefault(Preferences.Key.indicatorIconGlassCornerRoundness)
    var indicatorIconGlassCornerRoundness: Double = 1.0

    @UserDefault(Preferences.Key.isIndicatorAlwaysActiveGlass)
    var isIndicatorAlwaysActiveGlass = true

    @CodableUserDefault(Preferences.Key.indicatorAnimationStyle)
    var indicatorAnimationStyle = IndicatorAnimationStyle.pop

    static let defaultIndicatorAnimationSpeed: Double = 1.0
    static let indicatorAnimationSpeedRange: ClosedRange<Double> = 0.5 ... 2.0

    @UserDefault(Preferences.Key.indicatorAnimationSpeed)
    var indicatorAnimationSpeed: Double = 1.0

    static let defaultIndicatorHideDelay: Double = 1.0
    static let indicatorHideDelayRange: ClosedRange<Double> = 0.5 ... 3.0

    @UserDefault(Preferences.Key.indicatorHideDelay)
    var indicatorHideDelay: Double = 1.0

    @CodableUserDefault(Preferences.Key.indicatorCapsLockGlassStyle)
    var indicatorCapsLockGlassStyle = IndicatorCapsLockGlassStyle.connected

    @UserDefault(Preferences.Key.isAutoAppearanceMode)
    var isAutoAppearanceMode = true

    @CodableUserDefault(Preferences.Key.appearanceMode)
    var appearanceMode = AppearanceMode.dark

    @CodableUserDefault(Preferences.Key.indicatorBackground)
    var indicatorBackground = IndicatorColor.background

    @CodableUserDefault(Preferences.Key.indicatorForgeground)
    var indicatorForgeground = IndicatorColor.forgeground

    @UserDefault(Preferences.Key.tryToDisplayIndicatorNearCursor)
    var tryToDisplayIndicatorNearCursor = true

    @UserDefault(Preferences.Key.isEnableAlwaysOnIndicator)
    var isEnableAlwaysOnIndicator = false

    @UserDefault(Preferences.Key.isAlwaysDisplayIndicatorNearMouse)
    var isAlwaysDisplayIndicatorNearMouse = false

    @CodableUserDefault(Preferences.Key.indicatorPosition)
    var indicatorPosition = IndicatorPosition.nearMouse

    @CodableUserDefault(Preferences.Key.indicatorPositionAlignment)
    var indicatorPositionAlignment = IndicatorPosition.Alignment.bottomRight

    @CodableUserDefault(Preferences.Key.indicatorPositionSpacing)
    var indicatorPositionSpacing = IndicatorPosition.Spacing.s

    @UserDefault(Preferences.Key.indicatorCustomSpacing)
    var indicatorCustomSpacing: Double = -1

    @CodableUserDefault(Preferences.Key.indicatorCaretPosition)
    var indicatorCaretPosition = IndicatorPosition.CaretPosition.above

    fileprivate static func resolvedHeight(_ customSize: Double, preset: IndicatorSize) -> Double {
        customSize > 0 ? customSize : preset.baseHeight
    }

    var effectiveIndicatorSizeHeight: Double {
        Self.resolvedHeight(indicatorCustomSize, preset: indicatorSize ?? .medium)
    }

    fileprivate static func resolvedSpacing(_ customSpacing: Double, preset: IndicatorPosition.Spacing) -> Double {
        customSpacing >= 0 ? customSpacing : preset.ratio
    }

    var effectiveIndicatorSpacingRatio: Double {
        Self.resolvedSpacing(indicatorCustomSpacing, preset: indicatorPositionSpacing ?? .s)
    }

    static func clampedIndicatorAnimationSpeed(_ value: Double) -> Double {
        guard value.isFinite else { return defaultIndicatorAnimationSpeed }
        return min(max(value, indicatorAnimationSpeedRange.lowerBound), indicatorAnimationSpeedRange.upperBound)
    }

    var effectiveIndicatorAnimationSpeed: Double {
        Self.clampedIndicatorAnimationSpeed(indicatorAnimationSpeed)
    }

    static func clampedIndicatorHideDelay(_ value: Double) -> Double {
        guard value.isFinite else { return defaultIndicatorHideDelay }
        return min(max(value, indicatorHideDelayRange.lowerBound), indicatorHideDelayRange.upperBound)
    }

    var effectiveIndicatorHideDelay: Double {
        Self.clampedIndicatorHideDelay(indicatorHideDelay)
    }

    fileprivate static func resolvedRoundness(_ roundness: Double, for kind: IndicatorKind) -> Double {
        roundness >= 0 ? roundness : (kind == .icon ? 1.0 : 0.5)
    }

    func effectiveIndicatorGlassCornerRoundness(for kind: IndicatorKind) -> Double {
        let roundness = kind == .icon ? indicatorIconGlassCornerRoundness : indicatorGlassCornerRoundness
        return Self.resolvedRoundness(roundness, for: kind)
    }

    var effectiveIndicatorGlassCornerRoundness: Double {
        effectiveIndicatorGlassCornerRoundness(for: indicatorKind)
    }
}

extension Preferences {
    var shortVersion: String {
        Bundle.main.shortVersion
    }

    var buildVersion: Int {
        Bundle.main.buildVersion
    }

    var isActiveWhenFocusedElementChangesEnabled: Bool {
        return isEnhancedModeEnabled && isActiveWhenFocusedElementChanges
    }

    var isAlwaysOnIndicatorEnabled: Bool {
        return isEnhancedModeEnabled && isEnableAlwaysOnIndicator
    }

    /// The option is a sub-setting of "Follow Mouse", so it only takes effect
    /// while that position mode is selected.
    var isAlwaysDisplayIndicatorNearMouseEnabled: Bool {
        return isAlwaysDisplayIndicatorNearMouse && (indicatorPosition ?? .nearMouse) == .nearMouse
    }

    var indicatorKind: IndicatorKind {
        guard let indicatorInfo = indicatorInfo else { return .iconAndTitle }

        switch indicatorInfo {
        case .iconAndTitle:
            return .iconAndTitle
        case .iconOnly:
            return .icon
        case .titleOnly:
            return .title
        }
    }

    var indicatorBackgroundColor: Color {
        get {
            switch appearanceMode {
            case .dark?:
                return indicatorBackground?.dark ?? IndicatorColor.background.dark
            default:
                return indicatorBackground?.light ?? IndicatorColor.background.light
            }
        }

        set {
            guard let appearanceMode = appearanceMode,
                  let indicatorBackground = indicatorBackground
            else { return }

            switch appearanceMode {
            case .dark:
                self.indicatorBackground = IndicatorColor(
                    light: indicatorBackground.light,
                    dark: newValue
                )
            case .light:
                self.indicatorBackground = IndicatorColor(
                    light: newValue,
                    dark: indicatorBackground.dark
                )
            }
        }
    }

    var indicatorForgegroundColor: Color {
        get {
            switch appearanceMode {
            case .dark?:
                return indicatorForgeground?.dark ?? IndicatorColor.forgeground.dark
            default:
                return indicatorForgeground?.light ?? IndicatorColor.forgeground.light
            }
        }

        set {
            guard let appearanceMode = appearanceMode,
                  let indicatorForgeground = indicatorForgeground
            else { return }

            switch appearanceMode {
            case .dark:
                self.indicatorForgeground = IndicatorColor(
                    light: indicatorForgeground.light,
                    dark: newValue
                )
            case .light:
                self.indicatorForgeground = IndicatorColor(
                    light: newValue,
                    dark: indicatorForgeground.dark
                )
            }
        }
    }
}

extension Preferences {
    mutating func migrateCJKVFixStrategyIfNeed() {
        guard isCJKVFixEnabled,
              !Self.hasPersistentValue(forKey: Key.cJKVFixStrategy)
        else { return }

        cJKVFixStrategy = CJKVFixStrategy.defaultStrategy
    }

    private static func hasPersistentValue(forKey key: String) -> Bool {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: bundleIdentifier)
        else { return false }

        return domain[key] != nil
    }
}

extension PreferencesVM {
    var systemWideDefaultKeyboard: InputSource? {
        return InputSource.resolvePersistedIdentifier(preferences.systemWideDefaultKeyboardId)
    }

    var browserAddressDefaultKeyboard: InputSource? {
        return InputSource.resolvePersistedIdentifier(preferences.browserAddressDefaultKeyboardId)
    }
}

extension PreferencesVM {
    func functionKeyMode(for appKind: AppKind) -> FKeyMode {
        if let browserMode = appKind.getBrowserInfo()?.rule?.functionKeyMode {
            return browserMode
        }

        if let terminalMode = appKind.getTerminalInfo()?.rule?.functionKeyMode {
            return terminalMode
        }

        if let appMode = getActiveAppCustomization(app: appKind.getApp())?.functionKeyMode {
            return appMode
        }

        return preferences.functionKeyMode
    }
}

extension PreferencesVM {
    func activeCJKVFixStrategy(for app: NSRunningApplication? = nil) -> CJKVFixStrategy? {
        // Sparkle requests termination asynchronously. A terminal command
        // in that interval must select its target without a delayed return.
        if isInstallingSilently { return nil }
        guard preferences.isEnhancedModeEnabled,
              preferences.isCJKVFixEnabled
        else { return nil }

        let strategy = preferences.cJKVFixStrategy

        // The window's activation would take key focus from a panel, and a
        // terminal's panel hides on losing it.
        if strategy == .temporaryInputWindow,
           NSApplication.isFloatingApp(app?.bundleIdentifier) || (app != nil && app == terminalPanel)
        {
            return nil
        }

        return strategy
    }

    func isAbleToQueryLocation(_ app: NSRunningApplication) -> Bool {
        if app.bundleIdentifier == "com.tencent.WeWorkMac" {
            return false
        } else {
            return true
        }
    }

    func needDetectFocusedFieldChanges(app: NSRunningApplication) -> Bool {
        if preferences.isActiveWhenFocusedElementChangesEnabled,
           isAbleToQueryLocation(app)
        {
            return true
        } else {
            return false
        }
    }

    func isHideIndicator(_ appKind: AppKind) -> Bool {
        if let browserRule = appKind.getBrowserInfo()?.rule,
           browserRule.hideIndicator
        {
            return true
        }

        if let terminalRule = appKind.getTerminalInfo()?.rule,
           terminalRule.hideIndicator
        {
            return true
        }

        return getActiveAppCustomization(app: appKind.getApp())?.hideIndicator == true
    }

    func needDisplayEnhancedModePrompt(bundleIdentifier: String?) -> Bool {
        NSApplication.isFloatingApp(bundleIdentifier) && !preferences.isEnhancedModeEnabled
    }
}

enum UpdateStatus: Equatable {
    case unchecked
    case checking
    case upToDate
    case available(String)
    case pendingInstall
    case pendingBeta
}

@MainActor
final class AutomaticUpdateRestartCoordinator {
    struct Update: Equatable {
        let build: Int
        let isBeta: Bool
    }

    private enum Request {
        case install(Update)
        case cancel
    }

    nonisolated static let defaultMinimumIdleDuration: TimeInterval = 5
    nonisolated static let defaultPollInterval: TimeInterval = 2
    private nonisolated static let anyInputEventType = CGEventType(rawValue: ~0)!

    private let minimumIdleDuration: TimeInterval
    private let pollInterval: TimeInterval
    private let now: () -> Date
    private let secondsSinceLastInput: () -> TimeInterval
    private let canRestartNow: @MainActor () -> Bool
    private let isAutoRestartEnabled: @MainActor (Update) -> Bool
    private let onWillTriggerSilentRestart: @MainActor (Int, Date) -> Void

    @Published private var request: Request?

    var canPrioritizeManualCheck: AnyPublisher<Bool, Never> {
        $request.map { request in
            if case .install? = request { return true }
            return false
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    var hasPendingTerminalReturn: () -> Bool = { false }
    private var pendingInstallHandler: (() -> Void)?
    private var pendingManualCheck: AnyCancellable?
    private var pollTimer: Timer?

    var hasPendingInstall: Bool {
        pendingInstallHandler != nil
    }

    init(
        minimumIdleDuration: TimeInterval = AutomaticUpdateRestartCoordinator.defaultMinimumIdleDuration,
        pollInterval: TimeInterval = AutomaticUpdateRestartCoordinator.defaultPollInterval,
        now: @escaping () -> Date = Date.init,
        secondsSinceLastInput: @escaping () -> TimeInterval = {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: AutomaticUpdateRestartCoordinator.anyInputEventType)
        },
        canRestartNow: @escaping @MainActor () -> Bool = {
            AutomaticUpdateRestartCoordinator.defaultCanRestartNow(activationPolicy: NSApp.activationPolicy())
        },
        isAutoRestartEnabled: @escaping @MainActor (Update) -> Bool,
        onWillTriggerSilentRestart: @escaping @MainActor (Int, Date) -> Void
    ) {
        self.minimumIdleDuration = minimumIdleDuration
        self.pollInterval = pollInterval
        self.now = now
        self.secondsSinceLastInput = secondsSinceLastInput
        self.canRestartNow = canRestartNow
        self.isAutoRestartEnabled = isAutoRestartEnabled
        self.onWillTriggerSilentRestart = onWillTriggerSilentRestart
    }

    deinit {
        pollTimer?.invalidate()
    }

    static func defaultCanRestartNow(activationPolicy: NSApplication.ActivationPolicy) -> Bool {
        // Opening Settings switches the app to .regular until windowWillClose.
        // Hiding it with Command-H can leave an unsent feedback sheet open.
        guard activationPolicy != .regular else { return false }
        let preferencesOpen = NSApp.windows.contains {
            $0.windowController is PreferencesWindowController && ($0.isVisible || $0.attachedSheet != nil)
        }
        return !preferencesOpen
            && NSApp.modalWindow == nil
            && !CaretHelperManager.shared.isBusy
            && !CaretPalette.shared.isSuspended
            && !InputSourceSwitcher.isLayoutChangeInProgress
            && !InputSourceSwitcher.isTemporaryInputWindowInProgress
            && !InputSourceSwitcher.isHandlingTemporaryInputWindowActivation
    }

    func scheduleInstall(_ update: Update, handler: () -> Void) -> Bool {
        guard request == nil, isAutoRestartEnabled(update) else { return false }
        request = .install(update)
        handler()
        return true
    }

    private var isReady: Bool {
        canRestartNow() && secondsSinceLastInput() >= minimumIdleDuration && !hasPendingTerminalReturn()
    }

    // The initial Sparkle handler dispatches asynchronously. Wait for idle here,
    // where the continuation resumes installation synchronously on the main thread.
    func shouldPostponeRelaunch(for update: Update?, until handler: @escaping () -> Void) -> Bool {
        guard case let .install(requested) = request, requested == update, !isReady else { return false }
        pendingInstallHandler = handler
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.attemptInstallIfReady()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        return true
    }

    func attemptInstallIfReady() {
        guard case let .install(update) = request, hasPendingInstall else { return }
        guard isAutoRestartEnabled(update) else {
            cancel()
            return
        }

        guard isReady else { return }
        resumeSparkle()
    }

    func cancel(onlyBeta: Bool = false) {
        guard case let .install(update) = request, !onlyBeta || update.isBeta else { return }
        request = .cancel
        resumeSparkle()
    }

    func prioritizeManualCheck(with updater: SPUUpdater, check: @escaping () -> Void) {
        guard request != nil, pendingManualCheck == nil else { return }

        // Sparkle restores readiness before scheduling its next cycle. A critical
        // update can start another cycle without sending didFinishUpdateCycle.
        pendingManualCheck = updater.publisher(for: \.canCheckForUpdates, options: [.new])
            .first(where: { $0 })
            .sink { [weak self] _ in
                self?.pendingManualCheck = nil
                check()
            }
        cancel()
    }

    // Sparkle 2.10 checks updaterShouldRelaunchApplication again when we resume,
    // so even cancellation must release the postponed installation.
    private func resumeSparkle() {
        let handler = pendingInstallHandler
        stopWaiting()
        handler?()
    }

    func shouldRelaunchApplication() -> Bool {
        guard let request else { return true } // Manual install.
        guard case let .install(update) = request, isAutoRestartEnabled(update) else {
            reset()
            return false
        }
        return true
    }

    func willInstall(_ update: Update?) {
        guard case let .install(requested) = request, !hasPendingInstall else { return }
        reset()
        guard requested == update else { return }
        onWillTriggerSilentRestart(requested.build, now())
    }

    func reset() {
        request = nil
        stopWaiting()
    }

    private func stopWaiting() {
        pollTimer?.invalidate()
        pollTimer = nil
        pendingInstallHandler = nil
    }
}

@MainActor
final class UpdateChannelSettings: NSObject, SPUUpdaterDelegate {
    static let preferenceKey = "receivesBetaUpdates"
    static let autoRestartPreferenceKey = "automaticallyRestartsAfterUpdate"
    static let silentRestartKey = "silentUpdateRestart"
    static let silentRestartValidityWindow: TimeInterval = 10 * 60
    static let silentRestartFutureClockSkewTolerance: TimeInterval = 60

    private struct StagedUpdate {
        let version: String
        let isBeta: Bool
        let automatic: Bool
        var inCurrentCycle = true
    }

    private let defaults: UserDefaults
    @Published private(set) var status: UpdateStatus = .unchecked
    private var checkStatus: UpdateStatus = .unchecked {
        didSet { refreshStatus() }
    }
    private var isAutomaticDownload = false
    private var automaticInstallationEnabled = false
    private var stagedUpdate: StagedUpdate?
    var isAutomaticRestartEnabled: (() -> Bool)?
    var focusForSilentRestart: () -> SilentUpdateFocus? = { nil }
    private(set) lazy var restartCoordinator = AutomaticUpdateRestartCoordinator(
        isAutoRestartEnabled: { [weak self] update in
            guard let self, !update.isBeta || self.receivesBetaUpdates else { return false }
            return self.isAutomaticRestartEnabled?() ?? self.automaticallyRestartsAfterUpdate
        },
        onWillTriggerSilentRestart: { [weak self] build, now in
            self?.markSilentUpdateRestart(build: build, now: now)
        }
    )

    init(defaults: UserDefaults = .standard, isBetaBuild: Bool = Bundle.main.isBetaBuild) {
        self.defaults = defaults
        super.init()
        if defaults.object(forKey: Self.preferenceKey) == nil {
            defaults.set(isBetaBuild, forKey: Self.preferenceKey)
        }
    }

    var receivesBetaUpdates: Bool {
        get { defaults.bool(forKey: Self.preferenceKey) }
        set {
            guard newValue != receivesBetaUpdates else { return }
            defaults.set(newValue, forKey: Self.preferenceKey)
            checkStatus = .unchecked
            if !newValue {
                restartCoordinator.cancel(onlyBeta: true)
            }
        }
    }

    var automaticallyRestartsAfterUpdate: Bool {
        get { defaults.bool(forKey: Self.autoRestartPreferenceKey) }
        set {
            defaults.set(newValue, forKey: Self.autoRestartPreferenceKey)
            if !newValue {
                restartCoordinator.cancel()
            }
        }
    }

    var feedURL: String {
        "https://inputsource.pro/\(receivesBetaUpdates ? "beta" : "stable")/appcast.xml"
    }

    private(set) var isInstallingSilently = false

    func markSilentUpdateRestart(build: Int, now: Date = Date()) {
        isInstallingSilently = true
        var marker: [String: Any] = ["build": build, "date": now]
        if let focus = focusForSilentRestart() {
            marker["pid"] = focus.pid
            marker["context"] = focus.context
        }
        defaults.set(marker, forKey: Self.silentRestartKey)
    }

    func clearSilentUpdateRestart() {
        isInstallingSilently = false
        defaults.removeObject(forKey: Self.silentRestartKey)
    }

    @discardableResult
    func consumeSilentUpdateRestart(
        currentBuild: Int, previousBuild: Int = 0, now: Date = Date(),
        preserveKeyboard: (SilentUpdateFocus) -> Void = { _ in }
    ) -> Bool {
        guard let marker = defaults.dictionary(forKey: Self.silentRestartKey) else { return false }
        clearSilentUpdateRestart()
        guard marker["build"] as? Int == currentBuild, let date = marker["date"] as? Date else { return false }
        let age = now.timeIntervalSince(date)
        guard age >= -Self.silentRestartFutureClockSkewTolerance, age <= Self.silentRestartValidityWindow else { return false }
        if previousBuild > 0, currentBuild > previousBuild,
           let pid = marker["pid"] as? pid_t, pid > 0, let context = marker["context"] as? String {
            preserveKeyboard(SilentUpdateFocus(pid: pid, context: context))
        }
        return true
    }

    func automaticInstallationChanged(_ enabled: Bool) {
        automaticInstallationEnabled = enabled
        refreshStatus()
        if !enabled {
            restartCoordinator.cancel()
        }
    }

    private func refreshStatus() {
        if stagedUpdate?.isBeta == true && !receivesBetaUpdates {
            status = .pendingBeta
        } else if stagedUpdate?.automatic == true && !automaticInstallationEnabled {
            status = .pendingInstall
        } else {
            status = checkStatus
        }
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        feedURL
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        // A failed installer probe sends Sparkle back to the feed. Only a cycle
        // that stages or resumes the installer can report its failure.
        stagedUpdate?.inCurrentCycle = false
        isAutomaticDownload = updateCheck == .updatesInBackground && updater.automaticallyDownloadsUpdates
        // Sparkle 2.10 can schedule an immediate check when the feed URL changes,
        // even if the user just turned off automatic checks.
        if updateCheck == .updatesInBackground && !updater.automaticallyChecksForUpdates {
            throw CocoaError(.userCancelled, userInfo: [NSLocalizedDescriptionKey: "Automatic update checks are disabled."])
        }
        checkStatus = .checking
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        guard checkStatus == .checking else { return }
        checkStatus = isBetaUpdate(item) && !receivesBetaUpdates ? .unchecked : .available(item.displayVersionString)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        guard checkStatus == .checking else { return }
        let code = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? Int32
        switch code.flatMap(SPUNoUpdateFoundReason.init(rawValue:)) {
        case .onLatestVersion, .onNewerThanLatestVersion:
            checkStatus = .upToDate
        default:
            checkStatus = .unchecked
        }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        if checkStatus == .checking {
            checkStatus = .unchecked
        }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        // Sparkle chooses its driver before loading the feed. Resumed installs
        // skip this callback. Exclude offers that require user interaction.
        guard updateCheck == .updatesInBackground, isAutomaticDownload,
              !item.isInformationOnlyUpdate, !item.isMajorUpgrade, item.signingValidationStatus != .failed
        else { return }

        guard updater.automaticallyChecksForUpdates, updater.automaticallyDownloadsUpdates,
              !isBetaUpdate(item) || receivesBetaUpdates
        else {
            throw CocoaError(.userCancelled, userInfo: [NSLocalizedDescriptionKey: "Automatic download is no longer enabled for this update."])
        }
    }

    private func isBetaUpdate(_ item: SUAppcastItem) -> Bool {
        // Our beta feed can also serve stable builds. release.py labels beta items "Beta".
        item.displayVersionString == "Beta" || item.channel == "beta"
    }

    private func clearStagedUpdate() {
        guard stagedUpdate != nil else { return }
        stagedUpdate = nil
        checkStatus = .unchecked
    }

    fileprivate func trackUpdateStage(
        _ stage: SPUUserUpdateStage,
        for item: SUAppcastItem,
        choice: SPUUserUpdateChoice? = nil
    ) {
        guard stage == .installing else { return }
        if choice == .skip {
            clearStagedUpdate()
            return
        }
        // Preserve the original installer's origin when Sparkle resumes it.
        let isBeta = isBetaUpdate(item)
        if stagedUpdate?.version == item.versionString, stagedUpdate?.isBeta == isBeta {
            stagedUpdate?.inCurrentCycle = true
        } else {
            stagedUpdate = StagedUpdate(version: item.versionString, isBeta: isBeta, automatic: false)
            refreshStatus()
        }
    }

    func updater(
        _: SPUUpdater,
        userDidMake choice: SPUUserUpdateChoice,
        forUpdate item: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        // A background check can present a download that still needs authorization.
        // Only the interactive driver asks the user to install it.
        isAutomaticDownload = false
        trackUpdateStage(state.stage, for: item, choice: choice)
    }

    private func automaticUpdate(from item: SUAppcastItem) -> AutomaticUpdateRestartCoordinator.Update? {
        guard let build = Int(item.versionString), build > Bundle.main.buildVersion else { return nil }
        return .init(build: build, isBeta: isBetaUpdate(item))
    }

    private func stageUpdate(_ item: SUAppcastItem, automatic: Bool, updater: SPUUpdater) {
        stagedUpdate = StagedUpdate(version: item.versionString, isBeta: isBetaUpdate(item), automatic: automatic)
        automaticInstallationChanged(updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates)
    }

    func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        // Sparkle 2.10 reports installer launch here. Quitting during preparation
        // can install the update before willInstallUpdateOnQuit is called.
        stageUpdate(item, automatic: isAutomaticDownload, updater: updater)
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        // Sparkle installs on quit even when we decline an immediate restart.
        stageUpdate(item, automatic: true, updater: updater)
        guard automaticallyRestartsAfterUpdate,
              automaticInstallationEnabled,
              let update = automaticUpdate(from: item)
        else {
            return false
        }

        return restartCoordinator.scheduleInstall(update, handler: immediateInstallHandler)
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        restartCoordinator.shouldRelaunchApplication()
    }

    func updater(
        _: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        restartCoordinator.shouldPostponeRelaunch(for: automaticUpdate(from: item), until: installHandler)
    }

    func updater(_: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        restartCoordinator.willInstall(automaticUpdate(from: item))
    }

    func updater(
        _: SPUUpdater,
        didFinishUpdateCycleFor _: SPUUpdateCheck,
        error: Error?
    ) {
        isAutomaticDownload = false
        restartCoordinator.reset()
        if error != nil {
            if stagedUpdate?.inCurrentCycle == true {
                clearStagedUpdate()
            }
            clearSilentUpdateRestart()
        }
        stagedUpdate?.inCurrentCycle = false
    }
}

@MainActor
final class UpdateUserDriverDelegate: NSObject, @MainActor SPUStandardUserDriverDelegate {
    weak var updateChannel: UpdateChannelSettings?
    var onUpdatePresentationStateChanged: ((Bool) -> Void)?

    private var isPresentingUpdate = false
    private var isPresentingModalAlert = false

    var isPresentingUpdateUI: Bool {
        isPresentingUpdate || isPresentingModalAlert
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate item: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        updateChannel?.trackUpdateStage(state.stage, for: item)
        handleShowingUpdatePresentation(handleShowingUpdate)
    }

    func standardUserDriverWillShowModalAlert() {
        setPresentingModalAlert(true)
    }

    func standardUserDriverDidShowModalAlert() {
        setPresentingModalAlert(false)
    }

    func standardUserDriverWillFinishUpdateSession() {
        reset()
    }

    func handleShowingUpdatePresentation(_ handleShowingUpdate: Bool) {
        guard handleShowingUpdate else { return }
        setPresentingUpdate(true)
    }

    func reset() {
        let wasPresenting = isPresentingUpdateUI
        isPresentingUpdate = false
        isPresentingModalAlert = false
        if wasPresenting {
            onUpdatePresentationStateChanged?(false)
        }
    }

    private func setPresentingUpdate(_ presenting: Bool) {
        let wasPresenting = isPresentingUpdateUI
        isPresentingUpdate = presenting
        if isPresentingUpdateUI != wasPresenting {
            onUpdatePresentationStateChanged?(isPresentingUpdateUI)
        }
    }

    private func setPresentingModalAlert(_ presenting: Bool) {
        let wasPresenting = isPresentingUpdateUI
        isPresentingModalAlert = presenting
        if isPresentingUpdateUI != wasPresenting {
            onUpdatePresentationStateChanged?(isPresentingUpdateUI)
        }
    }
}
