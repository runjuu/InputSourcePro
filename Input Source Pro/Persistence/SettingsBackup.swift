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
    var preferences: SettingsBackupPreferences
    let appRules: [SettingsBackupAppRule]
    let browserRules: [SettingsBackupBrowserRule]
    let keyboardConfigs: [SettingsBackupKeyboardConfig]
    private(set) var hotKeyGroups: [SettingsBackupHotKeyGroup]
    private(set) var keyboardShortcuts: [String: KeyboardShortcuts.Shortcut]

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

    @MainActor
    mutating func prepareForSync(scopes: Set<SettingsSyncScope>) throws {
        guard scopes.contains(.rulesAndShortcuts) else { return }

        func hasValue(_ value: String?) -> Bool {
            value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }

        guard appRules.allSatisfy({
            hasValue($0.bundleId) && $0.bundleName != nil && $0.createdAt != nil && $0.url != nil
        }), browserRules.allSatisfy({ hasValue($0.value) }),
            preferences.terminalRules?.allSatisfy({ !$0.normalizedProgram.isEmpty }) != false,
            keyboardConfigs.allSatisfy({ hasValue($0.id) }),
            keyboardShortcuts.keys.allSatisfy({ hasValue($0) })
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        var occurrences: [String: Int] = [:]
        for index in hotKeyGroups.indices {
            try hotKeyGroups[index].normalizeForSync(occurrences: &occurrences)
        }

        let normalize = PreferencesVM.inputSourceShortcutPreferenceKeyNormalizer()
        preferences.normalizeInputSourceMappings(using: normalize)
        keyboardShortcuts = PreferencesVM.normalizedInputSourceShortcutMapping(keyboardShortcuts, normalizeKey: normalize)
        if let owners = preferences.shortcutOwnerIDs {
            preferences.shortcutOwnerIDs = Set(owners.map(normalize))
        }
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

    init(_ preferences: Preferences, forSync: Bool = false) {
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
        if forSync {
            terminalRules?.removeAll { $0.normalizedProgram.isEmpty }
        }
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

    @MainActor
    mutating func normalizeInputSourceMappings(using normalize: (String) -> String) {
        func normalized<Value>(_ mapping: [String: Value]?) -> [String: Value]? {
            mapping.map { PreferencesVM.normalizedInputSourceShortcutMapping($0, normalizeKey: normalize) }
        }
        shortcutModeInputSourceMapping = normalized(shortcutModeInputSourceMapping)
        singleModifierTriggerInputSourceMapping = normalized(singleModifierTriggerInputSourceMapping)
        singleModifierInputSourceMapping = normalized(singleModifierInputSourceMapping)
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
            result.copyFields(for: scope, from: source, includingNil: true)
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
            result.copyFields(for: scope, from: source, includingNil: false)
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

    fileprivate var inputSourceRules: Self {
        var rules = Self()
        rules.copyFields(for: .rulesAndShortcuts, from: self, includingNil: true, includingShortcuts: false)
        return rules
    }

    private mutating func copyFields(
        for scope: SettingsSyncScope,
        from source: Self,
        includingNil: Bool,
        includingShortcuts: Bool = true
    ) {
        func copy<Value>(_ path: WritableKeyPath<Self, Value?>) {
            let value = source[keyPath: path]
            if includingNil || value != nil {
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

            guard includingShortcuts else { return }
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

private func backupTimestamp(_ date: Date?) -> (Date?, TimeInterval?) {
    guard let timestamp = date?.timeIntervalSinceReferenceDate else { return (nil, nil) }
    let seconds = timestamp.rounded(.down)
    return (Date(timeIntervalSinceReferenceDate: seconds), timestamp == seconds ? nil : timestamp - seconds)
}

struct SettingsBackupAppRule: Codable, Equatable {
    let bundleId: String?
    let bundleName: String?
    let createdAt: Date?
    private var createdAtFraction: TimeInterval?
    private(set) var disabled: Bool?
    private(set) var doNotRestoreKeyboard: Bool?
    private(set) var doRestoreKeyboard: Bool?
    private(set) var forceEnglishPunctuation: Bool?
    let functionKeyModeRaw: String?
    private(set) var hideIndicator: Bool?
    let inputSourceId: String?
    private(set) var removed: Bool?
    let url: URL?

    fileprivate var sortKey: (Date, TimeInterval, String, String) {
        (createdAt ?? .distantPast, createdAtFraction ?? 0, bundleId ?? "", url?.absoluteString ?? "")
    }

    fileprivate var normalizedForImport: Self {
        var rule = self
        if createdAtFraction == 0 {
            rule.createdAtFraction = nil
        }
        rule.disabled = disabled ?? false
        rule.doNotRestoreKeyboard = doNotRestoreKeyboard ?? false
        rule.doRestoreKeyboard = doRestoreKeyboard ?? false
        rule.forceEnglishPunctuation = forceEnglishPunctuation ?? false
        rule.hideIndicator = hideIndicator ?? false
        rule.removed = removed ?? false
        return rule
    }

    init(_ rule: AppRule) {
        bundleId = rule.bundleId
        bundleName = rule.bundleName
        (createdAt, createdAtFraction) = backupTimestamp(rule.createdAt)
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
        createdAtFraction = try container.decodeIfPresent(TimeInterval.self, forKey: .createdAtFraction)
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
        try container.encodeIfPresent(createdAtFraction, forKey: .createdAtFraction)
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
        rule.createdAt = createdAt?.addingTimeInterval(createdAtFraction ?? 0)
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
        case createdAtFraction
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

struct SettingsBackupBrowserRule: Codable, Equatable {
    let createdAt: Date?
    private var createdAtFraction: TimeInterval?
    private(set) var disabled: Bool?
    private(set) var forceEnglishPunctuation: Bool?
    let friendlyName: String?
    let functionKeyModeRaw: String?
    private(set) var hideIndicator: Bool?
    let inputSourceId: String?
    private(set) var isHostKeyboardOverride: Bool?
    let keyboardRestoreStrategyRaw: String?
    let sample: String?
    private(set) var typeValue: Int32?
    let value: String?

    fileprivate var sortKey: (Date, TimeInterval, String, Int32) {
        (createdAt ?? .distantPast, createdAtFraction ?? 0, value ?? "", typeValue ?? BrowserRuleType.domainSuffix.rawValue)
    }

    fileprivate var normalizedForImport: Self {
        var rule = self
        if createdAtFraction == 0 {
            rule.createdAtFraction = nil
        }
        rule.disabled = disabled ?? false
        rule.forceEnglishPunctuation = forceEnglishPunctuation ?? false
        rule.hideIndicator = hideIndicator ?? false
        rule.isHostKeyboardOverride = isHostKeyboardOverride ?? false
        rule.typeValue = typeValue ?? BrowserRuleType.domainSuffix.rawValue
        return rule
    }

    init(_ rule: BrowserRule) {
        (createdAt, createdAtFraction) = backupTimestamp(rule.createdAt)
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

struct SettingsBackupKeyboardConfig: Codable, Equatable {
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

struct SettingsBackupHotKeyGroup: Codable, Equatable {
    let createdAt: Date?
    private let createdAtFraction: TimeInterval?
    private(set) var id: String?
    private(set) var inputSourceIds: String?

    fileprivate var sortKey: (Date, TimeInterval, String, String) {
        (createdAt ?? .distantPast, createdAtFraction ?? 0, id ?? "", inputSourceIds ?? "")
    }

    init(_ group: HotKeyGroup) {
        (createdAt, createdAtFraction) = backupTimestamp(group.createdAt)
        id = group.id
        inputSourceIds = group.inputSourceIds
    }

    fileprivate mutating func normalizeForSync(occurrences: inout [String: Int]) throws {
        let sources = inputSourceIdentifiers
        guard !sources.isEmpty, sources.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let identifiers = sources.joined(separator: HotKeyGroup.persistedIdentifierSeparator)
        inputSourceIds = identifiers
        guard normalizedID == nil else { return }
        let occurrence = occurrences[identifiers, default: 0]
        occurrences[identifiers] = occurrence + 1
        id = "synced-group-" + "\(occurrence):\(identifiers)".sha256()
    }

    func insert(in context: NSManagedObjectContext) {
        let sources = inputSourceIdentifiers
        guard !sources.isEmpty else { return }

        let group = HotKeyGroup(context: context)
        group.createdAt = createdAt?.addingTimeInterval(createdAtFraction ?? 0)
        group.id = normalizedID ?? UUID().uuidString
        group.updatePersistedInputSourceIdentifiers(sources)
    }

    private var normalizedID: String? {
        guard let id, !id.isEmpty else { return nil }
        return id
    }

    private var inputSourceIdentifiers: [String] {
        inputSourceIds?
            .components(separatedBy: HotKeyGroup.persistedIdentifierSeparator)
            .filter { !$0.isEmpty } ?? []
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
        previouslySyncedShortcutIDs: Set<String> = [],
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
            let current = onlyReplaceChangedRecords ? try makeSettingsBackup(forSync: true) : nil
            let changes = SettingsRecordChanges(from: current, to: backup.inExportOrder)
            let shortcutNamesToReset = currentSettingsBackupShortcutNames()
                .union(backup.settingsBackupShortcutNames)
                .union(previouslySyncedShortcutIDs)

            if changes.hasChanges {
                try replacePersistedRecords(with: backup, changes: changes, keepingDrafts: onlyReplaceChangedRecords)
                didReplaceRecords = true
            }

            let previousRules = SettingsBackupPreferences(preferences).inputSourceRules
            update { backup.preferences.apply(to: &$0, scopes: scopes, allowEnhancedMode: allowEnhancedMode) }
            migrateShortcutPreferencesIfNeed()

            resetKeyboardShortcuts(named: shortcutNamesToReset)
            applyKeyboardShortcuts(backup.keyboardShortcuts)

            if didReplaceRecords {
                mainStorage.refresh()
            }
            if changes.appRules || changes.browserRules || previousRules != SettingsBackupPreferences(preferences).inputSourceRules {
                clearKeyboardCache()
            }
            notifyRuntimeRulesChanged()
        } else {
            update { backup.preferences.apply(to: &$0, scopes: scopes, allowEnhancedMode: allowEnhancedMode) }
        }
    }

    func makeSettingsBackup(forSync: Bool = false) throws -> SettingsBackup {
        let context = container.viewContext
        let hotKeyGroups = try context.fetch(HotKeyGroup.fetchRequest())
        let browserRules = try context.fetch(BrowserRule.fetchRequest())
            .filter { !forSync || !$0.isDraft }

        return try SettingsBackup(
            app: .current,
            preferences: SettingsBackupPreferences(preferences, forSync: forSync),
            appRules: context.fetch(AppRule.fetchRequest()).map(SettingsBackupAppRule.init),
            browserRules: browserRules.map(SettingsBackupBrowserRule.init),
            keyboardConfigs: context.fetch(KeyboardConfig.fetchRequest()).map(SettingsBackupKeyboardConfig.init),
            hotKeyGroups: hotKeyGroups.map(SettingsBackupHotKeyGroup.init),
            keyboardShortcuts: keyboardShortcuts(for: hotKeyGroups)
        ).inExportOrder
    }
}

extension SettingsBackup {
    fileprivate var inExportOrder: SettingsBackup {
        SettingsBackup(
            schemaVersion: schemaVersion,
            app: app,
            exportedAt: exportedAt,
            preferences: preferences,
            appRules: appRules.map(\.normalizedForImport).sorted { $0.sortKey < $1.sortKey },
            browserRules: browserRules.map(\.normalizedForImport).sorted { $0.sortKey < $1.sortKey },
            keyboardConfigs: keyboardConfigs.sorted { ($0.id ?? "") < ($1.id ?? "") },
            hotKeyGroups: hotKeyGroups.sorted { $0.sortKey < $1.sortKey },
            keyboardShortcuts: keyboardShortcuts
        )
    }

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
        var effectivePreferences = local.preferences.mergingNonNil(
            from: preferences,
            scopes: scopes,
            allowEnhancedMode: allowEnhancedMode
        )
        if includesRulesAndShortcuts, preferences.shortcutOwnerIDs == nil {
            effectivePreferences.shortcutOwnerIDs = local.preferences.shortcutOwnerIDs
        }
        return SettingsBackup(
            schemaVersion: Self.currentSchemaVersion,
            app: local.app,
            exportedAt: local.exportedAt,
            preferences: effectivePreferences,
            appRules: includesRulesAndShortcuts ? appRules : local.appRules,
            browserRules: includesRulesAndShortcuts ? browserRules : local.browserRules,
            keyboardConfigs: includesRulesAndShortcuts ? keyboardConfigs : local.keyboardConfigs,
            hotKeyGroups: includesRulesAndShortcuts ? hotKeyGroups : local.hotKeyGroups,
            keyboardShortcuts: includesRulesAndShortcuts ? keyboardShortcuts : local.keyboardShortcuts
        )
    }

    func semanticHash(scopes: Set<SettingsSyncScope> = Set(SettingsSyncScope.allCases)) throws -> String {
        var scoped: SettingsBackup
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
        if scoped.preferences.isAutoAppearanceMode == true {
            scoped.preferences.appearanceMode = nil
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rawData = try encoder.encode(scoped.inExportOrder)

        guard var jsonObject = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return rawData.sha256()
        }

        jsonObject.removeValue(forKey: "app")
        jsonObject.removeValue(forKey: "exportedAt")

        if var prefs = jsonObject["preferences"] as? [String: Any] {
            if let owners = prefs["shortcutOwnerIDs"] as? [String] {
                prefs["shortcutOwnerIDs"] = owners.sorted()
            }
            if var rules = prefs["terminalRules"] as? [[String: Any]] {
                for index in rules.indices {
                    rules[index].removeValue(forKey: "id")
                    rules[index].removeValue(forKey: "createdAt")
                }
                prefs["terminalRules"] = rules
            }
            jsonObject["preferences"] = prefs
        }

        let canonicalData = try JSONSerialization.data(
            withJSONObject: jsonObject,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        return canonicalData.sha256()
    }
}

private struct SettingsRecordChanges {
    let appRules: Bool
    let browserRules: Bool
    let keyboardConfigs: Bool
    let hotKeyGroups: Bool

    var hasChanges: Bool {
        appRules || browserRules || keyboardConfigs || hotKeyGroups
    }

    init(from current: SettingsBackup?, to incoming: SettingsBackup) {
        appRules = current?.appRules != incoming.appRules
        browserRules = current?.browserRules != incoming.browserRules
        keyboardConfigs = current?.keyboardConfigs != incoming.keyboardConfigs
        hotKeyGroups = current?.hotKeyGroups != incoming.hotKeyGroups
    }
}

private extension BrowserRule {
    var isDraft: Bool {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
    }
}

private extension PreferencesVM {
    func replacePersistedRecords(with backup: SettingsBackup, changes: SettingsRecordChanges, keepingDrafts: Bool) throws {
        let context = container.viewContext
        var result: Result<Void, Error> = .success(())

        context.performAndWait {
            do {
                if changes.appRules {
                    try deleteSettingsBackupObjects(AppRule.fetchRequest(), in: context)
                    backup.appRules.forEach { $0.insert(in: context) }
                }
                if changes.browserRules {
                    for rule in try context.fetch(BrowserRule.fetchRequest()) where !keepingDrafts || !rule.isDraft {
                        context.delete(rule)
                    }
                    backup.browserRules.forEach { $0.insert(in: context) }
                }
                if changes.keyboardConfigs {
                    try deleteSettingsBackupObjects(KeyboardConfig.fetchRequest(), in: context)
                    backup.keyboardConfigs.forEach { $0.insert(in: context) }
                }
                if changes.hotKeyGroups {
                    try deleteSettingsBackupObjects(HotKeyGroup.fetchRequest(), in: context)
                    backup.hotKeyGroups.forEach { $0.insert(in: context) }
                }

                try context.save()
            } catch {
                context.rollback()
                result = .failure(error)
            }
        }

        try result.get()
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
