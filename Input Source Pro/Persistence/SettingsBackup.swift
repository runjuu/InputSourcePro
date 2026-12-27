import CoreData
import Foundation
import KeyboardShortcuts

enum SettingsBackupError: LocalizedError {
    case unsupportedSchemaVersion(Int)
    case saveFailed

    var errorDescription: String? {
        switch self {
        case let .unsupportedSchemaVersion(version):
            return String(format: "Unsupported settings backup version %@".i18n(), "\(version)")
        case .saveFailed:
            return "Unable to save imported settings.".i18n()
        }
    }
}

struct SettingsBackup: Codable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let app: SettingsBackupApp
    let exportedAt: Date
    let preferences: SettingsBackupPreferences
    let appRules: [SettingsBackupAppRule]
    let browserRules: [SettingsBackupBrowserRule]
    let keyboardConfigs: [SettingsBackupKeyboardConfig]
    let hotKeyGroups: [SettingsBackupHotKeyGroup]
    let keyboardShortcuts: [String: KeyboardShortcuts.Shortcut]

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        app: SettingsBackupApp,
        exportedAt: Date = Date(),
        preferences: SettingsBackupPreferences,
        appRules: [SettingsBackupAppRule],
        browserRules: [SettingsBackupBrowserRule],
        keyboardConfigs: [SettingsBackupKeyboardConfig],
        hotKeyGroups: [SettingsBackupHotKeyGroup],
        keyboardShortcuts: [String: KeyboardShortcuts.Shortcut]
    ) {
        self.schemaVersion = schemaVersion
        self.app = app
        self.exportedAt = exportedAt
        self.preferences = preferences
        self.appRules = appRules
        self.browserRules = browserRules
        self.keyboardConfigs = keyboardConfigs
        self.hotKeyGroups = hotKeyGroups
        self.keyboardShortcuts = keyboardShortcuts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        app = try container.decodeIfPresent(SettingsBackupApp.self, forKey: .app) ?? .unknown
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date(timeIntervalSince1970: 0)
        preferences = try container.decode(SettingsBackupPreferences.self, forKey: .preferences)
        appRules = try container.decode([SettingsBackupAppRule].self, forKey: .appRules)
        browserRules = try container.decode([SettingsBackupBrowserRule].self, forKey: .browserRules)
        keyboardConfigs = try container.decode([SettingsBackupKeyboardConfig].self, forKey: .keyboardConfigs)
        hotKeyGroups = try container.decode([SettingsBackupHotKeyGroup].self, forKey: .hotKeyGroups)
        keyboardShortcuts = try container.decode(
            [String: KeyboardShortcuts.Shortcut].self,
            forKey: .keyboardShortcuts
        )
    }

    func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw SettingsBackupError.unsupportedSchemaVersion(schemaVersion)
        }

        func check(_ value: Double?, in range: ClosedRange<Double>, legacy: Double? = nil) throws {
            if let value, value != legacy, !range.contains(value) {
                throw CocoaError(.fileReadCorruptFile)
            }
        }

        try check(preferences.indicatorCustomSize, in: 14 ... 44, legacy: 0)
        try check(preferences.indicatorOpacity, in: 0.2 ... 1)
        try check(preferences.indicatorCustomSpacing, in: 0 ... 0.21, legacy: -1)
        try check(preferences.indicatorGlassTint, in: 0 ... 1)
        try check(preferences.indicatorGlassCornerRoundness, in: 0 ... 1, legacy: -1)
        try check(preferences.indicatorIconGlassCornerRoundness, in: 0 ... 1, legacy: -1)
    }
}

struct SettingsBackupApp: Codable {
    let bundleIdentifier: String?
    let shortVersion: String
    let buildVersion: Int

    static var current: Self {
        Self(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            shortVersion: Bundle.main.shortVersion,
            buildVersion: Bundle.main.buildVersion
        )
    }

    static let unknown = Self(
        bundleIdentifier: nil,
        shortVersion: "unknown",
        buildVersion: 0
    )
}

struct SettingsBackupPreferences: Codable, Equatable {
    var isLaunchAtLogin: Bool?
    var isShowIconInMenuBar: Bool?
    var appIconChoice: AppIconChoice?
    var isEnhancedModeEnabled: Bool?
    var isCJKVFixEnabled: Bool?
    var cJKVFixStrategy: CJKVFixStrategy?
    var isActiveWhenLongpressLeftMouse: Bool?
    var isActiveWhenSwitchApp: Bool?
    var isHideWhenSwitchAppWithForceKeyboard: Bool?
    var isActiveWhenSwitchInputSource: Bool?
    var isActiveWhenFocusedElementChanges: Bool?
    var isRestorePreviouslyUsedInputSource: Bool?
    var isFunctionKeysEnabled: Bool?
    var shortcutOwnerIDs: Set<String>?
    var shortcutTriggerMode: ShortcutTriggerMode?
    var singleModifierTrigger: SingleModifierTrigger?
    var shortcutModeInputSourceMapping: [String: ShortcutTriggerMode]?
    var shortcutModeGroupMapping: [String: ShortcutTriggerMode]?
    var singleModifierTriggerInputSourceMapping: [String: SingleModifierTrigger]?
    var singleModifierTriggerGroupMapping: [String: SingleModifierTrigger]?
    var singleModifierInputSourceMapping: [String: ModifierCombo]?
    var singleModifierGroupMapping: [String: ModifierCombo]?
    var functionKeysToggleShortcutMode: ShortcutTriggerMode?
    var functionKeysToggleSingleModifierTrigger: SingleModifierTrigger?
    var functionKeysToggleModifierCombo: ModifierCombo?
    var showCurrentInputSourceShortcutMode: ShortcutTriggerMode?
    var showCurrentInputSourceSingleModifierTrigger: SingleModifierTrigger?
    var showCurrentInputSourceModifierCombo: ModifierCombo?
    var systemWideDefaultKeyboardId: String?
    var browserAddressDefaultKeyboardId: String?
    var isEnableURLSwitchForSafari: Bool?
    var isEnableURLSwitchForSafariTechnologyPreview: Bool?
    var isEnableURLSwitchForChrome: Bool?
    var isEnableURLSwitchForChromium: Bool?
    var isEnableURLSwitchForArc: Bool?
    var isEnableURLSwitchForEdge: Bool?
    var isEnableURLSwitchForBrave: Bool?
    var isEnableURLSwitchForBraveBeta: Bool?
    var isEnableURLSwitchForBraveNightly: Bool?
    var isEnableURLSwitchForVivaldi: Bool?
    var isEnableURLSwitchForOpera: Bool?
    var isEnableURLSwitchForThorium: Bool?
    var isEnableURLSwitchForFirefox: Bool?
    var isEnableURLSwitchForFirefoxDeveloperEdition: Bool?
    var isEnableURLSwitchForFirefoxNightly: Bool?
    var isEnableURLSwitchForZen: Bool?
    var isEnableURLSwitchForDia: Bool?
    var isEnableURLSwitchForHelium: Bool?
    var isEnableURLSwitchForComet: Bool?
    var isEnableURLSwitchForAside: Bool?
    var isEnableURLSwitchForWhale: Bool?
    var isEnableURLSwitchForEgoLite: Bool?
    var terminalRules: [TerminalRule]?
    var enabledTerminals: [String]?
    var isShowCapsLockStatus: Bool?
    var isKeepCapsLockIndicatorVisible: Bool?
    var indicatorInfo: IndicatorInfo?
    var indicatorSize: IndicatorSize?
    var indicatorCustomSize: Double?
    var indicatorOpacity: Double?
    var indicatorGlassStyle: IndicatorGlassStyle?
    var indicatorGlassTint: Double?
    var indicatorGlassCornerRoundness: Double?
    var indicatorIconGlassCornerRoundness: Double?
    var isIndicatorAlwaysActiveGlass: Bool?
    var indicatorAnimationStyle: IndicatorAnimationStyle?
    var indicatorAnimationSpeed: Double?
    var indicatorHideDelay: Double?
    var indicatorCapsLockGlassStyle: IndicatorCapsLockGlassStyle?
    var isAutoAppearanceMode: Bool?
    var appearanceMode: Preferences.AppearanceMode?
    var indicatorBackground: IndicatorColor?
    var indicatorForgeground: IndicatorColor?
    var tryToDisplayIndicatorNearCursor: Bool?
    var isEnableAlwaysOnIndicator: Bool?
    var isAlwaysDisplayIndicatorNearMouse: Bool?
    var indicatorPosition: IndicatorPosition?
    var indicatorPositionAlignment: IndicatorPosition.Alignment?
    var indicatorPositionSpacing: IndicatorPosition.Spacing?
    var indicatorCustomSpacing: Double?
    var indicatorCaretPosition: IndicatorPosition.CaretPosition?

