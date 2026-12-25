import AppKit
import AXSwift
import Combine
import CombineExt
import LaunchAtLogin
import Sparkle
import SwiftUI

@MainActor
final class RuntimeRuleChangeNotifier: ObservableObject {
    @Published private(set) var version = 0

    var changes: AnyPublisher<Void, Never> {
        $version
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    func notify() {
        version += 1
    }
}

@MainActor
final class PreferencesVM: ObservableObject {
    // Core Data's generated subclasses need one shared model across persistent and in-memory stores.
    static let managedObjectModel = NSPersistentContainer(name: "Main").managedObjectModel

    @Published
    var preferences = Preferences()

    @Published
    var keyboardConfigs: [KeyboardConfig] = []

    var permissionsVM: PermissionsVM

    private let updateChannel = UpdateChannelSettings()

    @Published var receivesBetaUpdates = false {
        didSet { updateChannel.receivesBetaUpdates = receivesBetaUpdates }
    }

    @Published var automaticallyRestartsAfterUpdate = false {
        didSet {
            if updateChannel.automaticallyRestartsAfterUpdate != automaticallyRestartsAfterUpdate {
                updateChannel.automaticallyRestartsAfterUpdate = automaticallyRestartsAfterUpdate
            }
            if !automaticallyRestartsAfterUpdate {
                updateChannel.cancelPendingAutomaticRestart()
            }
        }
    }

    var updaterController: SPUStandardUpdaterController?

    private(set) var isUserInitiatedUpdateSessionInProgress = false
    private(set) var updateCheckGeneration = 0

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

    let runtimeRuleChangeNotifier = RuntimeRuleChangeNotifier()

    var runtimeRuleChanges: AnyPublisher<Void, Never> {
        runtimeRuleChangeNotifier.changes
    }

    let container: NSPersistentContainer
    let mainStorage: MainStorage

    let versionStr = Bundle.main.displayVersion

    let buildStr = "\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown")"

    @Published
    var automaticallyChecksForUpdates = false

    @Published
    var automaticallyDownloadsUpdates = false

    @Published
    var canChecksForUpdates = false

    var canAutomaticallyRestartAfterUpdate: Bool {
        automaticallyChecksForUpdates && automaticallyDownloadsUpdates
    }

    init(permissionsVM: PermissionsVM, container: NSPersistentContainer) {
        self.permissionsVM = permissionsVM
        self.container = container
        mainStorage = MainStorage(container: container)
        terminalControl.setEnabledTerminals(preferences.enabledTerminals.compactMap(Terminal.init(rawValue:)))
        watchKeyboardConfigsChange()
    }

    convenience init(permissionsVM: PermissionsVM) {
        self.init(
            permissionsVM: permissionsVM,
            container: NSPersistentContainer(name: "Main", managedObjectModel: Self.managedObjectModel)
        )

        receivesBetaUpdates = updateChannel.receivesBetaUpdates
        automaticallyRestartsAfterUpdate = updateChannel.automaticallyRestartsAfterUpdate
        setupAutoUpdate()

        // TODO: - Move to MainStorage
        container.loadPersistentStores { _, error in
            if let error = error {
                print("Core Data 'Main' failed to load: \(error.localizedDescription)")
            } else {
                self.migrateHotKeyGroupsIfNeed()
                self.migrateKeyboardConfigIdentifiersIfNeed()
                self.mainStorage.refresh()
            }
        }

        $preferences
            .map(\.isLaunchAtLogin)
            .removeDuplicates()
            .sink { LaunchAtLogin.isEnabled = $0 }
            .store(in: cancelBag)

        if preferences.prevInstalledBuildVersion == 0 {
            for filterApp in filterApps(NSWorkspace.shared.runningApplications) {
                addAppCustomization(filterApp)
            }
        }

        cleanRemovedAppCustomizationIfNeed()
        migratePreferncesIfNeed()
        migrateShortcutPreferencesIfNeed()
    }

    func update(_ change: (inout Preferences) -> Void) {
        var draft = preferences

        change(&draft)

        terminalControl.setEnabledTerminals(draft.enabledTerminals.compactMap(Terminal.init(rawValue:)))
        preferences = draft
    }