    init() {}

    init(_ preferences: Preferences) {
        isLaunchAtLogin = preferences.isLaunchAtLogin
        isShowIconInMenuBar = preferences.isShowIconInMenuBar
        appIconChoice = preferences.appIconChoice
        isEnhancedModeEnabled = preferences.isEnhancedModeEnabled
        isCJKVFixEnabled = preferences.isCJKVFixEnabled
        cJKVFixStrategy = preferences.cJKVFixStrategy
        isActiveWhenLongpressLeftMouse = preferences.isActiveWhenLongpressLeftMouse
        isActiveWhenSwitchApp = preferences.isActiveWhenSwitchApp
        isHideWhenSwitchAppWithForceKeyboard = preferences.isHideWhenSwitchAppWithForceKeyboard
        isActiveWhenSwitchInputSource = preferences.isActiveWhenSwitchInputSource
        isActiveWhenFocusedElementChanges = preferences.isActiveWhenFocusedElementChanges
        isRestorePreviouslyUsedInputSource = preferences.isRestorePreviouslyUsedInputSource
        isFunctionKeysEnabled = preferences.isFunctionKeysEnabled
        shortcutOwnerIDs = preferences.shortcutOwnerIDs
        shortcutTriggerMode = preferences.shortcutTriggerMode
        singleModifierTrigger = preferences.singleModifierTrigger
        shortcutModeInputSourceMapping = preferences.shortcutModeInputSourceMapping
        shortcutModeGroupMapping = preferences.shortcutModeGroupMapping
        singleModifierTriggerInputSourceMapping = preferences.singleModifierTriggerInputSourceMapping
        singleModifierTriggerGroupMapping = preferences.singleModifierTriggerGroupMapping
        singleModifierInputSourceMapping = preferences.singleModifierInputSourceMapping
        singleModifierGroupMapping = preferences.singleModifierGroupMapping
        functionKeysToggleShortcutMode = preferences.functionKeysToggleShortcutMode
        functionKeysToggleSingleModifierTrigger = preferences.functionKeysToggleSingleModifierTrigger
        functionKeysToggleModifierCombo = preferences.functionKeysToggleModifierCombo
        showCurrentInputSourceShortcutMode = preferences.showCurrentInputSourceShortcutMode
        showCurrentInputSourceSingleModifierTrigger = preferences.showCurrentInputSourceSingleModifierTrigger
        showCurrentInputSourceModifierCombo = preferences.showCurrentInputSourceModifierCombo
        systemWideDefaultKeyboardId = preferences.systemWideDefaultKeyboardId
        browserAddressDefaultKeyboardId = preferences.browserAddressDefaultKeyboardId
        isEnableURLSwitchForSafari = preferences.isEnableURLSwitchForSafari
        isEnableURLSwitchForSafariTechnologyPreview = preferences.isEnableURLSwitchForSafariTechnologyPreview
        isEnableURLSwitchForChrome = preferences.isEnableURLSwitchForChrome
        isEnableURLSwitchForChromium = preferences.isEnableURLSwitchForChromium
        isEnableURLSwitchForArc = preferences.isEnableURLSwitchForArc
        isEnableURLSwitchForEdge = preferences.isEnableURLSwitchForEdge
        isEnableURLSwitchForBrave = preferences.isEnableURLSwitchForBrave
        isEnableURLSwitchForBraveBeta = preferences.isEnableURLSwitchForBraveBeta
        isEnableURLSwitchForBraveNightly = preferences.isEnableURLSwitchForBraveNightly
        isEnableURLSwitchForVivaldi = preferences.isEnableURLSwitchForVivaldi
        isEnableURLSwitchForOpera = preferences.isEnableURLSwitchForOpera
        isEnableURLSwitchForThorium = preferences.isEnableURLSwitchForThorium
        isEnableURLSwitchForFirefox = preferences.isEnableURLSwitchForFirefox
        isEnableURLSwitchForFirefoxDeveloperEdition = preferences.isEnableURLSwitchForFirefoxDeveloperEdition
        isEnableURLSwitchForFirefoxNightly = preferences.isEnableURLSwitchForFirefoxNightly
        isEnableURLSwitchForZen = preferences.isEnableURLSwitchForZen
        isEnableURLSwitchForDia = preferences.isEnableURLSwitchForDia
        isEnableURLSwitchForHelium = preferences.isEnableURLSwitchForHelium
        isEnableURLSwitchForComet = preferences.isEnableURLSwitchForComet
        isEnableURLSwitchForAside = preferences.isEnableURLSwitchForAside
        isEnableURLSwitchForWhale = preferences.isEnableURLSwitchForWhale
        isEnableURLSwitchForEgoLite = preferences.isEnableURLSwitchForEgoLite
        terminalRules = preferences.terminalRules
        enabledTerminals = preferences.enabledTerminals
        isShowCapsLockStatus = preferences.isShowCapsLockStatus
        isKeepCapsLockIndicatorVisible = preferences.isKeepCapsLockIndicatorVisible
        indicatorInfo = preferences.indicatorInfo
        indicatorSize = preferences.indicatorSize
        indicatorCustomSize = preferences.indicatorCustomSize
        indicatorOpacity = preferences.indicatorOpacity
        indicatorGlassStyle = preferences.indicatorGlassStyle
        indicatorGlassTint = preferences.indicatorGlassTint
        indicatorGlassCornerRoundness = preferences.indicatorGlassCornerRoundness
        indicatorIconGlassCornerRoundness = preferences.indicatorIconGlassCornerRoundness
        isIndicatorAlwaysActiveGlass = preferences.isIndicatorAlwaysActiveGlass
        indicatorAnimationStyle = preferences.indicatorAnimationStyle
        indicatorAnimationSpeed = preferences.indicatorAnimationSpeed
        indicatorHideDelay = preferences.indicatorHideDelay
        indicatorCapsLockGlassStyle = preferences.indicatorCapsLockGlassStyle
        isAutoAppearanceMode = preferences.isAutoAppearanceMode
        appearanceMode = preferences.appearanceMode
        indicatorBackground = preferences.indicatorBackground
        indicatorForgeground = preferences.indicatorForgeground
        tryToDisplayIndicatorNearCursor = preferences.tryToDisplayIndicatorNearCursor
        isEnableAlwaysOnIndicator = preferences.isEnableAlwaysOnIndicator
        isAlwaysDisplayIndicatorNearMouse = preferences.isAlwaysDisplayIndicatorNearMouse
        indicatorPosition = preferences.indicatorPosition
        indicatorPositionAlignment = preferences.indicatorPositionAlignment
        indicatorPositionSpacing = preferences.indicatorPositionSpacing
        indicatorCustomSpacing = preferences.indicatorCustomSpacing
        indicatorCaretPosition = preferences.indicatorCaretPosition
    }

    func apply(to preferences: inout Preferences) {
        apply(to: &preferences, scopes: Set(SettingsSyncScope.allCases))
    }

    func apply(
        to preferences: inout Preferences,
        scopes: Set<SettingsSyncScope>,
        allowEnhancedMode: Bool = true
    ) {
        guard !scopes.isEmpty else { return }
        let current = SettingsBackupPreferences(preferences)
        let effective = current.mergingNonNil(
            from: self,
            scopes: scopes,
            allowEnhancedMode: allowEnhancedMode
        )
        effective.restoreSnapshot(to: &preferences, replacing: current)
    }

    func merging(from source: Self, scopes: Set<SettingsSyncScope>) -> Self {
        var result = self
        for scope in scopes {
            result.copyFields(for: scope, from: source)
        }
        return result
    }

    func mergingNonNil(
        from source: Self,
        scopes: Set<SettingsSyncScope>,
        allowEnhancedMode: Bool = true
    ) -> Self {
        var result = self
        for scope in scopes {
            result.copyNonNilFields(for: scope, from: source)
        }
        if scopes.contains(.indicatorAndAppearance) {
            if source.indicatorSize != nil, source.indicatorCustomSize == nil {
                result.indicatorCustomSize = 0
            }
            if source.indicatorPositionSpacing != nil, source.indicatorCustomSpacing == nil {
                result.indicatorCustomSpacing = -1
            }
        }
        result.normalizeForImport(scopes: scopes)
        if scopes.contains(.rulesAndShortcuts) {
            result.shortcutOwnerIDs = source.shortcutOwnerIDs ?? []
            if source.showCurrentInputSourceShortcutMode == nil {
                result.showCurrentInputSourceShortcutMode = .keyboardShortcut
            }
            if source.showCurrentInputSourceSingleModifierTrigger == nil {
                result.showCurrentInputSourceSingleModifierTrigger = .singlePress
            }
            if source.showCurrentInputSourceModifierCombo == nil {
                result.showCurrentInputSourceModifierCombo = ModifierCombo(keys: [])
            }
        }
        if scopes.contains(.generalAndSystem), !allowEnhancedMode, result.isEnhancedModeEnabled == true {
            result.isEnhancedModeEnabled = false
        }
        return result
    }

    private mutating func normalizeForImport(scopes: Set<SettingsSyncScope>) {
        if scopes.contains(.indicatorAndAppearance) {
            indicatorAnimationSpeed = indicatorAnimationSpeed.map(Preferences.clampedIndicatorAnimationSpeed)
            indicatorHideDelay = indicatorHideDelay.map(Preferences.clampedIndicatorHideDelay)
        }
    }

    private mutating func copyFields(for scope: SettingsSyncScope, from source: Self) {
        func copy<Value>(_ path: WritableKeyPath<Self, Value?>) {
            self[keyPath: path] = source[keyPath: path]
        }

        switch scope {
        case .generalAndSystem:
            copy(\.isLaunchAtLogin)
            copy(\.isShowIconInMenuBar)
            copy(\.appIconChoice)
            copy(\.isEnhancedModeEnabled)
            copy(\.isCJKVFixEnabled)
            copy(\.cJKVFixStrategy)
            copy(\.isActiveWhenLongpressLeftMouse)
            copy(\.isActiveWhenSwitchApp)
            copy(\.isHideWhenSwitchAppWithForceKeyboard)
            copy(\.isActiveWhenSwitchInputSource)
            copy(\.isActiveWhenFocusedElementChanges)
            copy(\.isRestorePreviouslyUsedInputSource)
            copy(\.isFunctionKeysEnabled)
            copy(\.systemWideDefaultKeyboardId)

        case .rulesAndShortcuts:
            copy(\.browserAddressDefaultKeyboardId)
            copy(\.shortcutOwnerIDs)
            copy(\.shortcutTriggerMode)
            copy(\.singleModifierTrigger)
            copy(\.shortcutModeInputSourceMapping)
            copy(\.shortcutModeGroupMapping)
            copy(\.singleModifierTriggerInputSourceMapping)
            copy(\.singleModifierTriggerGroupMapping)
            copy(\.singleModifierInputSourceMapping)
            copy(\.singleModifierGroupMapping)
            copy(\.functionKeysToggleShortcutMode)
            copy(\.functionKeysToggleSingleModifierTrigger)
            copy(\.functionKeysToggleModifierCombo)
            copy(\.showCurrentInputSourceShortcutMode)
            copy(\.showCurrentInputSourceSingleModifierTrigger)
            copy(\.showCurrentInputSourceModifierCombo)
            copy(\.isEnableURLSwitchForSafari)
            copy(\.isEnableURLSwitchForSafariTechnologyPreview)
            copy(\.isEnableURLSwitchForChrome)
            copy(\.isEnableURLSwitchForChromium)
            copy(\.isEnableURLSwitchForArc)
            copy(\.isEnableURLSwitchForEdge)
            copy(\.isEnableURLSwitchForBrave)
            copy(\.isEnableURLSwitchForBraveBeta)
            copy(\.isEnableURLSwitchForBraveNightly)
            copy(\.isEnableURLSwitchForVivaldi)
            copy(\.isEnableURLSwitchForOpera)
            copy(\.isEnableURLSwitchForThorium)
            copy(\.isEnableURLSwitchForFirefox)
            copy(\.isEnableURLSwitchForFirefoxDeveloperEdition)
            copy(\.isEnableURLSwitchForFirefoxNightly)
            copy(\.isEnableURLSwitchForZen)
            copy(\.isEnableURLSwitchForDia)
            copy(\.isEnableURLSwitchForHelium)
            copy(\.isEnableURLSwitchForComet)
            copy(\.isEnableURLSwitchForAside)
            copy(\.isEnableURLSwitchForWhale)
            copy(\.isEnableURLSwitchForEgoLite)
            copy(\.terminalRules)
            copy(\.enabledTerminals)

        case .indicatorAndAppearance:
            copy(\.isShowCapsLockStatus)
            copy(\.isKeepCapsLockIndicatorVisible)
            copy(\.indicatorInfo)
            copy(\.indicatorSize)
            copy(\.indicatorCustomSize)
            copy(\.indicatorOpacity)
            copy(\.indicatorGlassStyle)
            copy(\.indicatorGlassTint)
            copy(\.indicatorGlassCornerRoundness)
            copy(\.indicatorIconGlassCornerRoundness)
            copy(\.isIndicatorAlwaysActiveGlass)
            copy(\.indicatorAnimationStyle)
            copy(\.indicatorAnimationSpeed)
            copy(\.indicatorHideDelay)
            copy(\.indicatorCapsLockGlassStyle)
            copy(\.isAutoAppearanceMode)
            copy(\.appearanceMode)
            copy(\.indicatorBackground)
            copy(\.indicatorForgeground)
            copy(\.tryToDisplayIndicatorNearCursor)
            copy(\.isEnableAlwaysOnIndicator)
            copy(\.isAlwaysDisplayIndicatorNearMouse)
            copy(\.indicatorPosition)
            copy(\.indicatorPositionAlignment)
            copy(\.indicatorPositionSpacing)
            copy(\.indicatorCustomSpacing)
            copy(\.indicatorCaretPosition)
        }
    }