    func notifyRuntimeRulesChanged() {
        runtimeRuleChangeNotifier.notify()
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
    private func setupAutoUpdate() {
        updateChannel.isAutomaticRestartEnabled = { [weak self] in
            guard let self else { return false }
            return self.automaticallyRestartsAfterUpdate && self.canAutomaticallyRestartAfterUpdate
        }

        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: updateChannel,
            userDriverDelegate: nil
        )

        updaterController?.updater
            .publisher(for: \.sessionInProgress)
            .filter { !$0 }
            .sink { [weak self] _ in self?.isUserInitiatedUpdateSessionInProgress = false }
            .store(in: cancelBag)

        updaterController?.updater
            .publisher(for: \.automaticallyChecksForUpdates)
            .removeDuplicates()
            .assign(to: &$automaticallyChecksForUpdates)

        $automaticallyChecksForUpdates
            .dropFirst()
            .sink { [weak self] newValue in
                guard let self, let updater = self.updaterController?.updater else { return }
                if updater.automaticallyChecksForUpdates != newValue {
                    updater.automaticallyChecksForUpdates = newValue
                }
                if !newValue {
                    self.updateChannel.cancelPendingAutomaticRestart()
                }
            }
            .store(in: cancelBag)

        updaterController?.updater
            .publisher(for: \.automaticallyDownloadsUpdates)
            .removeDuplicates()
            .assign(to: &$automaticallyDownloadsUpdates)

        $automaticallyDownloadsUpdates
            .dropFirst()
            .sink { [weak self] newValue in
                guard let self, let updater = self.updaterController?.updater else { return }
                if updater.automaticallyDownloadsUpdates != newValue {
                    updater.automaticallyDownloadsUpdates = newValue
                }
                if !newValue {
                    self.updateChannel.cancelPendingAutomaticRestart()
                }
            }
            .store(in: cancelBag)

        updaterController?.updater
            .publisher(for: \.canCheckForUpdates)
            .debounce(for: 0.5, scheduler: DispatchQueue.main)
            .assign(to: &$canChecksForUpdates)
    }

    func consumeSilentUpdateRestart(now: Date = Date()) -> Bool {
        updateChannel.consumeSilentUpdateRestart(now: now)
    }

    func checkUpdates() {
        guard let updater = updaterController?.updater, updater.canCheckForUpdates else { return }
        updateCheckGeneration += 1
        isUserInitiatedUpdateSessionInProgress = true
        updater.checkForUpdates()
        if !updater.sessionInProgress {
            isUserInitiatedUpdateSessionInProgress = false
        }
    }
}

extension PreferencesVM {
    func getBrowserURL(_ bundleIdentifier: String?, application: Application?) -> URL? {
        guard
            permissionsVM.isAccessibilityEnabled,
            let bundleIdentifier = bundleIdentifier,
            let browser = Browser(rawValue: bundleIdentifier)
        else { return nil }

        switch browser {
        case .Safari:
            guard preferences.isEnableURLSwitchForSafari else { return nil }
        case .SafariTechnologyPreview:
            guard preferences.isEnableURLSwitchForSafariTechnologyPreview else { return nil }
        case .Chrome:
            guard preferences.isEnableURLSwitchForChrome else { return nil }
        case .Chromium:
            guard preferences.isEnableURLSwitchForChromium else { return nil }
        case .Arc:
            guard preferences.isEnableURLSwitchForArc else { return nil }
        case .Edge:
            guard preferences.isEnableURLSwitchForEdge else { return nil }
        case .Brave:
            guard preferences.isEnableURLSwitchForBrave else { return nil }
        case .BraveBeta:
            guard preferences.isEnableURLSwitchForBraveBeta else { return nil }
        case .BraveNightly:
            guard preferences.isEnableURLSwitchForBraveNightly else { return nil }
        case .Vivaldi:
            guard preferences.isEnableURLSwitchForVivaldi else { return nil }
        case .Opera:
            guard preferences.isEnableURLSwitchForOpera else { return nil }
        case .Thorium:
            guard preferences.isEnableURLSwitchForThorium else { return nil }
        case .Firefox:
            guard preferences.isEnableURLSwitchForFirefox else { return nil }
        case .FirefoxDeveloperEdition:
            guard preferences.isEnableURLSwitchForFirefoxDeveloperEdition else { return nil }
        case .FirefoxNightly:
            guard preferences.isEnableURLSwitchForFirefoxNightly else { return nil }
        case .Zen:
            guard preferences.isEnableURLSwitchForZen else { return nil }
        case .Dia:
            guard preferences.isEnableURLSwitchForDia else { return nil }
        case .Helium:
            guard preferences.isEnableURLSwitchForHelium else { return nil }
        case .Comet:
            guard preferences.isEnableURLSwitchForComet else { return nil }
        case .Aside:
            guard preferences.isEnableURLSwitchForAside else { return nil }
        case .Whale:
            guard preferences.isEnableURLSwitchForWhale else { return nil }
        case .EgoLite:
            guard preferences.isEnableURLSwitchForEgoLite else { return nil }
        }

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

        static let indicatorSize = "indicatorSize"
        static let isShowCapsLockStatus = "isShowCapsLockStatus"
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

    @CodableUserDefault(Preferences.Key.indicatorInfo)
    var indicatorInfo = IndicatorInfo.iconAndTitle

    @CodableUserDefault(Preferences.Key.indicatorSize)
    var indicatorSize = IndicatorSize.medium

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
        if let appMode = getAppCustomization(app: appKind.getApp())?.functionKeyMode {
            return appMode
        }

        return preferences.functionKeyMode
    }
}

extension PreferencesVM {
    func activeCJKVFixStrategy(for app: NSRunningApplication? = nil) -> CJKVFixStrategy? {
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

        return getAppCustomization(app: appKind.getApp())?.hideIndicator == true
    }