    private mutating func copyNonNilFields(for scope: SettingsSyncScope, from source: Self) {
        func copy<Value>(_ path: WritableKeyPath<Self, Value?>) {
            if let value = source[keyPath: path] {
                self[keyPath: path] = value
            }
        }

        switch scope {
        case .generalAndSystem:
            copy(\.isLaunchAtLogin)
            copy(\.isShowIconInMenuBar)
            copy(\.appIconChoice)
            copy(\.isEnhancedModeEnabled)
            copy(\.isCJKVFixEnabled)
            copy(\.cJKVFixStrategy)
            copy(\.isActiveWhenLongpressLeftMouse)
            copy(\.isActiveWhenSwitchApp)
            copy(\.isHideWhenSwitchAppWithForceKeyboard)
            copy(\.isActiveWhenSwitchInputSource)
            copy(\.isActiveWhenFocusedElementChanges)
            copy(\.isRestorePreviouslyUsedInputSource)
            copy(\.isFunctionKeysEnabled)
            copy(\.systemWideDefaultKeyboardId)

        case .rulesAndShortcuts:
            copy(\.browserAddressDefaultKeyboardId)
            copy(\.shortcutOwnerIDs)
            copy(\.shortcutTriggerMode)
            copy(\.singleModifierTrigger)
            copy(\.shortcutModeInputSourceMapping)
            copy(\.shortcutModeGroupMapping)
            copy(\.singleModifierTriggerInputSourceMapping)
            copy(\.singleModifierTriggerGroupMapping)
            copy(\.singleModifierInputSourceMapping)
            copy(\.singleModifierGroupMapping)
            copy(\.functionKeysToggleShortcutMode)
            copy(\.functionKeysToggleSingleModifierTrigger)
            copy(\.functionKeysToggleModifierCombo)
            copy(\.showCurrentInputSourceShortcutMode)
            copy(\.showCurrentInputSourceSingleModifierTrigger)
            copy(\.showCurrentInputSourceModifierCombo)
            copy(\.isEnableURLSwitchForSafari)
            copy(\.isEnableURLSwitchForSafariTechnologyPreview)
            copy(\.isEnableURLSwitchForChrome)
            copy(\.isEnableURLSwitchForChromium)
            copy(\.isEnableURLSwitchForArc)
            copy(\.isEnableURLSwitchForEdge)
            copy(\.isEnableURLSwitchForBrave)
            copy(\.isEnableURLSwitchForBraveBeta)
            copy(\.isEnableURLSwitchForBraveNightly)
            copy(\.isEnableURLSwitchForVivaldi)
            copy(\.isEnableURLSwitchForOpera)
            copy(\.isEnableURLSwitchForThorium)
            copy(\.isEnableURLSwitchForFirefox)
            copy(\.isEnableURLSwitchForFirefoxDeveloperEdition)
            copy(\.isEnableURLSwitchForFirefoxNightly)
            copy(\.isEnableURLSwitchForZen)
            copy(\.isEnableURLSwitchForDia)
            copy(\.isEnableURLSwitchForHelium)
            copy(\.isEnableURLSwitchForComet)
            copy(\.isEnableURLSwitchForAside)
            copy(\.isEnableURLSwitchForWhale)
            copy(\.isEnableURLSwitchForEgoLite)
            copy(\.terminalRules)
            copy(\.enabledTerminals)

        case .indicatorAndAppearance:
            copy(\.isShowCapsLockStatus)
            copy(\.isKeepCapsLockIndicatorVisible)
            copy(\.indicatorInfo)
            copy(\.indicatorSize)
            copy(\.indicatorCustomSize)
            copy(\.indicatorOpacity)
            copy(\.indicatorGlassStyle)
            copy(\.indicatorGlassTint)
            copy(\.indicatorGlassCornerRoundness)
            copy(\.indicatorIconGlassCornerRoundness)
            copy(\.isIndicatorAlwaysActiveGlass)
            copy(\.indicatorAnimationStyle)
            copy(\.indicatorAnimationSpeed)
            copy(\.indicatorHideDelay)
            copy(\.indicatorCapsLockGlassStyle)
            copy(\.isAutoAppearanceMode)
            copy(\.appearanceMode)
            copy(\.indicatorBackground)
            copy(\.indicatorForgeground)
            copy(\.tryToDisplayIndicatorNearCursor)
            copy(\.isEnableAlwaysOnIndicator)
            copy(\.isAlwaysDisplayIndicatorNearMouse)
            copy(\.indicatorPosition)
            copy(\.indicatorPositionAlignment)
            copy(\.indicatorPositionSpacing)
            copy(\.indicatorCustomSpacing)
            copy(\.indicatorCaretPosition)
        }
    }

    func restoreSnapshot(to preferences: inout Preferences, replacing current: Self) {
        forEachChange(replacing: current) { apply, _ in apply(&preferences) }
    }

    func restoreSnapshot(to snapshot: inout Self, replacing current: Self) {
        forEachChange(replacing: current) { _, apply in apply(&snapshot) }
    }

    private func forEachChange(
        replacing current: Self,
        _ apply: ((inout Preferences) -> Void, (inout Self) -> Void) -> Void
    ) {
        func set<Value: Equatable>(_ path: WritableKeyPath<Preferences, Value>, _ field: WritableKeyPath<Self, Value?>) {
            guard let value = self[keyPath: field], current[keyPath: field] != value else { return }
            apply({ $0[keyPath: path] = value }, { $0[keyPath: field] = value })
        }

        func set<Value: Equatable>(_ path: WritableKeyPath<Preferences, Value?>, _ field: WritableKeyPath<Self, Value?>) {
            let value = self[keyPath: field]
            guard current[keyPath: field] != value else { return }
            apply({ $0[keyPath: path] = value }, { $0[keyPath: field] = value })
        }

        set(\.isLaunchAtLogin, \.isLaunchAtLogin)
        set(\.isShowIconInMenuBar, \.isShowIconInMenuBar)
        set(\.appIconChoice, \.appIconChoice)
        set(\.isEnhancedModeEnabled, \.isEnhancedModeEnabled)
        set(\.isCJKVFixEnabled, \.isCJKVFixEnabled)
        set(\.cJKVFixStrategy, \.cJKVFixStrategy)
        set(\.isActiveWhenLongpressLeftMouse, \.isActiveWhenLongpressLeftMouse)
        set(\.isActiveWhenSwitchApp, \.isActiveWhenSwitchApp)
        set(\.isHideWhenSwitchAppWithForceKeyboard, \.isHideWhenSwitchAppWithForceKeyboard)
        set(\.isActiveWhenSwitchInputSource, \.isActiveWhenSwitchInputSource)
        set(\.isActiveWhenFocusedElementChanges, \.isActiveWhenFocusedElementChanges)
        set(\.isRestorePreviouslyUsedInputSource, \.isRestorePreviouslyUsedInputSource)
        set(\.isFunctionKeysEnabled, \.isFunctionKeysEnabled)
        if let owners = shortcutOwnerIDs, let replaced = current.shortcutOwnerIDs, owners != replaced {
            apply({ preferences in
                let active = preferences.shortcutOwnerIDs ?? []
                preferences.shortcutOwnerIDs = active
                    .subtracting(replaced.subtracting(owners))
                    .union(owners.subtracting(replaced))
            }, { $0.shortcutOwnerIDs = owners })
        } else {
            set(\.shortcutOwnerIDs, \.shortcutOwnerIDs)
        }
        set(\.shortcutTriggerMode, \.shortcutTriggerMode)
        set(\.singleModifierTrigger, \.singleModifierTrigger)
        set(\.shortcutModeInputSourceMapping, \.shortcutModeInputSourceMapping)
        set(\.shortcutModeGroupMapping, \.shortcutModeGroupMapping)
        set(\.singleModifierTriggerInputSourceMapping, \.singleModifierTriggerInputSourceMapping)
        set(\.singleModifierTriggerGroupMapping, \.singleModifierTriggerGroupMapping)
        set(\.singleModifierInputSourceMapping, \.singleModifierInputSourceMapping)
        set(\.singleModifierGroupMapping, \.singleModifierGroupMapping)
        set(\.functionKeysToggleShortcutMode, \.functionKeysToggleShortcutMode)
        set(\.functionKeysToggleSingleModifierTrigger, \.functionKeysToggleSingleModifierTrigger)
        set(\.functionKeysToggleModifierCombo, \.functionKeysToggleModifierCombo)
        set(\.showCurrentInputSourceShortcutMode, \.showCurrentInputSourceShortcutMode)
        set(\.showCurrentInputSourceSingleModifierTrigger, \.showCurrentInputSourceSingleModifierTrigger)
        set(\.showCurrentInputSourceModifierCombo, \.showCurrentInputSourceModifierCombo)
        set(\.systemWideDefaultKeyboardId, \.systemWideDefaultKeyboardId)
        set(\.browserAddressDefaultKeyboardId, \.browserAddressDefaultKeyboardId)
        set(\.isEnableURLSwitchForSafari, \.isEnableURLSwitchForSafari)
        set(\.isEnableURLSwitchForSafariTechnologyPreview, \.isEnableURLSwitchForSafariTechnologyPreview)
        set(\.isEnableURLSwitchForChrome, \.isEnableURLSwitchForChrome)
        set(\.isEnableURLSwitchForChromium, \.isEnableURLSwitchForChromium)
        set(\.isEnableURLSwitchForArc, \.isEnableURLSwitchForArc)
        set(\.isEnableURLSwitchForEdge, \.isEnableURLSwitchForEdge)
        set(\.isEnableURLSwitchForBrave, \.isEnableURLSwitchForBrave)
        set(\.isEnableURLSwitchForBraveBeta, \.isEnableURLSwitchForBraveBeta)
        set(\.isEnableURLSwitchForBraveNightly, \.isEnableURLSwitchForBraveNightly)
        set(\.isEnableURLSwitchForVivaldi, \.isEnableURLSwitchForVivaldi)
        set(\.isEnableURLSwitchForOpera, \.isEnableURLSwitchForOpera)
        set(\.isEnableURLSwitchForThorium, \.isEnableURLSwitchForThorium)
        set(\.isEnableURLSwitchForFirefox, \.isEnableURLSwitchForFirefox)
        set(\.isEnableURLSwitchForFirefoxDeveloperEdition, \.isEnableURLSwitchForFirefoxDeveloperEdition)
        set(\.isEnableURLSwitchForFirefoxNightly, \.isEnableURLSwitchForFirefoxNightly)
        set(\.isEnableURLSwitchForZen, \.isEnableURLSwitchForZen)
        set(\.isEnableURLSwitchForDia, \.isEnableURLSwitchForDia)
        set(\.isEnableURLSwitchForHelium, \.isEnableURLSwitchForHelium)
        set(\.isEnableURLSwitchForComet, \.isEnableURLSwitchForComet)
        set(\.isEnableURLSwitchForAside, \.isEnableURLSwitchForAside)
        set(\.isEnableURLSwitchForWhale, \.isEnableURLSwitchForWhale)
        set(\.isEnableURLSwitchForEgoLite, \.isEnableURLSwitchForEgoLite)
        set(\.terminalRules, \.terminalRules)
        set(\.enabledTerminals, \.enabledTerminals)
        set(\.isShowCapsLockStatus, \.isShowCapsLockStatus)
        set(\.isKeepCapsLockIndicatorVisible, \.isKeepCapsLockIndicatorVisible)
        set(\.indicatorInfo, \.indicatorInfo)
        set(\.indicatorSize, \.indicatorSize)
        set(\.indicatorCustomSize, \.indicatorCustomSize)
        set(\.indicatorOpacity, \.indicatorOpacity)
        set(\.indicatorGlassStyle, \.indicatorGlassStyle)
        set(\.indicatorGlassTint, \.indicatorGlassTint)
        set(\.indicatorGlassCornerRoundness, \.indicatorGlassCornerRoundness)
        set(\.indicatorIconGlassCornerRoundness, \.indicatorIconGlassCornerRoundness)
        set(\.isIndicatorAlwaysActiveGlass, \.isIndicatorAlwaysActiveGlass)
        set(\.indicatorAnimationStyle, \.indicatorAnimationStyle)
        set(\.indicatorAnimationSpeed, \.indicatorAnimationSpeed)
        set(\.indicatorHideDelay, \.indicatorHideDelay)
        set(\.indicatorCapsLockGlassStyle, \.indicatorCapsLockGlassStyle)
        set(\.isAutoAppearanceMode, \.isAutoAppearanceMode)
        set(\.appearanceMode, \.appearanceMode)
        set(\.indicatorBackground, \.indicatorBackground)
        set(\.indicatorForgeground, \.indicatorForgeground)
        set(\.tryToDisplayIndicatorNearCursor, \.tryToDisplayIndicatorNearCursor)
        set(\.isEnableAlwaysOnIndicator, \.isEnableAlwaysOnIndicator)
        set(\.isAlwaysDisplayIndicatorNearMouse, \.isAlwaysDisplayIndicatorNearMouse)
        set(\.indicatorPosition, \.indicatorPosition)
        set(\.indicatorPositionAlignment, \.indicatorPositionAlignment)
        set(\.indicatorPositionSpacing, \.indicatorPositionSpacing)
        set(\.indicatorCustomSpacing, \.indicatorCustomSpacing)
        set(\.indicatorCaretPosition, \.indicatorCaretPosition)
    }
}