    func needDisplayEnhancedModePrompt(bundleIdentifier: String?) -> Bool {
        NSApplication.isFloatingApp(bundleIdentifier) && !preferences.isEnhancedModeEnabled
    }
}

@MainActor
final class AutomaticUpdateRestartCoordinator {
    nonisolated static let defaultMinimumIdleDuration: TimeInterval = 5
    nonisolated static let defaultPollInterval: TimeInterval = 2
    private nonisolated static let anyInputEventType = CGEventType(rawValue: ~0)!

    private let minimumIdleDuration: TimeInterval
    private let pollInterval: TimeInterval
    private let now: () -> Date
    private let secondsSinceLastInput: () -> TimeInterval
    private let canRestartNow: @MainActor () -> Bool
    private let isAutoRestartEnabled: @MainActor () -> Bool
    private let onWillTriggerSilentRestart: @MainActor (Date) -> Void

    private var pendingInstallHandler: (() -> Void)?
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
            AutomaticUpdateRestartCoordinator.defaultCanRestartNow()
        },
        isAutoRestartEnabled: @escaping @MainActor () -> Bool,
        onWillTriggerSilentRestart: @escaping @MainActor (Date) -> Void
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

    static func defaultCanRestartNow() -> Bool {
        let isPreferencesVisible = NSApp.windows.contains {
            $0.isVisible && $0.windowController is PreferencesWindowController
        }
        return !isPreferencesVisible
            && NSApp.modalWindow == nil
            && !CaretHelperManager.shared.isBusy
            && !InputSourceSwitcher.isHandlingTemporaryInputWindowActivation
    }

    func scheduleInstall(_ immediateInstallHandler: @escaping () -> Void) -> Bool {
        guard isAutoRestartEnabled() else {
            cancel()
            return false
        }

        pendingInstallHandler = immediateInstallHandler
        attemptInstallIfReady()

        if pendingInstallHandler != nil && pollTimer == nil {
            let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.attemptInstallIfReady()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            pollTimer = timer
        }

        return true
    }

    func attemptInstallIfReady() {
        guard let handler = pendingInstallHandler else {
            cancel()
            return
        }

        guard isAutoRestartEnabled() else {
            cancel()
            return
        }

        guard canRestartNow(), secondsSinceLastInput() >= minimumIdleDuration else {
            return
        }

        cancel()
        onWillTriggerSilentRestart(now())
        handler()
    }

    func cancel() {
        pollTimer?.invalidate()
        pollTimer = nil
        pendingInstallHandler = nil
    }
}

@MainActor
final class UpdateChannelSettings: NSObject, SPUUpdaterDelegate {
    static let preferenceKey = "receivesBetaUpdates"
    static let autoRestartPreferenceKey = "automaticallyRestartsAfterUpdate"
    static let silentRestartTimestampKey = "silentUpdateRestartTimestamp"
    static let silentRestartValidityWindow: TimeInterval = 10 * 60
    static let silentRestartFutureClockSkewTolerance: TimeInterval = 60

    private let defaults: UserDefaults
    var isAutomaticRestartEnabled: (() -> Bool)?
    private(set) lazy var restartCoordinator = AutomaticUpdateRestartCoordinator(
        isAutoRestartEnabled: { [weak self] in
            guard let self else { return false }
            return self.isAutomaticRestartEnabled?() ?? self.automaticallyRestartsAfterUpdate
        },
        onWillTriggerSilentRestart: { [weak self] now in
            self?.markSilentUpdateRestart(now: now)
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
        set { defaults.set(newValue, forKey: Self.preferenceKey) }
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

    func markSilentUpdateRestart(now: Date = Date()) {
        defaults.set(now.timeIntervalSinceReferenceDate, forKey: Self.silentRestartTimestampKey)
    }

    func clearSilentUpdateRestart() {
        defaults.removeObject(forKey: Self.silentRestartTimestampKey)
    }

    @discardableResult
    func consumeSilentUpdateRestart(now: Date = Date()) -> Bool {
        guard defaults.object(forKey: Self.silentRestartTimestampKey) != nil else {
            return false
        }
        let timestamp = defaults.double(forKey: Self.silentRestartTimestampKey)
        defaults.removeObject(forKey: Self.silentRestartTimestampKey)
        let age = now.timeIntervalSince(Date(timeIntervalSinceReferenceDate: timestamp))
        return age >= -Self.silentRestartFutureClockSkewTolerance && age <= Self.silentRestartValidityWindow
    }

    func cancelPendingAutomaticRestart() {
        restartCoordinator.cancel()
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        feedURL
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit _: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        guard automaticallyRestartsAfterUpdate,
              updater.automaticallyChecksForUpdates,
              updater.automaticallyDownloadsUpdates
        else {
            return false
        }

        return restartCoordinator.scheduleInstall(immediateInstallHandler)
    }

    func updater(
        _: SPUUpdater,
        didFinishUpdateCycleFor _: SPUUpdateCheck,
        error: Error?
    ) {
        restartCoordinator.cancel()
        if error != nil {
            clearSilentUpdateRestart()
        }
    }
}