struct SettingsBackupAppRule: Codable {
    let bundleId: String?
    let bundleName: String?
    let createdAt: Date?
    let disabled: Bool?
    let doNotRestoreKeyboard: Bool?
    let doRestoreKeyboard: Bool?
    let forceEnglishPunctuation: Bool?
    let functionKeyModeRaw: String?
    let hideIndicator: Bool?
    let inputSourceId: String?
    let removed: Bool?
    let url: URL?

    init(_ rule: AppRule) {
        bundleId = rule.bundleId
        bundleName = rule.bundleName
        createdAt = rule.createdAt
        disabled = rule.disabled
        doNotRestoreKeyboard = rule.doNotRestoreKeyboard
        doRestoreKeyboard = rule.doRestoreKeyboard
        forceEnglishPunctuation = rule.forceEnglishPunctuation
        functionKeyModeRaw = rule.functionKeyModeRaw
        hideIndicator = rule.hideIndicator
        inputSourceId = rule.inputSourceId
        removed = rule.removed
        url = rule.url
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        bundleId = try container.decodeIfPresent(String.self, forKey: .bundleId)
        bundleName = try container.decodeIfPresent(String.self, forKey: .bundleName)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        disabled = try container.decodeIfPresent(Bool.self, forKey: .disabled)
        forceEnglishPunctuation = try container.decodeIfPresent(Bool.self, forKey: .forceEnglishPunctuation)
        functionKeyModeRaw = try container.decodeIfPresent(String.self, forKey: .functionKeyModeRaw)
        hideIndicator = try container.decodeIfPresent(Bool.self, forKey: .hideIndicator)
        inputSourceId = try container.decodeIfPresent(String.self, forKey: .inputSourceId)
        removed = try container.decodeIfPresent(Bool.self, forKey: .removed)
        url = try container.decodeIfPresent(URL.self, forKey: .url)

        let decodedDoNotRestoreKeyboard = try container.decodeIfPresent(Bool.self, forKey: .doNotRestoreKeyboard)
        let decodedDoRestoreKeyboard = try container.decodeIfPresent(Bool.self, forKey: .doRestoreKeyboard)

        if decodedDoNotRestoreKeyboard == nil,
           decodedDoRestoreKeyboard == nil,
           let strategy = try container.decodeIfPresent(KeyboardRestoreStrategy.self, forKey: .keyboardRestoreStrategy)
        {
            doNotRestoreKeyboard = strategy == .UseDefaultKeyboardInstead
            doRestoreKeyboard = strategy == .RestorePreviouslyUsedOne
        } else {
            doNotRestoreKeyboard = decodedDoNotRestoreKeyboard
            doRestoreKeyboard = decodedDoRestoreKeyboard
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encodeIfPresent(bundleId, forKey: .bundleId)
        try container.encodeIfPresent(bundleName, forKey: .bundleName)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(disabled, forKey: .disabled)
        try container.encodeIfPresent(doNotRestoreKeyboard, forKey: .doNotRestoreKeyboard)
        try container.encodeIfPresent(doRestoreKeyboard, forKey: .doRestoreKeyboard)
        try container.encodeIfPresent(forceEnglishPunctuation, forKey: .forceEnglishPunctuation)
        try container.encodeIfPresent(functionKeyModeRaw, forKey: .functionKeyModeRaw)
        try container.encodeIfPresent(hideIndicator, forKey: .hideIndicator)
        try container.encodeIfPresent(inputSourceId, forKey: .inputSourceId)
        try container.encodeIfPresent(removed, forKey: .removed)
        try container.encodeIfPresent(url, forKey: .url)
    }

    func insert(in context: NSManagedObjectContext) {
        let rule = AppRule(context: context)
        rule.bundleId = bundleId
        rule.bundleName = bundleName
        rule.createdAt = createdAt
        rule.disabled = disabled ?? false
        rule.forceEnglishPunctuation = forceEnglishPunctuation ?? false
        rule.functionKeyModeRaw = functionKeyModeRaw
        rule.hideIndicator = hideIndicator ?? false
        rule.inputSourceId = inputSourceId
        rule.doNotRestoreKeyboard = doNotRestoreKeyboard ?? false
        rule.doRestoreKeyboard = doRestoreKeyboard ?? false
        rule.removed = removed ?? false
        rule.url = url
    }

    private enum CodingKeys: String, CodingKey {
        case bundleId
        case bundleName
        case createdAt
        case disabled
        case doNotRestoreKeyboard
        case doRestoreKeyboard
        case forceEnglishPunctuation
        case functionKeyModeRaw
        case hideIndicator
        case inputSourceId
        case keyboardRestoreStrategy
        case removed
        case url
    }
}

struct SettingsBackupBrowserRule: Codable {
    let createdAt: Date?
    private let createdAtFraction: TimeInterval?
    let disabled: Bool?
    let forceEnglishPunctuation: Bool?
    let friendlyName: String?
    let functionKeyModeRaw: String?
    let hideIndicator: Bool?
    let inputSourceId: String?
    let isHostKeyboardOverride: Bool?
    let keyboardRestoreStrategyRaw: String?
    let sample: String?
    let typeValue: Int32?
    let value: String?

    init(_ rule: BrowserRule) {
        let timestamp = rule.createdAt?.timeIntervalSinceReferenceDate
        createdAt = timestamp.map { Date(timeIntervalSinceReferenceDate: $0.rounded(.down)) }
        createdAtFraction = timestamp.map { $0 - $0.rounded(.down) }
        disabled = rule.disabled
        forceEnglishPunctuation = rule.forceEnglishPunctuation
        friendlyName = rule.friendlyName
        functionKeyModeRaw = rule.functionKeyModeRaw
        hideIndicator = rule.hideIndicator
        inputSourceId = rule.inputSourceId
        isHostKeyboardOverride = rule.isHostKeyboardOverride
        keyboardRestoreStrategyRaw = rule.keyboardRestoreStrategyRaw
        sample = rule.sample
        typeValue = rule.typeValue
        value = rule.value
    }

    func insert(in context: NSManagedObjectContext) {
        let rule = BrowserRule(context: context)
        rule.createdAt = createdAt?.addingTimeInterval(createdAtFraction ?? 0)
        rule.disabled = disabled ?? false
        rule.forceEnglishPunctuation = forceEnglishPunctuation ?? false
        rule.friendlyName = friendlyName
        rule.functionKeyModeRaw = functionKeyModeRaw
        rule.hideIndicator = hideIndicator ?? false
        rule.inputSourceId = inputSourceId
        rule.isHostKeyboardOverride = isHostKeyboardOverride ?? false
        rule.keyboardRestoreStrategyRaw = keyboardRestoreStrategyRaw
        rule.sample = sample
        rule.typeValue = typeValue ?? BrowserRuleType.domainSuffix.rawValue
        rule.value = value
    }
}

struct SettingsBackupKeyboardConfig: Codable {
    let id: String?
    let textColorHex: String?
    let bgColorHex: String?

    init(_ config: KeyboardConfig) {
        id = config.id
        textColorHex = config.textColorHex
        bgColorHex = config.bgColorHex
    }

    func insert(in context: NSManagedObjectContext) {
        guard let id else { return }

        let config = KeyboardConfig(context: context)
        config.id = id
        config.textColorHex = textColorHex
        config.bgColorHex = bgColorHex
    }
}

struct SettingsBackupHotKeyGroup: Codable {
    let createdAt: Date?
    let id: String?
    let inputSourceIds: String?

    init(_ group: HotKeyGroup) {
        createdAt = group.createdAt
        id = group.id
        inputSourceIds = group.inputSourceIds
    }

    func insert(in context: NSManagedObjectContext) {
        guard let inputSourceIds = normalizedInputSourceIds else { return }

        let group = HotKeyGroup(context: context)
        group.createdAt = createdAt
        group.id = normalizedID ?? UUID().uuidString
        group.inputSourceIds = inputSourceIds
    }

    private var normalizedID: String? {
        guard let id, !id.isEmpty else { return nil }
        return id
    }

    private var normalizedInputSourceIds: String? {
        let identifiers = inputSourceIds?
            .components(separatedBy: HotKeyGroup.persistedIdentifierSeparator)
            .filter { !$0.isEmpty } ?? []

        guard !identifiers.isEmpty else { return nil }
        return identifiers.joined(separator: HotKeyGroup.persistedIdentifierSeparator)
    }
}

extension PreferencesVM {
    static func encodeSettingsBackup(_ backup: SettingsBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.outputFormatting.insert(.withoutEscapingSlashes)
        return try encoder.encode(backup)
    }

    func exportSettingsBackupData() throws -> Data {
        let backup = try makeSettingsBackup()
        return try Self.encodeSettingsBackup(backup)
    }

    func readSettingsBackup(from url: URL) throws -> SettingsBackup {
        let data = try Data(contentsOf: url)
        return try Self.decodeSettingsBackup(from: data)
    }

    static func decodeSettingsBackup(from data: Data) throws -> SettingsBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(SettingsBackup.self, from: data)
        try backup.validate()
        return backup
    }

    func importSettingsBackup(_ backup: SettingsBackup) throws {
        try importSettingsBackup(
            backup,
            scopes: Set(SettingsSyncScope.allCases),
            resetUndoHistory: true,
            onlyReplaceChangedRecords: false,
            notifyLocalChange: true
        )
    }

    func importSettingsBackup(
        _ backup: SettingsBackup,
        scopes: Set<SettingsSyncScope>,
        resetUndoHistory shouldResetUndoHistory: Bool = true,
        allowEnhancedMode: Bool = true,
        onlyReplaceChangedRecords: Bool = false,
        notifyLocalChange: Bool = false
    ) throws {
        try backup.validate()
        guard !scopes.isEmpty else { return }

        let includesRulesAndShortcuts = scopes.contains(.rulesAndShortcuts)
        var didReplaceRecords = false
        undoManager.disableUndoRegistration()
        defer {
            undoManager.enableUndoRegistration()
            if didReplaceRecords, shouldResetUndoHistory {
                resetUndoHistory()
            }
            if notifyLocalChange {
                localSettingsDidChange.send()
            }
        }

        if includesRulesAndShortcuts {
            let shouldReplaceRecords: Bool
            if onlyReplaceChangedRecords {
                let currentRecordsHash = try makeSettingsBackup().persistedRecordsHash()
                let incomingRecordsHash = try backup.persistedRecordsHash()
                shouldReplaceRecords = currentRecordsHash != incomingRecordsHash
            } else {
                shouldReplaceRecords = true
            }

            let shortcutNamesToReset = currentSettingsBackupShortcutNames()
                .union(backup.settingsBackupShortcutNames)

            if shouldReplaceRecords {
                try replacePersistedRecords(with: backup)
                didReplaceRecords = true
            }

            update { backup.preferences.apply(to: &$0, scopes: scopes, allowEnhancedMode: allowEnhancedMode) }
            migrateShortcutPreferencesIfNeed()

            resetKeyboardShortcuts(named: shortcutNamesToReset)
            applyKeyboardShortcuts(backup.keyboardShortcuts)

            if didReplaceRecords {
                mainStorage.refresh()
            }
            clearKeyboardCache()
            notifyRuntimeRulesChanged()
        } else {
            update { backup.preferences.apply(to: &$0, scopes: scopes, allowEnhancedMode: allowEnhancedMode) }
        }
    }

    func makeSettingsBackup() throws -> SettingsBackup {
        let appRules = try fetchAppRules()
        let browserRules = try fetchBrowserRules()
        let keyboardConfigs = try fetchKeyboardConfigs()
        let hotKeyGroups = try fetchHotKeyGroups()

        return SettingsBackup(
            app: .current,
            preferences: SettingsBackupPreferences(preferences),
            appRules: appRules.map(SettingsBackupAppRule.init),
            browserRules: browserRules.map(SettingsBackupBrowserRule.init),
            keyboardConfigs: keyboardConfigs.map(SettingsBackupKeyboardConfig.init),
            hotKeyGroups: hotKeyGroups.map(SettingsBackupHotKeyGroup.init),
            keyboardShortcuts: keyboardShortcuts(for: hotKeyGroups)
        )
    }
}

extension SettingsBackup {
    func merging(from source: SettingsBackup, scopes: Set<SettingsSyncScope>) -> SettingsBackup {
        let includesRulesAndShortcuts = scopes.contains(.rulesAndShortcuts)
        return SettingsBackup(
            schemaVersion: Self.currentSchemaVersion,
            app: source.app,
            exportedAt: source.exportedAt,
            preferences: preferences.merging(from: source.preferences, scopes: scopes),
            appRules: includesRulesAndShortcuts ? source.appRules : appRules,
            browserRules: includesRulesAndShortcuts ? source.browserRules : browserRules,
            keyboardConfigs: includesRulesAndShortcuts ? source.keyboardConfigs : keyboardConfigs,
            hotKeyGroups: includesRulesAndShortcuts ? source.hotKeyGroups : hotKeyGroups,
            keyboardShortcuts: includesRulesAndShortcuts ? source.keyboardShortcuts : keyboardShortcuts
        )
    }

    func effectiveImport(
        onto local: SettingsBackup,
        scopes: Set<SettingsSyncScope>,
        allowEnhancedMode: Bool = true
    ) -> SettingsBackup {
        let includesRulesAndShortcuts = scopes.contains(.rulesAndShortcuts)
        return SettingsBackup(
            schemaVersion: Self.currentSchemaVersion,
            app: local.app,
            exportedAt: local.exportedAt,
            preferences: local.preferences.mergingNonNil(
                from: preferences,
                scopes: scopes,
                allowEnhancedMode: allowEnhancedMode
            ),
            appRules: includesRulesAndShortcuts ? appRules : local.appRules,
            browserRules: includesRulesAndShortcuts ? browserRules : local.browserRules,
            keyboardConfigs: includesRulesAndShortcuts ? keyboardConfigs : local.keyboardConfigs,
            hotKeyGroups: includesRulesAndShortcuts ? hotKeyGroups : local.hotKeyGroups,
            keyboardShortcuts: includesRulesAndShortcuts ? keyboardShortcuts : local.keyboardShortcuts
        )
    }

    /// Computes a deterministic SHA-256 hash over semantic config fields,
    /// ignoring `app` and `exportedAt` metadata and `Set` iteration order.
    func semanticHash(scopes: Set<SettingsSyncScope> = Set(SettingsSyncScope.allCases)) throws -> String {
        let scoped: SettingsBackup
        if scopes.count == SettingsSyncScope.allCases.count {
            scoped = self
        } else {
            let empty = SettingsBackup(
                schemaVersion: schemaVersion,
                app: .unknown,
                exportedAt: Date(timeIntervalSince1970: 0),
                preferences: SettingsBackupPreferences(),
                appRules: [],
                browserRules: [],
                keyboardConfigs: [],
                hotKeyGroups: [],
                keyboardShortcuts: [:]
            )
            scoped = empty.merging(from: self, scopes: scopes)
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rawData = try encoder.encode(scoped)

        guard var jsonObject = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return rawData.sha256()
        }

        jsonObject.removeValue(forKey: "app")
        jsonObject.removeValue(forKey: "exportedAt")

        if var prefs = jsonObject["preferences"] as? [String: Any],
           let owners = prefs["shortcutOwnerIDs"] as? [String]
        {
            prefs["shortcutOwnerIDs"] = owners.sorted()
            jsonObject["preferences"] = prefs
        }

        let canonicalData = try JSONSerialization.data(
            withJSONObject: jsonObject,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        return canonicalData.sha256()
    }

    func persistedRecordsHash() throws -> String {
        struct PersistedRecordsPayload: Encodable {
            let appRules: [SettingsBackupAppRule]
            let browserRules: [SettingsBackupBrowserRule]
            let keyboardConfigs: [SettingsBackupKeyboardConfig]
            let hotKeyGroups: [SettingsBackupHotKeyGroup]
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = PersistedRecordsPayload(
            appRules: appRules,
            browserRules: browserRules,
            keyboardConfigs: keyboardConfigs,
            hotKeyGroups: hotKeyGroups
        )
        return try encoder.encode(payload).sha256()
    }
}

private extension PreferencesVM {
    func replacePersistedRecords(with backup: SettingsBackup) throws {
        let context = container.viewContext
        var result: Result<Void, Error> = .success(())

        context.performAndWait {
            do {
                try deleteSettingsBackupObjects(AppRule.fetchRequest(), in: context)
                try deleteSettingsBackupObjects(BrowserRule.fetchRequest(), in: context)
                try deleteSettingsBackupObjects(KeyboardConfig.fetchRequest(), in: context)
                try deleteSettingsBackupObjects(HotKeyGroup.fetchRequest(), in: context)

                backup.appRules.forEach { $0.insert(in: context) }
                backup.browserRules.forEach { $0.insert(in: context) }
                backup.keyboardConfigs.forEach { $0.insert(in: context) }
                backup.hotKeyGroups.forEach { $0.insert(in: context) }

                try context.save()
            } catch {
                context.rollback()
                result = .failure(error)
            }
        }

        try result.get()
    }

    func fetchAppRules() throws -> [AppRule] {
        let request = AppRule.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(key: "createdAt", ascending: true),
            NSSortDescriptor(key: "bundleId", ascending: true),
            NSSortDescriptor(key: "url", ascending: true),
        ]
        return try container.viewContext.fetch(request)
    }

    func fetchBrowserRules() throws -> [BrowserRule] {
        let request = BrowserRule.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(key: "createdAt", ascending: true),
            NSSortDescriptor(key: "value", ascending: true),
            NSSortDescriptor(key: "typeValue", ascending: true),
        ]
        return try container.viewContext.fetch(request)
    }

    func fetchKeyboardConfigs() throws -> [KeyboardConfig] {
        let request = KeyboardConfig.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: true)]
        return try container.viewContext.fetch(request)
    }

    func fetchHotKeyGroups() throws -> [HotKeyGroup] {
        let request = HotKeyGroup.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(key: "createdAt", ascending: true),
            NSSortDescriptor(key: "id", ascending: true),
            NSSortDescriptor(key: "inputSourceIds", ascending: true),
        ]
        return try container.viewContext.fetch(request)
    }

    func keyboardShortcuts(for hotKeyGroups: [HotKeyGroup]) -> [String: KeyboardShortcuts.Shortcut] {
        currentInputSourceShortcutNames()
            .union(hotKeyGroups.compactMap(\.id))
            .union([
                PreferencesVM.functionKeysToggleShortcutId,
                PreferencesVM.showCurrentInputSourceShortcutId,
            ])
            .reduce(into: [:]) { result, name in
                guard let shortcut = KeyboardShortcuts.getShortcut(for: KeyboardShortcuts.Name(name)) else { return }
                result[name] = shortcut
            }
    }

    func currentSettingsBackupShortcutNames() -> Set<String> {
        currentInputSourceShortcutNames()
            .union(getHotKeyGroups().compactMap(\.id))
            .union([
                PreferencesVM.functionKeysToggleShortcutId,
                PreferencesVM.showCurrentInputSourceShortcutId,
            ])
    }

    func currentInputSourceShortcutNames() -> Set<String> {
        Set(InputSource.sources.map(\.persistentIdentifier))
    }

    func resetKeyboardShortcuts(named names: Set<String>) {
        KeyboardShortcuts.reset(names.sorted().map { KeyboardShortcuts.Name($0) })
    }

    func applyKeyboardShortcuts(_ shortcuts: [String: KeyboardShortcuts.Shortcut]) {
        for (name, shortcut) in shortcuts where !name.isEmpty {
            KeyboardShortcuts.setShortcut(shortcut, for: KeyboardShortcuts.Name(name))
        }
    }
}

private extension SettingsBackup {
    var settingsBackupShortcutNames: Set<String> {
        Set(keyboardShortcuts.keys)
            .union(hotKeyGroups.compactMap(\.id))
            .union([
                PreferencesVM.functionKeysToggleShortcutId,
                PreferencesVM.showCurrentInputSourceShortcutId,
            ])
    }
}

private func deleteSettingsBackupObjects<T: NSManagedObject>(
    _ request: NSFetchRequest<T>,
    in context: NSManagedObjectContext
) throws {
    for object in try context.fetch(request) {
        context.delete(object)
    }
}
