import Carbon
import Combine
import CoreData
import KeyboardShortcuts
import XCTest
@testable import Input_Source_Pro

@MainActor
final class SettingsSyncTests: XCTestCase {
    private var tempDirectory: URL!
    private var defaultsSuiteName: String!
    private var syncDefaults: UserDefaults!
    private var shortcutDefaultsSuiteName: String!
    private var shortcutDefaults: UserDefaults!
    private var savedStandardPreferences: [String: Any?] = [:]
    private var savedStandardShortcutEntries: [String: Any] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputSourcePro-SettingsSyncTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        defaultsSuiteName = "pro.inputsource.tests.sync.\(UUID().uuidString)"
        syncDefaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuiteName))
        syncDefaults.removePersistentDomain(forName: defaultsSuiteName)

        shortcutDefaultsSuiteName = "pro.inputsource.tests.shortcuts.\(UUID().uuidString)"
        shortcutDefaults = try XCTUnwrap(UserDefaults(suiteName: shortcutDefaultsSuiteName))
        shortcutDefaults.removePersistentDomain(forName: shortcutDefaultsSuiteName)

        let prefKeys = Mirror(reflecting: SettingsBackupPreferences()).children.compactMap { $0.label }
            .map { $0 == "isEnhancedModeEnabled" ? "isDetectSpotlightLikeApp" : $0 }
        savedStandardPreferences = Dictionary(
            uniqueKeysWithValues: prefKeys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        )

        if let bundleId = Bundle.main.bundleIdentifier,
           let domain = UserDefaults.standard.persistentDomain(forName: bundleId)
        {
            savedStandardShortcutEntries = domain.filter { $0.key.hasPrefix("KeyboardShortcuts_") }
        } else {
            savedStandardShortcutEntries = UserDefaults.standard.dictionaryRepresentation()
                .filter { $0.key.hasPrefix("KeyboardShortcuts_") }
        }
    }

    override func tearDownWithError() throws {
        KeyboardShortcuts.removeAllHandlers()

        for (key, value) in savedStandardPreferences {
            if let value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        savedStandardPreferences.removeAll()

        let currentShortcutKeys = Set(
            UserDefaults.standard.dictionaryRepresentation().keys
                .filter { $0.hasPrefix("KeyboardShortcuts_") }
        )
        for key in currentShortcutKeys where savedStandardShortcutEntries[key] == nil {
            UserDefaults.standard.removeObject(forKey: key)
        }
        for (key, value) in savedStandardShortcutEntries {
            UserDefaults.standard.set(value, forKey: key)
        }
        savedStandardShortcutEntries.removeAll()

        if let defaultsSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuiteName)
        }
        if let shortcutDefaultsSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: shortcutDefaultsSuiteName)
        }
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        try super.tearDownWithError()
    }

    private func makePreferencesVM() throws -> PreferencesVM {
        let container = NSPersistentContainer(
            name: "Main",
            managedObjectModel: PreferencesVM.managedObjectModel
        )
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]

        var loadError: Error?
        container.loadPersistentStores { _, error in
            loadError = error
        }
        if let loadError {
            throw loadError
        }

        let vm = PreferencesVM(permissionsVM: PermissionsVM(), container: container)
        vm.resetUndoHistory()
        return vm
    }

    private func makeSyncManager(
        for vm: PreferencesVM,
        homeDirectory: String? = nil,
        debounceInterval: TimeInterval = 0.05,
        incomingDebounceInterval: TimeInterval = 0.05,
        isAccessibilityGrantedProvider: (() -> Bool)? = nil,
        onAfterImport: (() -> Void)? = nil
    ) -> SettingsSyncManager {
        SettingsSyncManager(
            preferencesVM: vm,
            userDefaults: syncDefaults,
            shortcutUserDefaults: shortcutDefaults,
            homeDirectory: homeDirectory ?? NSHomeDirectory(),
            debounceInterval: debounceInterval,
            incomingDebounceInterval: incomingDebounceInterval,
            fallbackCheckInterval: nil,
            isAccessibilityGrantedProvider: isAccessibilityGrantedProvider,
            onAfterImport: onAfterImport
        )
    }

    private func waitUntil(
        timeout: TimeInterval = 3.0,
        pollInterval: TimeInterval = 0.02,
        condition: @escaping () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return
            }
            RunLoop.main.run(until: Date().addingTimeInterval(pollInterval))
        }
    }

    func testNormalizeConfigURLHandlesFoldersJSONFilesAndExtensions() throws {
        let existingFolder = tempDirectory.appendingPathComponent("dotfiles", isDirectory: true)
        try FileManager.default.createDirectory(at: existingFolder, withIntermediateDirectories: true)
        XCTAssertEqual(
            SettingsSyncManager.normalizeConfigURL(existingFolder),
            existingFolder.standardizedFileURL.appendingPathComponent("settings.json")
        )

        let existingJSON = existingFolder.appendingPathComponent("custom.json")
        try Data("{}".utf8).write(to: existingJSON)
        XCTAssertEqual(
            SettingsSyncManager.normalizeConfigURL(existingJSON),
            existingJSON.standardizedFileURL
        )

        let futureJSON = existingFolder.appendingPathComponent("MyConfig.JSON")
        XCTAssertEqual(
            SettingsSyncManager.normalizeConfigURL(futureJSON),
            futureJSON.standardizedFileURL
        )

        let futureFolderWithSlash = tempDirectory.appendingPathComponent("new-folder", isDirectory: true)
        XCTAssertEqual(
            SettingsSyncManager.normalizeConfigURL(futureFolderWithSlash),
            futureFolderWithSlash.standardizedFileURL.appendingPathComponent("settings.json")
        )

        let futureFolderWithoutExtension = tempDirectory.appendingPathComponent("inputsourcepro")
        XCTAssertEqual(
            SettingsSyncManager.normalizeConfigURL(futureFolderWithoutExtension),
            futureFolderWithoutExtension.standardizedFileURL.appendingPathComponent("settings.json")
        )
    }

    func testEverySettingsBackupPreferenceFieldBelongsToExactlyOneScope() throws {
        let baseline = SettingsBackupPreferences()
        var mutated = SettingsBackupPreferences()
        mutated.isLaunchAtLogin = true
        mutated.isShowIconInMenuBar = false
        mutated.appIconChoice = .liquidGlass
        mutated.isEnhancedModeEnabled = true
        mutated.isCJKVFixEnabled = true
        mutated.cJKVFixStrategy = .directActivation
        mutated.isActiveWhenLongpressLeftMouse = false
        mutated.isActiveWhenSwitchApp = false
        mutated.isHideWhenSwitchAppWithForceKeyboard = true
        mutated.isActiveWhenSwitchInputSource = false
        mutated.isActiveWhenFocusedElementChanges = false
        mutated.isRestorePreviouslyUsedInputSource = true
        mutated.isFunctionKeysEnabled = false
        mutated.shortcutOwnerIDs = ["owner-1"]
        mutated.shortcutTriggerMode = .singleModifier
        mutated.singleModifierTrigger = .doublePress
        mutated.shortcutModeInputSourceMapping = ["a": .singleModifier]
        mutated.shortcutModeGroupMapping = ["g": .singleModifier]
        mutated.singleModifierTriggerInputSourceMapping = ["a": .doublePress]
        mutated.singleModifierTriggerGroupMapping = ["g": .doublePress]
        mutated.singleModifierInputSourceMapping = ["a": ModifierCombo(keys: [.leftOption])]
        mutated.singleModifierGroupMapping = ["g": ModifierCombo(keys: [.rightShift])]
        mutated.functionKeysToggleShortcutMode = .singleModifier
        mutated.functionKeysToggleSingleModifierTrigger = .doublePress
        mutated.functionKeysToggleModifierCombo = ModifierCombo(keys: [.leftCommand])
        mutated.showCurrentInputSourceShortcutMode = .singleModifier
        mutated.showCurrentInputSourceSingleModifierTrigger = .doublePress
        mutated.showCurrentInputSourceModifierCombo = ModifierCombo(keys: [.rightOption])
        mutated.systemWideDefaultKeyboardId = "com.apple.keylayout.ABC"
        mutated.browserAddressDefaultKeyboardId = "com.apple.keylayout.US"
        mutated.isEnableURLSwitchForSafari = true
        mutated.isEnableURLSwitchForSafariTechnologyPreview = true
        mutated.isEnableURLSwitchForChrome = true
        mutated.isEnableURLSwitchForChromium = true
        mutated.isEnableURLSwitchForArc = true
        mutated.isEnableURLSwitchForEdge = true
        mutated.isEnableURLSwitchForBrave = true
        mutated.isEnableURLSwitchForBraveBeta = true
        mutated.isEnableURLSwitchForBraveNightly = true
        mutated.isEnableURLSwitchForVivaldi = true
        mutated.isEnableURLSwitchForOpera = true
        mutated.isEnableURLSwitchForThorium = true
        mutated.isEnableURLSwitchForFirefox = true
        mutated.isEnableURLSwitchForFirefoxDeveloperEdition = true
        mutated.isEnableURLSwitchForFirefoxNightly = true
        mutated.isEnableURLSwitchForZen = true
        mutated.isEnableURLSwitchForDia = true
        mutated.isEnableURLSwitchForHelium = true
        mutated.isEnableURLSwitchForComet = true
        mutated.isEnableURLSwitchForAside = true
        mutated.isEnableURLSwitchForWhale = true
        mutated.isEnableURLSwitchForEgoLite = true
        mutated.terminalRules = [TerminalRule(program: "vim", inputSourceId: "abc")]
        mutated.enabledTerminals = ["com.apple.Terminal"]
        mutated.isShowCapsLockStatus = false
        mutated.isKeepCapsLockIndicatorVisible = true
        mutated.indicatorInfo = .iconOnly
        mutated.indicatorSize = .large
        mutated.indicatorCustomSize = 28
        mutated.indicatorOpacity = 0.65
        mutated.indicatorGlassStyle = .regular
        mutated.indicatorGlassTint = 0.8
        mutated.indicatorGlassCornerRoundness = 0.25
        mutated.indicatorIconGlassCornerRoundness = 0.75
        mutated.isIndicatorAlwaysActiveGlass = false
        mutated.indicatorAnimationStyle = .fade
        mutated.indicatorAnimationSpeed = 1.5
        mutated.indicatorHideDelay = 2.0
        mutated.indicatorCapsLockGlassStyle = .separated
        mutated.isAutoAppearanceMode = false
        mutated.appearanceMode = .light
        mutated.indicatorBackground = IndicatorColor(light: .white, dark: .black)
        mutated.indicatorForgeground = IndicatorColor(light: .black, dark: .white)
        mutated.tryToDisplayIndicatorNearCursor = false
        mutated.isEnableAlwaysOnIndicator = true
        mutated.isAlwaysDisplayIndicatorNearMouse = true
        mutated.indicatorPosition = .screenCorner
        mutated.indicatorPositionAlignment = .topLeft
        mutated.indicatorPositionSpacing = .l
        mutated.indicatorCustomSpacing = 0.1
        mutated.indicatorCaretPosition = .below

        for child in Mirror(reflecting: mutated).children {
            let label = try XCTUnwrap(child.label)
            let inner = Mirror(reflecting: child.value)
            XCTAssertFalse(inner.children.isEmpty, "Expected \(label) to be populated in mutated test fixture")
        }

        let combined = baseline.merging(from: mutated, scopes: Set(SettingsSyncScope.allCases))
        XCTAssertEqual(combined, mutated)

        let jsonBaseline = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(baseline)
        ) as! [String: Any]
        var seenKeys = Set<String>()

        for scope in SettingsSyncScope.allCases {
            let single = baseline.merging(from: mutated, scopes: [scope])
            let jsonSingle = try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(single)
            ) as! [String: Any]
            let scopeKeys = Set(jsonSingle.keys).subtracting(jsonBaseline.keys)
            XCTAssertTrue(
                seenKeys.isDisjoint(with: scopeKeys),
                "Duplicate scope assignment for keys: \(seenKeys.intersection(scopeKeys))"
            )
            seenKeys.formUnion(scopeKeys)
        }

        let allMutatedJSON = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(mutated)
        ) as! [String: Any]
        XCTAssertEqual(seenKeys, Set(allMutatedJSON.keys))
    }

    func testSemanticHashIgnoresMetadataAndSetOrderAndJSONIsPrettySorted() throws {
        let vm = try makePreferencesVM()
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.72
            $0.shortcutOwnerIDs = ["b-id", "a-id", "c-id"]
            $0.isShowIconInMenuBar = false
        }

        var backup1 = try vm.makeSettingsBackup()
        var prefs2 = backup1.preferences
        prefs2.shortcutOwnerIDs = ["c-id", "a-id", "b-id"]
        let backup2 = SettingsBackup(
            schemaVersion: backup1.schemaVersion,
            app: SettingsBackupApp(bundleIdentifier: "other.bundle", shortVersion: "9.9.9", buildVersion: 9999),
            exportedAt: Date(timeIntervalSince1970: 1_700_000_000),
            preferences: prefs2,
            appRules: backup1.appRules,
            browserRules: backup1.browserRules,
            keyboardConfigs: backup1.keyboardConfigs,
            hotKeyGroups: backup1.hotKeyGroups,
            keyboardShortcuts: backup1.keyboardShortcuts
        )
        backup1 = SettingsBackup(
            schemaVersion: backup1.schemaVersion,
            app: SettingsBackupApp(bundleIdentifier: "com.runjuu.Input-Source-Pro", shortVersion: "1.0.0", buildVersion: 1),
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            preferences: backup1.preferences,
            appRules: backup1.appRules,
            browserRules: backup1.browserRules,
            keyboardConfigs: backup1.keyboardConfigs,
            hotKeyGroups: backup1.hotKeyGroups,
            keyboardShortcuts: backup1.keyboardShortcuts
        )

        XCTAssertEqual(try backup1.semanticHash(), try backup2.semanticHash())

        let encoded = try PreferencesVM.encodeSettingsBackup(backup1)
        let decoded = try PreferencesVM.decodeSettingsBackup(from: encoded)
        XCTAssertEqual(try decoded.semanticHash(), try backup1.semanticHash())

        let jsonString = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertTrue(jsonString.contains("\n  \"appRules\""))
        let appIndex = try XCTUnwrap(jsonString.range(of: "\"app\"")?.lowerBound)
        let appRulesIndex = try XCTUnwrap(jsonString.range(of: "\"appRules\"")?.lowerBound)
        let exportedIndex = try XCTUnwrap(jsonString.range(of: "\"exportedAt\"")?.lowerBound)
        XCTAssertLessThan(appIndex, appRulesIndex)
        XCTAssertLessThan(appRulesIndex, exportedIndex)
    }

    func testInitialLinkCreateNewAndUnchangedStateDoesNotRewriteFile() throws {
        let vm = try makePreferencesVM()
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: targetURL, resolution: .createNew)

        XCTAssertEqual(sync.fileURL, targetURL.standardizedFileURL)
        XCTAssertEqual(sync.status.shortLabel, "Synced".i18n())
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetURL.path))

        let original = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        let touchedBackup = SettingsBackup(
            schemaVersion: original.schemaVersion,
            app: SettingsBackupApp(bundleIdentifier: "other.app", shortVersion: "99.0", buildVersion: 99),
            exportedAt: Date(timeIntervalSince1970: 1_600_000_000),
            preferences: original.preferences,
            appRules: original.appRules,
            browserRules: original.browserRules,
            keyboardConfigs: original.keyboardConfigs,
            hotKeyGroups: original.hotKeyGroups,
            keyboardShortcuts: original.keyboardShortcuts
        )
        let touchedData = try PreferencesVM.encodeSettingsBackup(touchedBackup)
        try touchedData.write(to: targetURL, options: .atomic)

        sync.performIncomingSync()
        XCTAssertEqual(try Data(contentsOf: targetURL), touchedData)

        sync.flushOutgoingSync()
        XCTAssertEqual(try Data(contentsOf: targetURL), touchedData)
    }

    func testScopedIncomingSyncPreservesDisabledScopesAndUndoHistory() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        vm.update(undoable: false) {
            $0.isCJKVFixEnabled = false
            $0.isLaunchAtLogin = false
            $0.isShowIconInMenuBar = true
            $0.indicatorOpacity = 0.9
            $0.isEnableURLSwitchForSafari = false
        }
        let localRule = AppRule(context: vm.container.viewContext)
        localRule.bundleId = "com.local.app"
        localRule.bundleName = "Local App"
        localRule.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        localRule.url = URL(fileURLWithPath: "/Applications/Local.app")
        try vm.container.viewContext.save()

        let shortcutName = KeyboardShortcuts.Name(PreferencesVM.showCurrentInputSourceShortcutId)
        let localShortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command, .option])
        KeyboardShortcuts.setShortcut(localShortcut, for: shortcutName)

        vm.resetUndoHistory()
        vm.update(undoable: true) { $0.isCJKVFixEnabled = true }
        XCTAssertTrue(vm.undoManager.canUndo)

        sync.setScope(.rulesAndShortcuts, enabled: false)
        sync.setScope(.generalAndSystem, enabled: false)
        sync.setScope(.indicatorAndAppearance, enabled: true)

        var remoteBackup = try vm.makeSettingsBackup()
        var remotePrefs = remoteBackup.preferences
        remotePrefs.isLaunchAtLogin = true
        remotePrefs.isShowIconInMenuBar = false
        remotePrefs.isCJKVFixEnabled = false
        remotePrefs.indicatorOpacity = 0.45
        remotePrefs.indicatorHideDelay = 2.5
        remotePrefs.isEnableURLSwitchForSafari = true
        remoteBackup = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        try PreferencesVM.encodeSettingsBackup(remoteBackup).write(to: targetURL, options: .atomic)

        try sync.link(url: targetURL, resolution: .loadFromFile)

        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.45, accuracy: 0.0001)
        XCTAssertEqual(vm.preferences.indicatorHideDelay, 2.5, accuracy: 0.0001)

        XCTAssertFalse(vm.preferences.isLaunchAtLogin)
        XCTAssertTrue(vm.preferences.isShowIconInMenuBar)
        XCTAssertTrue(vm.preferences.isCJKVFixEnabled)
        XCTAssertFalse(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertEqual(try vm.container.viewContext.fetch(AppRule.fetchRequest()).map(\.bundleId), ["com.local.app"])
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: shortcutName), localShortcut)

        XCTAssertTrue(vm.undoManager.canUndo)
        vm.undoManager.undo()
        XCTAssertFalse(vm.preferences.isCJKVFixEnabled)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.45, accuracy: 0.0001)
    }

    func testScopedOutgoingSyncPreservesExternalDisabledScopes() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        vm.update(undoable: false) {
            $0.isLaunchAtLogin = true
            $0.isShowIconInMenuBar = false
            $0.indicatorOpacity = 0.85
            $0.isEnableURLSwitchForChrome = true
        }
        let remoteRule = AppRule(context: vm.container.viewContext)
        remoteRule.bundleId = "com.other.mac.app"
        remoteRule.bundleName = "Other Mac App"
        remoteRule.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        remoteRule.url = URL(fileURLWithPath: "/Applications/OtherMac.app")
        try vm.container.viewContext.save()

        let remoteShortcutName = KeyboardShortcuts.Name(PreferencesVM.functionKeysToggleShortcutId)
        let remoteShortcut = KeyboardShortcuts.Shortcut(.k, modifiers: [.command, .control])
        KeyboardShortcuts.setShortcut(remoteShortcut, for: remoteShortcutName)

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        try PreferencesVM.encodeSettingsBackup(try vm.makeSettingsBackup()).write(to: targetURL, options: .atomic)

        sync.setScope(.generalAndSystem, enabled: false)
        sync.setScope(.rulesAndShortcuts, enabled: false)
        sync.setScope(.indicatorAndAppearance, enabled: true)
        try sync.link(url: targetURL, resolution: .loadFromFile)

        vm.update(undoable: false) {
            $0.isLaunchAtLogin = false
            $0.isShowIconInMenuBar = true
            $0.isEnableURLSwitchForChrome = false
            $0.indicatorOpacity = 0.35
        }
        vm.container.viewContext.delete(remoteRule)
        try vm.container.viewContext.save()
        KeyboardShortcuts.setShortcut(nil, for: remoteShortcutName)

        sync.flushOutgoingSync()

        let onDisk = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(onDisk.preferences.indicatorOpacity ?? -1, 0.35, accuracy: 0.0001)
        XCTAssertEqual(onDisk.preferences.isLaunchAtLogin, true)
        XCTAssertEqual(onDisk.preferences.isShowIconInMenuBar, false)
        XCTAssertEqual(onDisk.preferences.isEnableURLSwitchForChrome, true)
        XCTAssertEqual(onDisk.appRules.map(\.bundleId), ["com.other.mac.app"])
        XCTAssertEqual(onDisk.keyboardShortcuts[PreferencesVM.functionKeysToggleShortcutId], remoteShortcut)
    }

    func testOverwriteWithCurrentReplacesExistingFileCompletely() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.25 }
        try PreferencesVM.encodeSettingsBackup(try vm.makeSettingsBackup()).write(to: targetURL, options: .atomic)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.95 }
        try sync.link(url: targetURL, resolution: .overwriteWithCurrent)

        let onDisk = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(onDisk.preferences.indicatorOpacity ?? -1, 0.95, accuracy: 0.0001)
    }

    func testDebouncedLocalChangesPushToFileAndAtomicExternalReplaceReloads() throws {
        let vm = try makePreferencesVM()
        var afterImportCount = 0
        let sync = makeSyncManager(
            for: vm,
            debounceInterval: 0.05,
            incomingDebounceInterval: 0.05,
            onAfterImport: { afterImportCount += 1 }
        )
        defer { sync.stopSyncing() }
        sync.setScope(.generalAndSystem, enabled: true)

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.6 }
        try sync.link(url: targetURL, resolution: .createNew)

        vm.update(undoable: true) { $0.indicatorOpacity = 0.42 }
        waitUntil {
            guard let data = try? Data(contentsOf: targetURL),
                  let backup = try? PreferencesVM.decodeSettingsBackup(from: data)
            else { return false }
            return abs((backup.preferences.indicatorOpacity ?? -1) - 0.42) < 0.0001
        }
        let afterLocalWrite = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(afterLocalWrite.preferences.indicatorOpacity ?? -1, 0.42, accuracy: 0.0001)

        var externalPrefs = afterLocalWrite.preferences
        externalPrefs.indicatorOpacity = 0.88
        externalPrefs.isShowIconInMenuBar = false
        externalPrefs.isEnableURLSwitchForSafari = !vm.preferences.isEnableURLSwitchForSafari
        let externalBackup = SettingsBackup(
            app: .current,
            preferences: externalPrefs,
            appRules: afterLocalWrite.appRules,
            browserRules: afterLocalWrite.browserRules,
            keyboardConfigs: afterLocalWrite.keyboardConfigs,
            hotKeyGroups: afterLocalWrite.hotKeyGroups,
            keyboardShortcuts: afterLocalWrite.keyboardShortcuts
        )
        let externalData = try PreferencesVM.encodeSettingsBackup(externalBackup)
        try externalData.write(to: targetURL, options: .atomic)

        waitUntil {
            abs(vm.preferences.indicatorOpacity - 0.88) < 0.0001 && !vm.preferences.isShowIconInMenuBar
        }
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.88, accuracy: 0.0001)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        XCTAssertEqual(vm.preferences.isEnableURLSwitchForSafari, externalPrefs.isEnableURLSwitchForSafari)
        XCTAssertEqual(afterImportCount, 1)
    }

    func testStopSyncingKeepsLocalSettingsAndExternalFileIntact() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.55 }
        try sync.link(url: targetURL, resolution: .createNew)

        sync.stopSyncing()
        XCTAssertEqual(sync.status, .disabled)
        XCTAssertNil(sync.fileURL)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.55, accuracy: 0.0001)
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetURL.path))
        XCTAssertNil(syncDefaults.string(forKey: SettingsSyncManager.filePathDefaultsKey))
    }

    func testSyncNowPullsExternalChangesAndPushesLocalChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10.0)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.7 }
        try sync.link(url: targetURL, resolution: .createNew)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.51 }
        XCTAssertTrue(sync.pendingLocalPush)
        sync.syncNow()
        XCTAssertFalse(sync.pendingLocalPush)
        let pushed = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(pushed.preferences.indicatorOpacity ?? -1, 0.51, accuracy: 0.0001)

        var remotePrefs = pushed.preferences
        remotePrefs.indicatorOpacity = 0.91
        let remoteBackup = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: pushed.appRules,
            browserRules: pushed.browserRules,
            keyboardConfigs: pushed.keyboardConfigs,
            hotKeyGroups: pushed.hotKeyGroups,
            keyboardShortcuts: pushed.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(remoteBackup).write(to: targetURL, options: .atomic)
        sync.syncNow()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.91, accuracy: 0.0001)
    }

    func testCorruptFileUnsupportedSchemaMissingFileAndRecovery() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.66 }
        try sync.link(url: targetURL, resolution: .createNew)

        let corruptData = Data("{ not valid json".utf8)
        try corruptData.write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertNotNil(sync.status.errorMessage)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.66, accuracy: 0.0001)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.33 }
        sync.flushOutgoingSync()
        XCTAssertNotNil(sync.status.errorMessage)
        XCTAssertEqual(try Data(contentsOf: targetURL), corruptData)

        let unsupportedJSON = """
        {
          "schemaVersion": 999,
          "preferences": {},
          "appRules": [],
          "browserRules": [],
          "keyboardConfigs": [],
          "hotKeyGroups": [],
          "keyboardShortcuts": {}
        }
        """
        try Data(unsupportedJSON.utf8).write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertNotNil(sync.status.errorMessage)

        var validBackup = try vm.makeSettingsBackup()
        var validPrefs = validBackup.preferences
        validPrefs.indicatorOpacity = 0.77
        validBackup = SettingsBackup(
            app: .current,
            preferences: validPrefs,
            appRules: validBackup.appRules,
            browserRules: validBackup.browserRules,
            keyboardConfigs: validBackup.keyboardConfigs,
            hotKeyGroups: validBackup.hotKeyGroups,
            keyboardShortcuts: validBackup.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(validBackup).write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertNil(sync.status.errorMessage)
        XCTAssertEqual(sync.status.shortLabel, "Synced".i18n())
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.77, accuracy: 0.0001)

        try FileManager.default.removeItem(at: targetURL)
        sync.performIncomingSync()
        XCTAssertEqual(sync.status.errorMessage, SettingsSyncError.fileNotFound.localizedDescription)
    }

    func testUnwritableDirectoryReportsErrorOnLink() throws {
        guard geteuid() != 0 else {
            throw XCTSkip("Skipping permission check while running as root")
        }

        let readOnlyDir = tempDirectory.appendingPathComponent("readonly", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path)
        }

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = readOnlyDir.appendingPathComponent("settings.json")
        XCTAssertThrowsError(try sync.link(url: targetURL, resolution: .createNew))
        XCTAssertEqual(sync.status, .disabled)
        XCTAssertNil(sync.fileURL)
    }

    func testUnreadableFileReportsErrorWithoutChangingLocalSettings() throws {
        guard geteuid() != 0 else {
            throw XCTSkip("Skipping permission check while running as root")
        }

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.61 }
        try sync.link(url: targetURL, resolution: .createNew)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: targetURL.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: targetURL.path)
        }

        sync.performIncomingSync()
        XCTAssertNotNil(sync.status.errorMessage)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.61, accuracy: 0.0001)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: targetURL.path)
        sync.performFallbackCheckIfNeeded()
        XCTAssertNil(sync.status.errorMessage)
    }

    func testCoreDataSaveAndShortcutUndoTriggerDebouncedOutgoingSync() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 0.05)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: targetURL, resolution: .createNew)

        let rule = AppRule(context: vm.container.viewContext)
        rule.bundleId = "com.example.sync"
        rule.bundleName = "Sync App"
        rule.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        rule.url = URL(fileURLWithPath: "/Applications/Sync.app")
        try vm.container.viewContext.save()

        waitUntil {
            guard let data = try? Data(contentsOf: targetURL),
                  let backup = try? PreferencesVM.decodeSettingsBackup(from: data)
            else { return false }
            return backup.appRules.contains { $0.bundleId == "com.example.sync" }
        }
        let afterRule = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(afterRule.appRules.map(\.bundleId), ["com.example.sync"])

        let shortcutName = KeyboardShortcuts.Name("test-hotkey-group-1")
        let shortcut = KeyboardShortcuts.Shortcut(.p, modifiers: [.command, .shift])
        let hotKeyGroup = HotKeyGroup(context: vm.container.viewContext)
        hotKeyGroup.id = "test-hotkey-group-1"
        hotKeyGroup.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        hotKeyGroup.inputSourceIds = "com.apple.keylayout.ABC"
        try vm.container.viewContext.save()

        KeyboardShortcuts.setShortcut(shortcut, for: shortcutName)
        vm.registerKeyboardShortcutUndo(for: shortcutName, restoring: nil)

        waitUntil {
            guard let data = try? Data(contentsOf: targetURL),
                  let backup = try? PreferencesVM.decodeSettingsBackup(from: data)
            else { return false }
            return backup.keyboardShortcuts["test-hotkey-group-1"] == shortcut
        }
        let afterShortcut = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(afterShortcut.keyboardShortcuts["test-hotkey-group-1"], shortcut)
    }

    func testStartReconcilesExternalChangesMadeWhileStopped() throws {
        let vm = try makePreferencesVM()
        let firstSync = makeSyncManager(for: vm)
        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.5 }
        try firstSync.link(url: targetURL, resolution: .createNew)
        firstSync.flushPendingAndStop()

        var remote = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        var remotePrefs = remote.preferences
        remotePrefs.indicatorOpacity = 0.93
        remote = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: remote.appRules,
            browserRules: remote.browserRules,
            keyboardConfigs: remote.keyboardConfigs,
            hotKeyGroups: remote.hotKeyGroups,
            keyboardShortcuts: remote.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: targetURL, options: .atomic)

        let relaunchedSync = makeSyncManager(for: vm)
        defer { relaunchedSync.stopSyncing() }
        relaunchedSync.start()

        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.93, accuracy: 0.0001)
        XCTAssertEqual(relaunchedSync.status.shortLabel, "Synced".i18n())
    }

    func testAllScopesDisabledDoesNotWriteOrApply() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.5 }
        try sync.link(url: targetURL, resolution: .createNew)
        let originalData = try Data(contentsOf: targetURL)

        for scope in SettingsSyncScope.allCases {
            sync.setScope(scope, enabled: false)
        }

        vm.update(undoable: false) { $0.indicatorOpacity = 0.9 }
        sync.flushOutgoingSync()
        XCTAssertEqual(try Data(contentsOf: targetURL), originalData)

        var remote = try PreferencesVM.decodeSettingsBackup(from: originalData)
        var remotePrefs = remote.preferences
        remotePrefs.indicatorOpacity = 0.2
        remote = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.9, accuracy: 0.0001)
    }

    func testICloudDrivePresetPathDetectionAvailabilityAndFriendlyDisplay() throws {
        let fakeHome = tempDirectory.appendingPathComponent("FakeHome", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)

        let rootURL = SettingsSyncManager.iCloudDriveRootURL(homeDirectory: fakeHome.path)
        let presetURL = SettingsSyncManager.iCloudDrivePresetURL(homeDirectory: fakeHome.path)
        XCTAssertEqual(
            presetURL,
            rootURL.appendingPathComponent("InputSourcePro/settings.json")
        )

        XCTAssertFalse(SettingsSyncManager.isICloudDriveAvailable(homeDirectory: fakeHome.path))
        XCTAssertTrue(SettingsSyncManager.isInsideICloudDrive(presetURL, homeDirectory: fakeHome.path))

        let dotfilesURL = fakeHome.appendingPathComponent(".config/inputsourcepro/settings.json")
        XCTAssertFalse(SettingsSyncManager.isInsideICloudDrive(dotfilesURL, homeDirectory: fakeHome.path))

        XCTAssertEqual(
            SettingsSyncManager.displayPath(for: rootURL, homeDirectory: fakeHome.path),
            "iCloud Drive"
        )
        XCTAssertEqual(
            SettingsSyncManager.displayPath(for: presetURL, homeDirectory: fakeHome.path),
            "iCloud Drive/InputSourcePro/settings.json"
        )
        XCTAssertEqual(
            SettingsSyncManager.displayPath(for: dotfilesURL, homeDirectory: fakeHome.path),
            "~/.config/inputsourcepro/settings.json"
        )

        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        XCTAssertTrue(SettingsSyncManager.isICloudDriveAvailable(homeDirectory: fakeHome.path))

        let tccReadError = SettingsSyncManager.userFacingError(
            CocoaError(.fileReadNoPermission),
            for: presetURL,
            homeDirectory: fakeHome.path
        )
        XCTAssertEqual(
            tccReadError.localizedDescription,
            SettingsSyncError.iCloudDriveAccessDenied.localizedDescription
        )

        let posixDeniedError = SettingsSyncManager.userFacingError(
            POSIXError(.EPERM),
            for: presetURL,
            homeDirectory: fakeHome.path
        )
        XCTAssertEqual(
            posixDeniedError.localizedDescription,
            SettingsSyncError.iCloudDriveAccessDenied.localizedDescription
        )

        let nonICloudError = SettingsSyncManager.userFacingError(
            CocoaError(.fileReadNoPermission),
            for: dotfilesURL,
            homeDirectory: fakeHome.path
        ) as NSError
        XCTAssertEqual(nonICloudError.domain, NSCocoaErrorDomain)
        XCTAssertEqual(nonICloudError.code, CocoaError.fileReadNoPermission.rawValue)

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, homeDirectory: fakeHome.path)
        defer { sync.stopSyncing() }

        XCTAssertTrue(sync.isICloudDriveAvailable())
        try sync.link(url: sync.iCloudDrivePresetURL, resolution: .createNew)
        XCTAssertTrue(FileManager.default.fileExists(atPath: presetURL.path))
        XCTAssertEqual(sync.displayPath, "iCloud Drive/InputSourcePro/settings.json")
    }

    func testDefaultEnabledScopesExcludeSystemAndBehavior() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        XCTAssertEqual(
            sync.enabledScopes,
            [.rulesAndShortcuts, .indicatorAndAppearance]
        )
        XCTAssertFalse(sync.enabledScopes.contains(.generalAndSystem))
        XCTAssertEqual(
            SettingsSyncScope.generalAndSystem.title,
            "Sync Scope System & Behavior".i18n()
        )
    }

    func testPermissionGatedEnhancedModeDoesNotClobberRemoteAndPreservesDependentRules() throws {
        let vm = try makePreferencesVM()
        vm.permissionsVM.isAccessibilityEnabled = false
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        sync.setScope(.generalAndSystem, enabled: true)

        vm.update(undoable: false) {
            $0.isEnhancedModeEnabled = true
            $0.isLaunchAtLogin = true
            $0.isEnableURLSwitchForSafari = true
            $0.isActiveWhenFocusedElementChanges = true
            $0.isEnableAlwaysOnIndicator = true
            $0.isCJKVFixEnabled = true
            $0.indicatorOpacity = 0.85
        }
        let remoteBrowserRule = BrowserRule(context: vm.container.viewContext)
        remoteBrowserRule.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        remoteBrowserRule.type = .domainSuffix
        remoteBrowserRule.value = "example.com"
        remoteBrowserRule.sample = "https://example.com"
        remoteBrowserRule.inputSourceId = "com.nonexistent.layout"

        let uninstalledAppRule = AppRule(context: vm.container.viewContext)
        uninstalledAppRule.bundleId = "com.nonexistent.other-mac-app"
        uninstalledAppRule.bundleName = "Other Mac App"
        uninstalledAppRule.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        uninstalledAppRule.url = URL(fileURLWithPath: "/Applications/DoesNotExist.app")

        let unavailableKeyboardConfig = KeyboardConfig(context: vm.container.viewContext)
        unavailableKeyboardConfig.id = "com.nonexistent.layout"
        unavailableKeyboardConfig.textColorHex = "#FFFFFF"
        unavailableKeyboardConfig.bgColorHex = "#000000"
        try vm.container.viewContext.save()

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        let remoteData = try PreferencesVM.encodeSettingsBackup(try vm.makeSettingsBackup())
        try remoteData.write(to: targetURL, options: .atomic)

        vm.update(undoable: false) {
            $0.isEnhancedModeEnabled = false
            $0.isLaunchAtLogin = false
            $0.isEnableURLSwitchForSafari = false
            $0.isActiveWhenFocusedElementChanges = false
            $0.isEnableAlwaysOnIndicator = false
            $0.isCJKVFixEnabled = false
            $0.indicatorOpacity = 0.5
        }
        vm.container.viewContext.delete(remoteBrowserRule)
        vm.container.viewContext.delete(uninstalledAppRule)
        vm.container.viewContext.delete(unavailableKeyboardConfig)
        try vm.container.viewContext.save()

        var appliedLaunchAtLoginValues: [Bool] = []
        vm.observeLaunchAtLogin { appliedLaunchAtLoginValues.append($0) }
        XCTAssertEqual(appliedLaunchAtLoginValues, [false])
        appliedLaunchAtLoginValues.removeAll()
        try sync.link(url: targetURL, resolution: .loadFromFile)

        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertTrue(sync.syncedRequiresAccessibilityPermission)
        XCTAssertEqual(appliedLaunchAtLoginValues, [true])
        XCTAssertTrue(vm.preferences.isLaunchAtLogin)

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertTrue(vm.preferences.isActiveWhenFocusedElementChanges)
        XCTAssertTrue(vm.preferences.isEnableAlwaysOnIndicator)
        XCTAssertTrue(vm.preferences.isCJKVFixEnabled)
        XCTAssertEqual(try vm.container.viewContext.fetch(BrowserRule.fetchRequest()).map(\.value), ["example.com"])
        XCTAssertEqual(
            try vm.container.viewContext.fetch(AppRule.fetchRequest()).map(\.bundleId),
            ["com.nonexistent.other-mac-app"]
        )
        XCTAssertEqual(
            try vm.container.viewContext.fetch(KeyboardConfig.fetchRequest()).map(\.id),
            ["com.nonexistent.layout"]
        )

        sync.syncNow()
        XCTAssertEqual(try Data(contentsOf: targetURL), remoteData)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.35 }
        sync.flushOutgoingSync()

        let onDisk = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(onDisk.preferences.indicatorOpacity ?? -1, 0.35, accuracy: 0.0001)
        XCTAssertEqual(onDisk.preferences.isEnhancedModeEnabled, true)
        XCTAssertEqual(onDisk.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(onDisk.browserRules.map(\.value), ["example.com"])
        XCTAssertEqual(onDisk.appRules.map(\.bundleId), ["com.nonexistent.other-mac-app"])
        XCTAssertEqual(onDisk.keyboardConfigs.map(\.id), ["com.nonexistent.layout"])
        XCTAssertTrue(sync.syncedRequiresAccessibilityPermission)

        vm.permissionsVM.isAccessibilityEnabled = true
        waitUntil {
            vm.preferences.isEnhancedModeEnabled && !sync.syncedRequiresAccessibilityPermission
        }
        XCTAssertTrue(vm.preferences.isEnhancedModeEnabled)
        XCTAssertFalse(sync.syncedRequiresAccessibilityPermission)
    }

    func testCloudDriveLocationDetectionAndDisplayPaths() {
        let fakeHome = tempDirectory.appendingPathComponent("CloudHome", isDirectory: true)
        let homePath = fakeHome.path

        let cases: [(URL, SettingsSyncLocationKind, String)] = [
            (
                fakeHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/InputSourcePro/settings.json"),
                .cloudDrive(name: "iCloud Drive", relativePath: "InputSourcePro/settings.json"),
                "iCloud Drive/InputSourcePro/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("Library/CloudStorage/OneDrive-Personal/Configs/settings.json"),
                .cloudDrive(name: "OneDrive", relativePath: "Configs/settings.json"),
                "OneDrive/Configs/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("OneDrive - Work/ISP/settings.json"),
                .cloudDrive(name: "OneDrive", relativePath: "ISP/settings.json"),
                "OneDrive/ISP/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("Library/CloudStorage/GoogleDrive-user@example.com/My Drive/settings.json"),
                .cloudDrive(name: "Google Drive", relativePath: "My Drive/settings.json"),
                "Google Drive/My Drive/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("Dropbox/Apps/InputSourcePro/settings.json"),
                .cloudDrive(name: "Dropbox", relativePath: "Apps/InputSourcePro/settings.json"),
                "Dropbox/Apps/InputSourcePro/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("Library/CloudStorage/Box-Box/settings.json"),
                .cloudDrive(name: "Box", relativePath: "settings.json"),
                "Box/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("Library/CloudStorage/ProtonDrive-user/settings.json"),
                .cloudDrive(name: "Proton Drive", relativePath: "settings.json"),
                "Proton Drive/settings.json"
            ),
            (
                fakeHome.appendingPathComponent("pCloud Drive/settings.json"),
                .cloudDrive(name: "pCloud Drive", relativePath: "settings.json"),
                "pCloud Drive/settings.json"
            ),
            (
                fakeHome.appendingPathComponent(".config/inputsourcepro/settings.json"),
                .custom(displayPath: "~/.config/inputsourcepro/settings.json"),
                "~/.config/inputsourcepro/settings.json"
            ),
        ]

        for (url, expectedKind, expectedDisplay) in cases {
            XCTAssertEqual(SettingsSyncManager.locationKind(for: url, homeDirectory: homePath), expectedKind)
            XCTAssertEqual(SettingsSyncManager.displayPath(for: url, homeDirectory: homePath), expectedDisplay)
        }
    }

    func testRelativeTimeDescriptionFormatsRecentAndOldDates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let en = Locale(identifier: "en_US")

        XCTAssertEqual(
            SettingsSyncManager.relativeTimeDescription(since: now.addingTimeInterval(-30), now: now, locale: en),
            "Sync Just Now".i18n()
        )
        XCTAssertEqual(
            SettingsSyncManager.relativeTimeDescription(since: now.addingTimeInterval(-300), now: now, locale: en),
            "5 minutes ago"
        )
        XCTAssertEqual(
            SettingsSyncManager.relativeTimeDescription(since: now.addingTimeInterval(-7200), now: now, locale: en),
            "2 hours ago"
        )
        XCTAssertEqual(
            SettingsSyncManager.relativeTimeDescription(since: now.addingTimeInterval(-63_072_000), now: now, locale: en),
            "2 years ago"
        )
    }

    func testFallbackCheckNoOpsWhenUnchangedAndReloadsOnExternalChange() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.6 }
        try sync.link(url: targetURL, resolution: .createNew)
        let initialSyncedAt = sync.lastSyncedAt

        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(sync.lastSyncedAt, initialSyncedAt)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.6, accuracy: 0.0001)

        var remote = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        var remotePrefs = remote.preferences
        remotePrefs.indicatorOpacity = 0.37
        remote = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: remote.appRules,
            browserRules: remote.browserRules,
            keyboardConfigs: remote.keyboardConfigs,
            hotKeyGroups: remote.hotKeyGroups,
            keyboardShortcuts: remote.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: targetURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(2)],
            ofItemAtPath: targetURL.path
        )

        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.37, accuracy: 0.0001)
    }

    func testSymlinkedConfigFilePreservesSymlinkOnWriteAndDetectsTargetChanges() throws {
        let dotfilesDir = tempDirectory.appendingPathComponent("dotfiles-repo", isDirectory: true)
        let configDir = tempDirectory.appendingPathComponent(".config/inputsourcepro", isDirectory: true)
        try FileManager.default.createDirectory(at: dotfilesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        let realFileURL = dotfilesDir.appendingPathComponent("isp-settings.json")
        let symlinkURL = configDir.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(atPath: symlinkURL.path, withDestinationPath: "../" + "../dotfiles-repo/isp-settings.json")

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        vm.update(undoable: false) { $0.indicatorOpacity = 0.72 }
        try sync.link(url: symlinkURL, resolution: .createNew)

        let linkAttrs = try FileManager.default.attributesOfItem(atPath: symlinkURL.path)
        XCTAssertEqual(linkAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realFileURL.path))

        vm.update(undoable: false) { $0.indicatorOpacity = 0.44 }
        sync.flushOutgoingSync()
        let linkAttrsAfterFlush = try FileManager.default.attributesOfItem(atPath: symlinkURL.path)
        XCTAssertEqual(linkAttrsAfterFlush[.type] as? FileAttributeType, .typeSymbolicLink)
        let onDisk = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: realFileURL))
        XCTAssertEqual(onDisk.preferences.indicatorOpacity ?? -1, 0.44, accuracy: 0.0001)

        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: realFileURL.path)
        sync.performIncomingSync()
        let before = try FileManager.default.attributesOfItem(atPath: realFileURL.path)
        XCTAssertEqual(before[.modificationDate] as? Date, timestamp)

        var edited = onDisk
        var editedPrefs = edited.preferences
        editedPrefs.indicatorOpacity = 0.64
        edited = SettingsBackup(
            app: .current,
            exportedAt: edited.exportedAt,
            preferences: editedPrefs,
            appRules: edited.appRules,
            browserRules: edited.browserRules,
            keyboardConfigs: edited.keyboardConfigs,
            hotKeyGroups: edited.hotKeyGroups,
            keyboardShortcuts: edited.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(edited).write(to: realFileURL, options: .atomic)

        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: realFileURL.path)
        let after = try FileManager.default.attributesOfItem(atPath: realFileURL.path)
        XCTAssertEqual(after[.modificationDate] as? Date, timestamp)
        XCTAssertEqual(after[.size] as? NSNumber, try XCTUnwrap(before[.size] as? NSNumber))
        XCTAssertNotEqual(
            try XCTUnwrap(after[.systemFileNumber] as? NSNumber),
            try XCTUnwrap(before[.systemFileNumber] as? NSNumber)
        )

        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.64, accuracy: 0.0001)
    }

    func testICloudPlaceholderPreventsSilentClobberAndReconcilesOnMaterialization() throws {
        let fakeHome = tempDirectory.appendingPathComponent("ICloudPlaceholderHome", isDirectory: true)
        let presetFolder = SettingsSyncManager.iCloudDriveRootURL(homeDirectory: fakeHome.path)
            .appendingPathComponent("InputSourcePro", isDirectory: true)
        try FileManager.default.createDirectory(at: presetFolder, withIntermediateDirectories: true)

        let presetURL = SettingsSyncManager.iCloudDrivePresetURL(homeDirectory: fakeHome.path)
        let placeholderURL = SettingsSyncManager.iCloudPlaceholderURL(for: presetURL)
        try Data("placeholder".utf8).write(to: placeholderURL)

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, homeDirectory: fakeHome.path, debounceInterval: 10.0)
        defer { sync.stopSyncing() }

        XCTAssertTrue(sync.configFileOrCloudPlaceholderExists(at: presetURL))

        vm.update(undoable: false) { $0.indicatorOpacity = 0.5 }
        try sync.link(url: presetURL, resolution: .loadFromFile)
        XCTAssertEqual(sync.status, .syncing)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.3 }
        sync.flushOutgoingSync()
        XCTAssertEqual(sync.status, .syncing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: presetURL.path))
        XCTAssertTrue(sync.pendingLocalPush)

        var cloudBackup = try vm.makeSettingsBackup()
        var cloudPrefs = cloudBackup.preferences
        cloudPrefs.indicatorOpacity = 0.82
        cloudBackup = SettingsBackup(
            app: .current,
            preferences: cloudPrefs,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )
        try FileManager.default.removeItem(at: placeholderURL)
        try PreferencesVM.encodeSettingsBackup(cloudBackup).write(to: presetURL, options: .atomic)

        sync.performIncomingSync()
        XCTAssertEqual(sync.status.shortLabel, "Synced".i18n())
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.82, accuracy: 0.0001)
    }

    func testExternalGitCheckoutRevertToLastWrittenBytesOverridesPendingLocalEdit() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10.0)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.75 }
        try sync.link(url: targetURL, resolution: .createNew)
        let snapshotData = try Data(contentsOf: targetURL)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.4 }
        XCTAssertTrue(sync.pendingLocalPush)
        sync.performIncomingSync()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4, accuracy: 0.0001)
        XCTAssertTrue(sync.pendingLocalPush)

        try snapshotData.write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.75, accuracy: 0.0001)
        XCTAssertFalse(sync.pendingLocalPush)
    }

    func testUnavailableInputSourceShortcutsAndOwnersAreNeverPruned() throws {
        let vm = try makePreferencesVM()
        let foreignID = "test-unavailable-foreign-layout"
        let foreignShortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])

        let sync = makeSyncManager(for: vm, onAfterImport: {
            let installedIDs = Set(InputSource.sources.map(\.persistentIdentifier))
            vm.update(undoable: false) {
                $0.shortcutOwnerIDs = ($0.shortcutOwnerIDs ?? []).intersection(installedIDs)
            }
        })
        defer { sync.stopSyncing() }

        var remoteBackup = try vm.makeSettingsBackup()
        var remotePrefs = remoteBackup.preferences
        remotePrefs.shortcutOwnerIDs = [foreignID]
        remotePrefs.browserAddressDefaultKeyboardId = foreignID
        remotePrefs.indicatorOpacity = 0.8
        var remoteShortcuts = remoteBackup.keyboardShortcuts
        remoteShortcuts[foreignID] = foreignShortcut
        remoteBackup = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: remoteShortcuts
        )

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        let remoteData = try PreferencesVM.encodeSettingsBackup(remoteBackup)
        try remoteData.write(to: targetURL, options: .atomic)

        try sync.link(url: targetURL, resolution: .loadFromFile)
        XCTAssertEqual(vm.preferences.browserAddressDefaultKeyboardId, foreignID)
        XCTAssertNotEqual(vm.preferences.shortcutOwnerIDs?.contains(foreignID), true)

        sync.syncNow()
        XCTAssertEqual(try Data(contentsOf: targetURL), remoteData)
        let syncedAt = sync.lastSyncedAt
        sync.performIncomingSync()
        XCTAssertEqual(sync.lastSyncedAt, syncedAt)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.55 }
        sync.flushOutgoingSync()

        let onDisk = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        XCTAssertEqual(onDisk.preferences.indicatorOpacity ?? -1, 0.55, accuracy: 0.0001)
        XCTAssertEqual(onDisk.keyboardShortcuts[foreignID], foreignShortcut)
        XCTAssertEqual(onDisk.preferences.shortcutOwnerIDs?.contains(foreignID), true)
    }

    func testEnablingPreviouslyDisabledScopePullsRemoteSettingsWithoutClobbering() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        vm.update(undoable: false) {
            $0.isShowIconInMenuBar = true
            $0.isLaunchAtLogin = false
            $0.indicatorOpacity = 0.5
        }

        var remote = try vm.makeSettingsBackup()
        var remotePrefs = remote.preferences
        remotePrefs.isShowIconInMenuBar = false
        remotePrefs.isLaunchAtLogin = true
        remotePrefs.indicatorOpacity = 0.9
        remote = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        try PreferencesVM.encodeSettingsBackup(remote).write(to: targetURL, options: .atomic)

        var launchAtLoginCalls: [Bool] = []
        vm.observeLaunchAtLogin { launchAtLoginCalls.append($0) }
        XCTAssertEqual(launchAtLoginCalls, [false])
        launchAtLoginCalls.removeAll()
        try sync.link(url: targetURL, resolution: .loadFromFile)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.9, accuracy: 0.0001)
        XCTAssertTrue(vm.preferences.isShowIconInMenuBar)
        XCTAssertFalse(vm.preferences.isLaunchAtLogin)
        XCTAssertTrue(launchAtLoginCalls.isEmpty)

        sync.setScope(.generalAndSystem, enabled: true)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        XCTAssertTrue(vm.preferences.isLaunchAtLogin)
        XCTAssertEqual(launchAtLoginCalls, [true])

        var remote2Prefs = remote.preferences
        remote2Prefs.indicatorOpacity = 0.62
        let remote2 = SettingsBackup(
            app: .current,
            preferences: remote2Prefs,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )
        try PreferencesVM.encodeSettingsBackup(remote2).write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.62, accuracy: 0.0001)
        XCTAssertEqual(launchAtLoginCalls, [true])
    }

    func testIncomingPreferenceSyncWithRulesEnabledPreservesUndoAndPreviewAppearanceDoesNotDirtySync() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10.0)
        defer { sync.stopSyncing() }

        let targetURL = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.isCJKVFixEnabled = false
            $0.isAutoAppearanceMode = true
            $0.appearanceMode = .dark
            $0.indicatorOpacity = 0.7
            $0.isEnableURLSwitchForSafari = false
        }
        try sync.link(url: targetURL, resolution: .createNew)

        vm.syncPreviewAppearance(with: .light)
        XCTAssertFalse(sync.pendingLocalPush)

        vm.resetUndoHistory()
        vm.update(undoable: true) { $0.isCJKVFixEnabled = true }
        XCTAssertTrue(vm.undoManager.canUndo)

        var remote = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        var remotePrefs = remote.preferences
        remotePrefs.indicatorOpacity = 0.45
        remotePrefs.isEnableURLSwitchForSafari = true
        remote = SettingsBackup(
            app: .current,
            preferences: remotePrefs,
            appRules: remote.appRules,
            browserRules: remote.browserRules,
            keyboardConfigs: remote.keyboardConfigs,
            hotKeyGroups: remote.hotKeyGroups,
            keyboardShortcuts: remote.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: targetURL, options: .atomic)
        sync.performIncomingSync()

        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.45, accuracy: 0.0001)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertTrue(vm.undoManager.canUndo)
        vm.undoManager.undo()
        XCTAssertFalse(vm.preferences.isCJKVFixEnabled)
    }

    func testMissingParentDirectoryReportsParentMissingErrorAndRecovers() throws {
        let nestedDir = tempDirectory.appendingPathComponent("nested/config", isDirectory: true)
        let targetURL = nestedDir.appendingPathComponent("settings.json")

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        vm.update(undoable: false) { $0.indicatorOpacity = 0.68 }
        try sync.link(url: targetURL, resolution: .createNew)
        let savedData = try Data(contentsOf: targetURL)

        try FileManager.default.removeItem(at: nestedDir)
        sync.performIncomingSync()
        XCTAssertEqual(sync.status.errorMessage, SettingsSyncError.parentDirectoryMissing.localizedDescription)

        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try savedData.write(to: targetURL, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(sync.status.shortLabel, "Synced".i18n())
    }

    func testSyncNowReportsManualResult() throws {
        let targetURL = tempDirectory.appendingPathComponent("settings.json")

        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }

        vm.update(undoable: false) { $0.indicatorOpacity = 0.72 }
        try sync.link(url: targetURL, resolution: .createNew)

        XCTAssertEqual(sync.syncNow(), .noChanges)

        vm.update(undoable: false) { $0.indicatorOpacity = 0.55 }
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertEqual(sync.syncNow(), .noChanges)

        var remote = try PreferencesVM.decodeSettingsBackup(from: Data(contentsOf: targetURL))
        var remotePrefs = remote.preferences
        remotePrefs.indicatorOpacity = 0.33
        remote = SettingsBackup(
            schemaVersion: remote.schemaVersion,
            app: .current,
            exportedAt: remote.exportedAt,
            preferences: remotePrefs,
            appRules: remote.appRules,
            browserRules: remote.browserRules,
            keyboardConfigs: remote.keyboardConfigs,
            hotKeyGroups: remote.hotKeyGroups,
            keyboardShortcuts: remote.keyboardShortcuts
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: targetURL, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.33, accuracy: 0.0001)
        XCTAssertEqual(sync.syncNow(), .noChanges)

        try Data("not valid json".utf8).write(to: targetURL, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertNotNil(sync.status.errorMessage)
    }

    func testEnablingScopeDuringDebouncePullsItsValuesAndKeepsPendingEdits() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.isShowIconInMenuBar = false
            $0.indicatorOpacity = 0.8
        }
        try vm.exportSettingsBackupData().write(to: url)
        vm.update(undoable: false) { $0.isShowIconInMenuBar = true }
        try sync.link(url: url, resolution: .loadFromFile)

        vm.update { $0.indicatorOpacity = 0.4 }
        sync.setScope(.generalAndSystem, enabled: true)
        sync.syncNow()

        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isShowIconInMenuBar, false)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testIncomingRuleChangePreservesPendingAppearanceEdit() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.isEnableURLSwitchForSafari = true
            $0.indicatorOpacity = 0.8
        }
        let remote = try vm.exportSettingsBackupData()
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        try sync.link(url: url, resolution: .createNew)

        vm.update { $0.indicatorOpacity = 0.4 }
        try remote.write(to: url, options: .atomic)
        sync.performIncomingSync()
        sync.syncNow()

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testPendingPushWaitsForFirstCloudImportEvenIfDownloadFinishesBeforeFlush() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: url)
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        let remote = try vm.exportSettingsBackupData()
        try Data().write(to: placeholder)
        try sync.link(url: url, resolution: .loadFromFile)

        vm.update { $0.indicatorOpacity = 0.4 }
        try FileManager.default.removeItem(at: placeholder)
        try remote.write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.8)
        XCTAssertEqual(try Data(contentsOf: url), remote)
    }

    func testLinkThroughSymlinkRecognizesCloudPlaceholderAtTarget() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let target = tempDirectory.appendingPathComponent("cloud.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: target)
        try Data().write(to: placeholder)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)

        XCTAssertTrue(sync.configFileOrCloudPlaceholderExists(at: url))
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertEqual(sync.status, .syncing)
        vm.update { $0.indicatorOpacity = 0.4 }
        sync.syncNow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testCreateNewDoesNotReplaceAFileThatAppearedAfterSelection() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        XCTAssertFalse(sync.configFileOrCloudPlaceholderExists(at: url))
        let existing = Data("existing settings".utf8)
        try existing.write(to: url)

        XCTAssertThrowsError(try sync.link(url: url, resolution: .createNew))
        XCTAssertEqual(try Data(contentsOf: url), existing)
        XCTAssertNil(sync.fileURL)
    }

    func testFailedRuleImportDoesNotAdvanceSyncOrOverwriteTheFile() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)
        let lastSync = sync.lastSyncedAt
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["appRules"] = [[:]]
        let invalid = try JSONSerialization.data(withJSONObject: json)

        vm.update { $0.indicatorOpacity = 0.4 }
        try invalid.write(to: url, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertNotNil(sync.status.errorMessage)
        XCTAssertEqual(sync.lastSyncedAt, lastSync)
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }

    func testPermissionFallbackIsNotALocalEditWhenMergingSystemChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10, isAccessibilityGrantedProvider: { false })
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        sync.setScope(.generalAndSystem, enabled: true)
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isShowIconInMenuBar = true
            $0.isEnhancedModeEnabled = true
        }
        let remote = try vm.exportSettingsBackupData()
        vm.update(undoable: false) { $0.isShowIconInMenuBar = false }
        try vm.exportSettingsBackupData().write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)

        vm.update { $0.indicatorOpacity = 0.4 }
        try remote.write(to: url, options: .atomic)
        sync.syncNow()

        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertTrue(vm.preferences.isShowIconInMenuBar)
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertEqual(saved.preferences.isShowIconInMenuBar, true)
        XCTAssertEqual(saved.preferences.isEnhancedModeEnabled, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testRecreatingFileKeepsDisabledAndPermissionGatedValues() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, isAccessibilityGrantedProvider: { false })
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        sync.setScope(.generalAndSystem, enabled: true)
        sync.setScope(.rulesAndShortcuts, enabled: false)
        vm.update(undoable: false) {
            $0.isEnableURLSwitchForSafari = true
            $0.isEnhancedModeEnabled = true
        }
        try vm.exportSettingsBackupData().write(to: url)
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        try sync.link(url: url, resolution: .loadFromFile)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(sync.syncNow(), .synced)

        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.isEnhancedModeEnabled, true)
        XCTAssertTrue(sync.syncedRequiresAccessibilityPermission)
    }

    func testRemovingForeignShortcutClearsPreviouslyImportedBinding() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let id = "unavailable-layout"
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let local = try vm.makeSettingsBackup()
        let withShortcut = SettingsBackup(
            app: .current,
            preferences: local.preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: local.keyboardShortcuts.merging([id: shortcut]) { _, new in new }
        )
        try PreferencesVM.encodeSettingsBackup(withShortcut).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(id)), shortcut)

        try PreferencesVM.encodeSettingsBackup(local).write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .init(id)))
    }

    func testLoadingAnotherFileRetiresShortcutsImportedForUnavailableLayouts() throws {
        try checkUnavailableShortcutAfterRelinking(deferRules: false)
    }

    func testLoadingAnotherFileKeepsUnavailableShortcutsUntilRulesAreEnabled() throws {
        try checkUnavailableShortcutAfterRelinking(deferRules: true)
    }

    private func checkUnavailableShortcutAfterRelinking(deferRules: Bool) throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let first = tempDirectory.appendingPathComponent("first.json")
        let second = tempDirectory.appendingPathComponent("second.json")
        let imported = "unavailable-imported-layout"
        let unrelated = KeyboardShortcuts.Name("unavailable-local-layout")
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let localShortcut = KeyboardShortcuts.Shortcut(.k, modifiers: [.command, .option])
        KeyboardShortcuts.setShortcut(localShortcut, for: unrelated)
        let local = try vm.makeSettingsBackup()
        let withShortcut = SettingsBackup(
            app: .current,
            preferences: local.preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: local.keyboardShortcuts.merging([imported: shortcut]) { _, new in new }
        )
        try PreferencesVM.encodeSettingsBackup(withShortcut).write(to: first)
        try PreferencesVM.encodeSettingsBackup(local).write(to: second)
        try sync.link(url: first, resolution: .loadFromFile)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(imported)), shortcut)

        if deferRules { sync.setScope(.rulesAndShortcuts, enabled: false) }
        try sync.link(url: second, resolution: .loadFromFile)
        if deferRules {
            XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(imported)), shortcut)
            sync.setScope(.rulesAndShortcuts, enabled: true)
        }
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .init(imported)))
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: unrelated), localShortcut)
    }

    func testGrantingAccessibilityDoesNotPushTheTemporaryDowngradeWithAPendingEdit() throws {
        let vm = try makePreferencesVM()
        vm.permissionsVM.isAccessibilityEnabled = false
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        sync.setScope(.generalAndSystem, enabled: true)
        vm.update(undoable: false) {
            $0.isEnhancedModeEnabled = true
            $0.indicatorOpacity = 0.8
        }
        try vm.exportSettingsBackupData().write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)

        vm.update { $0.indicatorOpacity = 0.4 }
        vm.permissionsVM.isAccessibilityEnabled = true
        sync.syncNow()
        waitUntil { !sync.syncedRequiresAccessibilityPermission }

        XCTAssertTrue(vm.preferences.isEnhancedModeEnabled)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnhancedModeEnabled, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testIncomingCoreDataSaveDoesNotQueueAnEcho() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let remote = try vm.exportSettingsBackupData()
        let rule = AppRule(context: vm.container.viewContext)
        rule.bundleId = "com.example.removed"
        rule.bundleName = "Removed"
        rule.createdAt = Date()
        rule.url = URL(fileURLWithPath: "/Applications/Removed.app")
        try vm.container.viewContext.save()
        try sync.link(url: url, resolution: .createNew)

        try remote.write(to: url, options: .atomic)
        XCTAssertEqual(sync.performIncomingSync(), .synced)
        let drained = expectation(description: "Process save notifications")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertFalse(sync.pendingLocalPush)
        XCTAssertTrue(try vm.makeSettingsBackup().appRules.isEmpty)
    }

    func testReopeningLinkClearsOnlyPreviouslySyncedShortcuts() throws {
        let vm = try makePreferencesVM()
        let url = tempDirectory.appendingPathComponent("settings.json")
        let sync = makeSyncManager(for: vm)
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let local = try vm.makeSettingsBackup()
        let withShortcut = SettingsBackup(
            app: .current,
            preferences: local.preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: ["synced-layout": shortcut]
        )
        try PreferencesVM.encodeSettingsBackup(withShortcut).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        sync.flushPendingAndStop()
        KeyboardShortcuts.setShortcut(shortcut, for: .init("unrelated-layout"))
        try PreferencesVM.encodeSettingsBackup(local).write(to: url, options: .atomic)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .init("synced-layout")))
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init("unrelated-layout")), shortcut)
    }

    func testFailedQuitFlushRecoversLocalEditAlongsideNewRemoteRules() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = true
        }
        let remote = try vm.exportSettingsBackupData()
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        try sync.link(url: url, resolution: .createNew)

        vm.update { $0.indicatorOpacity = 0.4 }
        try Data("incomplete".utf8).write(to: url, options: .atomic)
        sync.flushPendingAndStop()
        XCTAssertNotNil(sync.status.errorMessage)
        try remote.write(to: url, options: .atomic)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
    }

    func testFailedRelinkDoesNotCancelPendingChangesToTheOriginalFile() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        let original = tempDirectory.appendingPathComponent("original.json")
        let replacement = tempDirectory.appendingPathComponent("replacement.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: original, resolution: .createNew)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: original)) as? [String: Any])
        json["appRules"] = [[:]]
        try JSONSerialization.data(withJSONObject: json).write(to: replacement)

        vm.update { $0.indicatorOpacity = 0.4 }
        XCTAssertThrowsError(try sync.link(url: replacement, resolution: .loadFromFile))
        sync.flushPendingAndStop()
        XCTAssertEqual(sync.fileURL, original)
        XCTAssertEqual(try vm.readSettingsBackup(from: original).preferences.indicatorOpacity, 0.4)
    }

    func testAutomaticPreviewDoesNotOverwriteAConcurrentIndicatorEdit() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.isAutoAppearanceMode = true
            $0.appearanceMode = .dark
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
        }
        var remote = try vm.makeSettingsBackup()
        remote.preferences.indicatorOpacity = 0.4
        try sync.link(url: url, resolution: .createNew)

        vm.syncPreviewAppearance(with: .light)
        vm.update { $0.isEnableURLSwitchForSafari = true }
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertEqual(vm.preferences.appearanceMode, .light)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.appearanceMode, .dark)
    }

    func testRevokingAccessibilityDuringDebounceOnlyDisablesEnhancedModeLocally() throws {
        let vm = try makePreferencesVM()
        vm.permissionsVM.isAccessibilityEnabled = true
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        sync.setScope(.generalAndSystem, enabled: true)
        vm.update(undoable: false) {
            $0.isEnhancedModeEnabled = true
            $0.indicatorOpacity = 0.8
        }
        try sync.link(url: url, resolution: .createNew)
        vm.update { $0.indicatorOpacity = 0.4 }
        vm.permissionsVM.isAccessibilityEnabled = false
        waitUntil { sync.syncedRequiresAccessibilityPermission }

        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertTrue(sync.syncedRequiresAccessibilityPermission)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnhancedModeEnabled, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testImportKeepsOrderingOfRulesAndGroupsCreatedWithinOneSecond() throws {
        let source = try makePreferencesVM()
        let context = source.container.viewContext
        for (id, fraction) in [("z", 0.1), ("a", 0.2)] {
            let timestamp = Date(timeIntervalSince1970: 1_700_000_000 + fraction)
            let rule = AppRule(context: context)
            rule.bundleId = "com.example.\(id)"
            rule.bundleName = id
            rule.createdAt = timestamp
            rule.url = URL(fileURLWithPath: "/Applications/\(id).app")
            let group = HotKeyGroup(context: context)
            group.id = "group-\(id)"
            group.inputSourceIds = "com.apple.keylayout.ABC"
            group.createdAt = timestamp
        }
        try context.save()
        let url = tempDirectory.appendingPathComponent("settings.json")
        let exported = try source.exportSettingsBackupData()
        try exported.write(to: url)

        let destination = try makePreferencesVM()
        let sync = makeSyncManager(for: destination)
        defer { sync.stopSyncing() }
        try sync.link(url: url, resolution: .loadFromFile)
        let imported = try destination.makeSettingsBackup()
        XCTAssertEqual(imported.appRules.map(\.bundleId), ["com.example.z", "com.example.a"])
        XCTAssertEqual(imported.hotKeyGroups.map(\.id), ["group-z", "group-a"])
        XCTAssertEqual(sync.syncNow(), .noChanges)
        XCTAssertEqual(try Data(contentsOf: url), exported)
    }

    func testEditsDuringAnOfflineLaunchSurviveAnotherRestart() throws {
        let vm = try makePreferencesVM()
        let url = tempDirectory.appendingPathComponent("settings.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: url)
        let original = makeSyncManager(for: vm)
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try original.link(url: url, resolution: .createNew)
        original.flushPendingAndStop()
        try FileManager.default.moveItem(at: url, to: placeholder)

        let offline = makeSyncManager(for: vm, debounceInterval: 10)
        offline.start()
        vm.update { $0.indicatorOpacity = 0.4 }
        offline.flushPendingAndStop()
        try FileManager.default.moveItem(at: placeholder, to: url)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.4)
    }

    func testSyncNowCanRecreateFileDeletedWhileAppWasClosed() throws {
        let vm = try makePreferencesVM()
        let url = tempDirectory.appendingPathComponent("settings.json")
        let original = makeSyncManager(for: vm)
        vm.update(undoable: false) { $0.indicatorOpacity = 0.6 }
        try original.link(url: url, resolution: .createNew)
        original.flushPendingAndStop()
        try FileManager.default.removeItem(at: url)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertNotNil(reopened.status.errorMessage)
        XCTAssertEqual(reopened.syncNow(), .synced)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.6)
    }

    func testNestedRelativeSymlinkResolvesFromPhysicalParent() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let config = tempDirectory.appendingPathComponent("dotfiles/mac/config")
        let alias = tempDirectory.appendingPathComponent("alias")
        let target = tempDirectory.appendingPathComponent("dotfiles/mac/settings.json")
        let manager = FileManager.default
        try manager.createDirectory(at: config, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: alias, withDestinationURL: config)
        try manager.createSymbolicLink(atPath: config.appendingPathComponent("settings.json").path,
                                       withDestinationPath: "../settings.json")
        try sync.link(url: alias.appendingPathComponent("settings.json"), resolution: .createNew)
        XCTAssertTrue(manager.fileExists(atPath: target.path))
        XCTAssertFalse(manager.fileExists(atPath: tempDirectory.appendingPathComponent("settings.json").path))
    }

    func testAppRulesWithMatchingDatesAndBundleIDsSortByPath() throws {
        let vm = try makePreferencesVM()
        for name in ["Z", "A"] {
            let rule = AppRule(context: vm.container.viewContext)
            rule.bundleId = "com.example.app"
            rule.bundleName = name
            rule.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
            rule.url = URL(fileURLWithPath: "/Applications/\(name).app")
        }
        try vm.container.viewContext.save()
        XCTAssertEqual(try vm.makeSettingsBackup().appRules.map(\.bundleName), ["A", "Z"])
    }

    func testRemoteShortcutDeletionSurvivesConcurrentLocalRuleChange() throws {
        try checkRemoteShortcutDeletion(automatic: false)
    }

    func testAutomaticSyncPreservesLocalRulesWhenRemoteShortcutIsDeleted() throws {
        try checkRemoteShortcutDeletion(automatic: true)
    }

    private func checkRemoteShortcutDeletion(automatic: Bool) throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let id = "unavailable-layout"
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        let local = try vm.makeSettingsBackup()
        let remote = SettingsBackup(
            app: .current,
            preferences: local.preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: local.keyboardShortcuts.merging([id: shortcut]) { _, new in new }
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(id)), shortcut)
        vm.update { $0.isEnableURLSwitchForSafari = true }
        try PreferencesVM.encodeSettingsBackup(local).write(to: url, options: .atomic)
        if automatic {
            sync.performIncomingSync()
        } else {
            sync.syncNow()
        }

        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .init(id)))
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertNil(saved.keyboardShortcuts[id])
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
    }

    func testRestoringMissingDirectoryRetriesPendingLocalChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let folder = tempDirectory.appendingPathComponent("linked", isDirectory: true)
        let offline = tempDirectory.appendingPathComponent("offline", isDirectory: true)
        let url = folder.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)

        try FileManager.default.moveItem(at: folder, to: offline)
        XCTAssertEqual(sync.performIncomingSync(), .failed)
        vm.update { $0.indicatorOpacity = 0.4 }
        XCTAssertEqual(sync.flushOutgoingSync(), .failed)
        try FileManager.default.moveItem(at: offline, to: folder)
        sync.performIncomingSync()

        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.4)
    }

    func testDeferredScopeImportSurvivesRestartWithOtherEdits() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        let url = tempDirectory.appendingPathComponent("settings.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: url)
        vm.update(undoable: false) {
            $0.isEnableURLSwitchForSafari = false
            $0.indicatorOpacity = 0.8
        }
        try sync.link(url: url, resolution: .createNew)
        sync.setScope(.indicatorAndAppearance, enabled: false)
        try FileManager.default.moveItem(at: url, to: placeholder)
        vm.update {
            $0.isEnableURLSwitchForSafari = true
            $0.indicatorOpacity = 0.4
        }
        sync.setScope(.indicatorAndAppearance, enabled: true)
        sync.flushPendingAndStop()
        try FileManager.default.moveItem(at: placeholder, to: url)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.8)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.8)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
    }

    func testRecreationAfterRestartDoesNotPublishDisabledRules() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        try sync.link(url: url, resolution: .createNew)
        sync.setScope(.rulesAndShortcuts, enabled: false)
        vm.update { $0.isEnableURLSwitchForSafari = true }
        sync.flushPendingAndStop()
        try FileManager.default.removeItem(at: url)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertEqual(reopened.syncNow(), .synced)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.isEnableURLSwitchForSafari, false)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
    }

    func testRestoringAccessibilityWhileWaitingForCloudPreservesEnhancedMode() throws {
        let vm = try makePreferencesVM()
        vm.permissionsVM.isAccessibilityEnabled = true
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: url)
        sync.setScope(.generalAndSystem, enabled: true)
        vm.update(undoable: false) { $0.isEnhancedModeEnabled = true }
        try sync.link(url: url, resolution: .createNew)

        try FileManager.default.moveItem(at: url, to: placeholder)
        vm.permissionsVM.isAccessibilityEnabled = false
        vm.disableEnhancedModeIfUnavailable()
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertEqual(sync.flushOutgoingSync(), .syncing)

        vm.permissionsVM.isAccessibilityEnabled = true
        try FileManager.default.moveItem(at: placeholder, to: url)
        sync.performIncomingSync()

        XCTAssertTrue(vm.preferences.isEnhancedModeEnabled)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.isEnhancedModeEnabled, true)
    }

    func testRelinkingToCorruptCloudDownloadSavesPendingEditToOriginalFile() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let original = tempDirectory.appendingPathComponent("original.json")
        let replacement = tempDirectory.appendingPathComponent("replacement.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: replacement)
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: original, resolution: .createNew)
        try Data("incomplete".utf8).write(to: placeholder)

        vm.update { $0.indicatorOpacity = 0.4 }
        XCTAssertThrowsError(try sync.link(url: replacement, resolution: .loadFromFile))
        try FileManager.default.moveItem(at: placeholder, to: replacement)
        XCTAssertThrowsError(try sync.link(url: replacement, resolution: .loadFromFile))
        XCTAssertEqual(sync.fileURL, original)
        sync.flushPendingAndStop()

        XCTAssertEqual(try vm.readSettingsBackup(from: original).preferences.indicatorOpacity, 0.4)
    }

    func testEnablingSystemSyncKeepsPendingSafariEditWithLegacyTerminalRules() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let data = try vm.exportSettingsBackupData()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var preferences = try XCTUnwrap(json["preferences"] as? [String: Any])
        preferences["terminalRules"] = [["program": "nvim"]]
        preferences["isEnableURLSwitchForSafari"] = false
        json["preferences"] = preferences
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)

        vm.update { $0.isEnableURLSwitchForSafari = true }
        sync.setScope(.generalAndSystem, enabled: true)
        sync.syncNow()

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.terminalRules?.map(\.program), ["nvim"])
    }

    func testOverwriteWaitsForCloudDownloadBeforeReplacingFile() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: url)
        let original = try vm.exportSettingsBackupData()
        try original.write(to: placeholder)
        vm.update(undoable: false) { $0.indicatorOpacity = 0.4 }

        XCTAssertThrowsError(try sync.link(url: url, resolution: .overwriteWithCurrent)) { error in
            XCTAssertTrue(error is SettingsSyncError)
        }
        XCTAssertNil(sync.fileURL)
        XCTAssertEqual(try Data(contentsOf: placeholder), original)
        try FileManager.default.moveItem(at: placeholder, to: url)
        try sync.link(url: url, resolution: .overwriteWithCurrent)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.4)
    }

    func testCompletedScopeImportIsNotRepeatedAfterWriteFailure() throws {
        guard geteuid() != 0 else { throw XCTSkip("Root can write to a read-only directory") }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
        }
        try sync.link(url: url, resolution: .createNew)
        sync.setScope(.rulesAndShortcuts, enabled: false)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path) }
        vm.update {
            $0.indicatorOpacity = 0.4
            $0.isEnableURLSwitchForSafari = true
        }
        sync.setScope(.rulesAndShortcuts, enabled: true)
        XCTAssertNotNil(sync.status.errorMessage)
        XCTAssertFalse(vm.preferences.isEnableURLSwitchForSafari)

        vm.update { $0.isEnableURLSwitchForSafari = true }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testEditAfterFailedManualRecreationSurvivesRestart() throws {
        guard geteuid() != 0 else { throw XCTSkip("Root can write to a read-only directory") }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)
        let original = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path) }

        XCTAssertEqual(sync.syncNow(), .failed)
        vm.update { $0.indicatorOpacity = 0.4 }
        sync.flushPendingAndStop()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path)
        try original.write(to: url)

        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.4)
    }

    func testLegacyRecordOrderDoesNotOverwriteRemoteRulesDuringLocalAppearanceEdit() throws {
        let source = try makePreferencesVM()
        source.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
        }
        let context = source.container.viewContext
        for (id, fraction) in [("z", 0.1), ("a", 0.2)] {
            let timestamp = Date(timeIntervalSince1970: 1_700_000_000 + fraction)
            let rule = AppRule(context: context)
            rule.bundleId = "com.example.\(id)"
            rule.bundleName = id
            rule.createdAt = timestamp
            rule.url = URL(fileURLWithPath: "/Applications/\(id).app")
            let browser = BrowserRule(context: context)
            browser.createdAt = timestamp
            browser.type = .domainSuffix
            browser.value = "\(id).example.com"
            let group = HotKeyGroup(context: context)
            group.id = "group-\(id)"
            group.inputSourceIds = "com.apple.keylayout.ABC"
            group.createdAt = timestamp
        }
        try context.save()
        let data = try source.exportSettingsBackupData()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["appRules", "browserRules", "hotKeyGroups"] {
            var records = try XCTUnwrap(json[key] as? [[String: Any]])
            for index in records.indices {
                records[index].removeValue(forKey: "createdAtFraction")
            }
            json[key] = records
        }
        let url = tempDirectory.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        try sync.link(url: url, resolution: .loadFromFile)

        vm.update { $0.indicatorOpacity = 0.4 }
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testRemoteShortcutChangesAndAdditionsSurviveConcurrentLocalRuleChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let firstID = "unavailable-layout"
        let secondID = "another-unavailable-layout"
        let original = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let replacement = KeyboardShortcuts.Shortcut(.k, modifiers: [.command, .option])
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        let local = try vm.makeSettingsBackup()

        func writeRemote(_ shortcuts: [String: KeyboardShortcuts.Shortcut], owners: Set<String>) throws {
            var prefs = local.preferences
            prefs.shortcutOwnerIDs = owners
            let remote = SettingsBackup(
                app: .current, preferences: prefs,
                appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
                keyboardShortcuts: local.keyboardShortcuts.merging(shortcuts) { _, new in new }
            )
            try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        }

        try writeRemote([firstID: original], owners: [firstID])
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(firstID)), original)

        vm.update { $0.isEnableURLSwitchForSafari = true }
        try writeRemote([firstID: replacement], owners: [firstID])
        sync.syncNow()
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(firstID)), replacement)
        let changed = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(changed.keyboardShortcuts[firstID], replacement)
        XCTAssertEqual(changed.preferences.isEnableURLSwitchForSafari, true)

        vm.update { $0.isEnableURLSwitchForSafari = false }
        try writeRemote([firstID: replacement, secondID: original], owners: [secondID])
        sync.performIncomingSync()
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(secondID)), original)
        let added = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(added.keyboardShortcuts[secondID], original)
        XCTAssertEqual(added.preferences.shortcutOwnerIDs, [secondID])
        XCTAssertEqual(added.preferences.isEnableURLSwitchForSafari, false)
    }

    func testUnchangedCloudDownloadRestoresManualSyncButton() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let placeholder = SettingsSyncManager.iCloudPlaceholderURL(for: url)
        try sync.link(url: url, resolution: .createNew)
        let originalStatus = sync.status

        try FileManager.default.moveItem(at: url, to: placeholder)
        XCTAssertEqual(sync.syncNow(), .syncing)
        try FileManager.default.moveItem(at: placeholder, to: url)
        sync.performIncomingSync()
        XCTAssertEqual(sync.status, originalStatus)

        try FileManager.default.moveItem(at: url, to: placeholder)
        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(sync.status, .syncing)
        try FileManager.default.moveItem(at: placeholder, to: url)
        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(sync.status, originalStatus)
    }

    func testLegacyRuleDefaultsDoNotMaskRemoteChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
        }
        let data = try vm.exportSettingsBackupData()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["browserRules"] = [["value": "example.com", "createdAt": "2024-01-01T00:00:00Z"]]
        json["appRules"] = [[
            "bundleId": "com.example.editor", "bundleName": "Editor",
            "createdAt": "2024-01-01T00:00:00Z", "url": "file:///Applications/Editor.app"
        ]]
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)

        vm.update { $0.indicatorOpacity = 0.4 }
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testChangingAnImportedRuleBackSurvivesAFailedWrite() throws {
        try checkRuleChangeAfterFailedWrite(remoteEdit: false)
    }

    func testSecondRemoteRuleChangeSurvivesAFailedWrite() throws {
        try checkRuleChangeAfterFailedWrite(remoteEdit: true)
    }

    private func checkRuleChangeAfterFailedWrite(remoteEdit: Bool) throws {
        guard geteuid() != 0 else { throw XCTSkip("Root can write to a read-only directory") }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
        }
        try sync.link(url: url, resolution: .createNew)
        vm.update { $0.indicatorOpacity = 0.4 }
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path) }
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path)
        if remoteEdit {
            remote.preferences.isEnableURLSwitchForSafari = false
            remote.preferences.indicatorOpacity = 0.6
            try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        } else {
            vm.update { $0.isEnableURLSwitchForSafari = false }
        }
        XCTAssertEqual(sync.syncNow(), .synced)

        XCTAssertFalse(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, false)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testIncomingOpacityChangePreservesRememberedKeyboards() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)
        let app = AppKind.normal(app: .current, info: (focusedElement: nil, isFocusOnInputContainer: true))
        let keyboard = InputSource.getCurrentInputSource()
        vm.appKeyboardCache.save(app, keyboard: keyboard)
        XCTAssertEqual(vm.appKeyboardCache.retrieve(app), keyboard)

        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.indicatorOpacity = 0.4
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.performIncomingSync()

        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(vm.appKeyboardCache.retrieve(app), keyboard)
    }

    func testComputedOwnersOfLegacyShortcutsDoNotMaskRemoteRuleChanges() throws {
        try checkComputedOwners(originalOwners: nil)
    }

    func testEmptyShortcutOwnersDoNotMaskRemoteRuleChanges() throws {
        try checkComputedOwners(originalOwners: [])
    }

    private func checkComputedOwners(originalOwners: Set<String>?) throws {
        let vm = try makePreferencesVM()
        let id = PreferencesVM.functionKeysToggleShortcutId
        let sync = makeSyncManager(for: vm, debounceInterval: 10, onAfterImport: {
            vm.update(undoable: false) { $0.shortcutOwnerIDs = [id] }
        })
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
            $0.shortcutOwnerIDs = originalOwners
        }
        var remote = SettingsBackup(
            app: .current, preferences: try vm.makeSettingsBackup().preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: [id: .init(.j, modifiers: [.command, .option])]
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        vm.update { $0.indicatorOpacity = 0.4 }
        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testSyncNowRecreatesMissingFileWhenAScopeIsWaitingToImport() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.isShowIconInMenuBar = true }
        try sync.link(url: url, resolution: .createNew)
        vm.update { $0.isShowIconInMenuBar = false }
        XCTAssertEqual(sync.flushOutgoingSync(), .noChanges)
        try FileManager.default.removeItem(at: url)
        sync.setScope(.generalAndSystem, enabled: true)
        XCTAssertNotNil(sync.status.errorMessage)

        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertTrue(vm.preferences.isShowIconInMenuBar)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.isShowIconInMenuBar, true)
        XCTAssertEqual(sync.syncNow(), .noChanges)
    }

    func testShortcutOnlyChangesPreserveRememberedKeyboards() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let id = PreferencesVM.showCurrentInputSourceShortcutId
        let name = KeyboardShortcuts.Name(id)
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        KeyboardShortcuts.setShortcut(shortcut, for: name)
        vm.update(undoable: false) {
            $0.terminalRules = [TerminalRule(program: "nvim", createdAt: Date(timeIntervalSince1970: 1_700_000_000.5))]
        }
        try sync.link(url: url, resolution: .createNew)
        let original = try Data(contentsOf: url)
        let app = AppKind.normal(app: .current, info: (focusedElement: nil, isFocusOnInputContainer: true))
        let keyboard = InputSource.getCurrentInputSource()
        vm.appKeyboardCache.save(app, keyboard: keyboard)

        KeyboardShortcuts.setShortcut(nil, for: name)
        vm.registerKeyboardShortcutUndo(for: name, restoring: shortcut)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertNil(try vm.readSettingsBackup(from: url).keyboardShortcuts[id])
        XCTAssertEqual(vm.appKeyboardCache.retrieve(app), keyboard)

        vm.appKeyboardCache.save(app, keyboard: keyboard)
        try original.write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), shortcut)
        XCTAssertEqual(vm.appKeyboardCache.retrieve(app), keyboard)

        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.isEnableURLSwitchForSafari = !vm.preferences.isEnableURLSwitchForSafari
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertNil(vm.appKeyboardCache.retrieve(app))
    }

    func testPendingEditWinsConflictAfterWriteAccessReturns() throws {
        guard geteuid() != 0 else { throw XCTSkip("Root can write to a read-only directory") }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)
        vm.update { $0.indicatorOpacity = 0.4 }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path) }
        XCTAssertEqual(sync.flushOutgoingSync(), .failed)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path)
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.indicatorOpacity = 0.6
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.4)
    }

    func testColorAndGroupUpdatesPreserveRulesAndRememberedKeyboards() throws {
        let vm = try makePreferencesVM()
        let context = vm.container.viewContext
        let browser = BrowserRule(context: context)
        browser.value = "example.com"
        browser.type = .domainSuffix
        browser.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let rule = AppRule(context: context)
        rule.bundleId = "com.example.editor"
        rule.bundleName = "Editor"
        rule.url = URL(fileURLWithPath: "/Applications/Editor.app")
        rule.createdAt = browser.createdAt
        try context.save()
        let browserID = browser.objectID
        let appID = rule.objectID

        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: url, resolution: .createNew)
        let app = AppKind.normal(app: .current, info: (focusedElement: nil, isFocusOnInputContainer: true))
        let keyboard = InputSource.getCurrentInputSource()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let updates = [
            ("keyboardConfigs", ["id": "test-layout", "textColorHex": "#FFFFFF"]),
            ("hotKeyGroups", ["id": "test-group", "inputSourceIds": "test-layout", "createdAt": "2024-01-01T00:00:00Z"]),
        ]
        for (key, record) in updates {
            vm.appKeyboardCache.save(app, keyboard: keyboard)
            json[key] = [record]
            try JSONSerialization.data(withJSONObject: json).write(to: url, options: .atomic)
            XCTAssertEqual(sync.performIncomingSync(), .synced)
            XCTAssertEqual(vm.appKeyboardCache.retrieve(app), keyboard)
            XCTAssertEqual(try context.fetch(BrowserRule.fetchRequest()).first?.objectID, browserID)
            XCTAssertEqual(try context.fetch(AppRule.fetchRequest()).first?.objectID, appID)
        }
        let local = try vm.makeSettingsBackup()
        XCTAssertEqual(local.keyboardConfigs.first?.textColorHex, "#FFFFFF")
        XCTAssertEqual(local.hotKeyGroups.first?.id, "test-group")
    }

    func testIncomingShortcutRefreshesRecorderAndPreservesLegacyTerminalIdentity() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let id = PreferencesVM.showCurrentInputSourceShortcutId
        let name = KeyboardShortcuts.Name(id)
        let first = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let second = KeyboardShortcuts.Shortcut(.k, modifiers: [.command, .option])
        KeyboardShortcuts.setShortcut(first, for: name)
        let data = try vm.exportSettingsBackupData()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var prefs = try XCTUnwrap(json["preferences"] as? [String: Any])
        prefs["terminalRules"] = [["program": "nvim"]]
        json["preferences"] = prefs
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        let terminalID = try XCTUnwrap(vm.preferences.terminalRules?.first?.id)
        var accepted = KeyboardShortcuts.getShortcut(for: name)
        let observer = vm.runtimeRuleChanges.sink {
            accepted = KeyboardShortcuts.getShortcut(for: name)
        }
        defer { observer.cancel() }

        let shortcuts = try JSONEncoder().encode([id: second])
        json["keyboardShortcuts"] = try JSONSerialization.jsonObject(with: shortcuts)
        try JSONSerialization.data(withJSONObject: json).write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(vm.preferences.terminalRules?.first?.id, terminalID)
        XCTAssertEqual(accepted, second)

        let next = try vm.makeSettingsBackup()
        let restored = SettingsBackup(
            app: .current, preferences: next.preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: [id: first]
        )
        try PreferencesVM.encodeSettingsBackup(restored).write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(accepted, first)
    }

    func testRepairOfKnownCorruptionTakesPrecedenceAcrossRelaunch() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.66 }
        try sync.link(url: url, resolution: .createNew)
        var repaired = try vm.readSettingsBackup(from: url)
        try Data("broken".utf8).write(to: url, options: .atomic)
        XCTAssertEqual(sync.performIncomingSync(), .failed)
        vm.update { $0.indicatorOpacity = 0.33 }
        sync.flushPendingAndStop()

        repaired.preferences.indicatorOpacity = 0.77
        let repairedData = try PreferencesVM.encodeSettingsBackup(repaired)
        try repairedData.write(to: url, options: .atomic)
        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.77)
        XCTAssertEqual(try Data(contentsOf: url), repairedData)
    }

    func testRevokingAccessibilityDoesNotUndoRemoteDisableDuringAppearanceEdit() throws {
        let vm = try makePreferencesVM()
        vm.permissionsVM.isAccessibilityEnabled = true
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        sync.setScope(.generalAndSystem, enabled: true)
        vm.update(undoable: false) {
            $0.isEnhancedModeEnabled = true
            $0.indicatorOpacity = 0.8
        }
        try sync.link(url: url, resolution: .createNew)
        vm.update { $0.indicatorOpacity = 0.4 }
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.isEnhancedModeEnabled = false
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        vm.permissionsVM.isAccessibilityEnabled = false
        sync.syncNow()

        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertFalse(sync.syncedRequiresAccessibilityPermission)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnhancedModeEnabled, false)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testRuleEditsCannotReplaceAFileWithInvalidRules() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.isEnableURLSwitchForSafari = false }
        try sync.link(url: url, resolution: .createNew)
        let original = try Data(contentsOf: url)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        json["appRules"] = [[:]]
        let invalid = try JSONSerialization.data(withJSONObject: json)
        try invalid.write(to: url, options: .atomic)
        XCTAssertEqual(sync.performIncomingSync(), .failed)
        vm.update { $0.isEnableURLSwitchForSafari = true }
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertEqual(try Data(contentsOf: url), invalid)

        try original.write(to: url, options: .atomic)
        sync.performIncomingSync()
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.isEnableURLSwitchForSafari, true)

        vm.update { $0.isEnableURLSwitchForSafari = false }
        try invalid.write(to: url, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }

    func testOlderBackupOmittingDelayDoesNotHidePendingDelayEdit() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorHideDelay = 1
            $0.isEnableURLSwitchForSafari = false
        }
        var modern = try vm.makeSettingsBackup()
        var legacy = modern
        legacy.preferences.indicatorHideDelay = nil
        try PreferencesVM.encodeSettingsBackup(legacy).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)

        vm.update { $0.indicatorHideDelay = 2 }
        modern.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(modern).write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertEqual(vm.preferences.indicatorHideDelay, 2)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.indicatorHideDelay, 2)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
    }

    func testGeneratedGroupIdentifiersDoNotMaskRemoteRuleChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
        }
        let data = try vm.exportSettingsBackupData()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["hotKeyGroups"] = [["inputSourceIds": "test-a∆test-b∆"]]
        let original = try JSONSerialization.data(withJSONObject: json)
        try original.write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        let groupID = try XCTUnwrap(vm.makeSettingsBackup().hotKeyGroups.first?.id)

        vm.update { $0.indicatorOpacity = 0.4 }
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        sync.syncNow()

        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertEqual(try vm.makeSettingsBackup().hotKeyGroups.first?.id, groupID)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testSyncRejectsAnEmptyGroupWithoutRemovingLocalGroups() throws {
        let vm = try makePreferencesVM()
        let group = HotKeyGroup(context: vm.container.viewContext)
        group.id = "group-a"
        group.inputSourceIds = "test-a∆test-b"
        group.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        try vm.container.viewContext.save()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: url, resolution: .createNew)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for invalidGroup in [
            ["id": "group-a"],
            ["id": "group-a", "inputSourceIds": "∆"],
            ["id": "group-a", "inputSourceIds": " ∆ "],
        ] {
            json["hotKeyGroups"] = [invalidGroup]
            let invalid = try JSONSerialization.data(withJSONObject: json)
            try invalid.write(to: url, options: .atomic)
            XCTAssertEqual(sync.performIncomingSync(), .failed)
            XCTAssertEqual(try vm.makeSettingsBackup().hotKeyGroups.first?.inputSourceIds, "test-a∆test-b")
            XCTAssertEqual(try Data(contentsOf: url), invalid)
        }
    }

    func testSyncRejectsRulesWithoutMatchValuesBeforeReplacingLocalRules() throws {
        let vm = try makePreferencesVM()
        let context = vm.container.viewContext
        let browser = BrowserRule(context: context)
        browser.value = "example.com"
        browser.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let app = AppRule(context: context)
        app.bundleId = "com.example.test"
        app.bundleName = "Test"
        app.createdAt = browser.createdAt
        app.url = URL(fileURLWithPath: "/Applications/Test.app")
        let config = KeyboardConfig(context: context)
        config.id = "keyboard-a"
        try context.save()

        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: url, resolution: .createNew)
        let original = try Data(contentsOf: url)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        for (key, field) in [("browserRules", "value"), ("appRules", "bundleId"), ("keyboardConfigs", "id")] {
            var records = try XCTUnwrap(json[key] as? [[String: Any]])
            for value in [nil, "", " "] as [String?] {
                records[0][field] = value
                var invalid = json
                invalid[key] = records
                let data = try JSONSerialization.data(withJSONObject: invalid)
                try data.write(to: url, options: .atomic)
                XCTAssertEqual(sync.performIncomingSync(), .failed, key)
                let local = try vm.makeSettingsBackup()
                XCTAssertEqual(local.browserRules.first?.value, "example.com")
                XCTAssertEqual(local.appRules.first?.bundleId, "com.example.test")
                XCTAssertEqual(local.keyboardConfigs.first?.id, "keyboard-a")
                XCTAssertEqual(try Data(contentsOf: url), data)
            }
        }
    }

    func testRecreatingFileValidatesNewlyEnabledRulesBeforeImportingCachedGroups() throws {
        let vm = try makePreferencesVM()
        let group = HotKeyGroup(context: vm.container.viewContext)
        group.id = "group-a"
        group.inputSourceIds = "test-a∆test-b"
        try vm.container.viewContext.save()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        sync.setScope(.rulesAndShortcuts, enabled: false)
        let url = tempDirectory.appendingPathComponent("settings.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: vm.exportSettingsBackupData()) as? [String: Any])
        json["hotKeyGroups"] = [[:]]
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        try FileManager.default.removeItem(at: url)
        sync.setScope(.rulesAndShortcuts, enabled: true)

        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertEqual(try vm.makeSettingsBackup().hotKeyGroups.first?.id, "group-a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testRemoteSystemChangeSurvivesFailureToRecreateFileAfterCachedImport() throws {
        guard geteuid() != 0 else { throw XCTSkip("Root can write to a read-only directory") }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.isShowIconInMenuBar = true }
        try sync.link(url: url, resolution: .createNew)
        var remote = try vm.readSettingsBackup(from: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path) }
        sync.setScope(.generalAndSystem, enabled: true)
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertTrue(vm.preferences.isShowIconInMenuBar)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDirectory.path)
        remote.preferences.isShowIconInMenuBar = false
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.isShowIconInMenuBar, false)
    }

    func testSyncRejectsBlankTerminalProgramsAndShortcutNamesBeforeApplyingRules() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let id = PreferencesVM.showCurrentInputSourceShortcutId
        let name = KeyboardShortcuts.Name(id)
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        KeyboardShortcuts.setShortcut(shortcut, for: name)
        vm.update(undoable: false) { $0.terminalRules = [TerminalRule(program: "nvim")] }
        try sync.link(url: url, resolution: .createNew)
        let original = try vm.readSettingsBackup(from: url)
        var invalidRule = original
        invalidRule.preferences.terminalRules = [TerminalRule(program: "  ")]
        let invalidShortcut = SettingsBackup(
            app: original.app,
            exportedAt: original.exportedAt,
            preferences: original.preferences,
            appRules: original.appRules,
            browserRules: original.browserRules,
            keyboardConfigs: original.keyboardConfigs,
            hotKeyGroups: original.hotKeyGroups,
            keyboardShortcuts: ["": shortcut]
        )
        for invalid in [invalidRule, invalidShortcut] {
            let data = try PreferencesVM.encodeSettingsBackup(invalid)
            try data.write(to: url, options: .atomic)
            XCTAssertEqual(sync.performIncomingSync(), .failed)
            XCTAssertEqual(vm.preferences.terminalRules?.first?.program, "nvim")
            XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), shortcut)
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    func testAddingBrowserAndTerminalRulesKeepsDraftsLocalUntilCompleted() throws {
        let vm = try makePreferencesVM()
        vm.update(undoable: false) {
            $0.terminalRules = []
            $0.isEnableURLSwitchForSafari = false
        }
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: url, resolution: .createNew)

        let selection = RulesSelectionState()
        BrowserRulesListColumn.addNewRule(preferencesVM: vm, rulesSelection: selection)
        TerminalRulesListColumn.addNewRule(preferencesVM: vm, rulesSelection: selection)
        let browser = try XCTUnwrap(vm.container.viewContext.fetch(BrowserRule.fetchRequest()).first)
        var terminal = try XCTUnwrap(vm.terminalRules.first)
        XCTAssertEqual(sync.flushOutgoingSync(), .noChanges)
        var remote = try vm.readSettingsBackup(from: url)
        XCTAssertTrue(remote.browserRules.isEmpty)
        XCTAssertEqual(remote.preferences.terminalRules, [])

        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        XCTAssertEqual(sync.performIncomingSync(), .synced)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertNotNil(browser.managedObjectContext)
        XCTAssertEqual(vm.terminalRules.first?.id, terminal.id)

        vm.updateBrowserRule(
            browser, type: .domain, value: "example.com", sample: "", inputSourceId: "",
            hideIndicator: true, keyboardRestoreStrategy: nil
        )
        terminal.program = "nvim"
        vm.saveTerminalRule(terminal)
        XCTAssertEqual(sync.syncNow(), .synced)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.browserRules.map(\.value), ["example.com"])
        XCTAssertEqual(saved.preferences.terminalRules?.map(\.program), ["nvim"])
    }

    func testDraftRulesAreNotWrittenWhenCreatingOrReplacingASyncFile() throws {
        let vm = try makePreferencesVM()
        let selection = RulesSelectionState()
        BrowserRulesListColumn.addNewRule(preferencesVM: vm, rulesSelection: selection)
        TerminalRulesListColumn.addNewRule(preferencesVM: vm, rulesSelection: selection)
        let sync = makeSyncManager(for: vm)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        try sync.link(url: url, resolution: .createNew)
        try sync.link(url: url, resolution: .overwriteWithCurrent)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertTrue(saved.browserRules.isEmpty)
        XCTAssertFalse(saved.preferences.terminalRules?.contains { $0.program.isEmpty } == true)
        XCTAssertEqual(sync.syncNow(), .noChanges)
        XCTAssertEqual(try vm.makeSettingsBackup().browserRules.first?.value, "")
        XCTAssertTrue(vm.terminalRules.contains { $0.program.isEmpty })
    }

    func testReturningEmptyDirectoryRetriesOnlyPendingChanges() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let folder = tempDirectory.appendingPathComponent("linked", isDirectory: true)
        let url = folder.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)

        for (index, opacity) in [0.4, 0.6].enumerated() {
            try FileManager.default.removeItem(at: folder)
            XCTAssertEqual(sync.performIncomingSync(), .failed)
            vm.update { $0.indicatorOpacity = opacity }
            XCTAssertEqual(sync.flushOutgoingSync(), .failed)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            if index == 0 {
                sync.performFallbackCheckIfNeeded()
            } else {
                XCTAssertEqual(sync.performIncomingSync(), .synced)
            }
            XCTAssertNil(sync.status.errorMessage)
            XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, opacity)
        }

        try FileManager.default.removeItem(at: url)
        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(sync.status.errorMessage, SettingsSyncError.fileNotFound.localizedDescription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testDisablingInvalidRulesClearsErrorForRemainingScopes() throws {
        let vm = try makePreferencesVM()
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        sync.setScope(.rulesAndShortcuts, enabled: false)
        let url = tempDirectory.appendingPathComponent("settings.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: vm.exportSettingsBackupData()) as? [String: Any])
        json["appRules"] = [[:]]
        let original = try JSONSerialization.data(withJSONObject: json)
        try original.write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        sync.setScope(.rulesAndShortcuts, enabled: true)
        XCTAssertNotNil(sync.status.errorMessage)

        sync.setScope(.rulesAndShortcuts, enabled: false)
        XCTAssertNil(sync.status.errorMessage)
        sync.performFallbackCheckIfNeeded()
        XCTAssertNil(sync.status.errorMessage)
        XCTAssertEqual(try Data(contentsOf: url), original)

        vm.update { $0.indicatorOpacity = 0.4 }
        var remote = try vm.readSettingsBackup(from: url)
        remote.preferences.indicatorOpacity = 0.6
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.4)

        sync.setScope(.rulesAndShortcuts, enabled: true)
        XCTAssertNotNil(sync.status.errorMessage)
    }

    func testLocalOnlyEditsLeaveDeletedFileMissingUntilManualSync() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.isAutoAppearanceMode = true
            $0.appearanceMode = .dark
            $0.isShowIconInMenuBar = true
            $0.terminalRules = []
        }
        try sync.link(url: url, resolution: .createNew)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(sync.performIncomingSync(), .failed)

        func checkFileIsStillMissing() {
            sync.flushOutgoingSync()
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            XCTAssertEqual(sync.status.errorMessage, SettingsSyncError.fileNotFound.localizedDescription)
        }
        vm.update { $0.isShowIconInMenuBar = false }
        checkFileIsStillMissing()
        BrowserRulesListColumn.addNewRule(preferencesVM: vm, rulesSelection: RulesSelectionState())
        checkFileIsStillMissing()
        TerminalRulesListColumn.addNewRule(preferencesVM: vm, rulesSelection: RulesSelectionState())
        checkFileIsStillMissing()
        AppearanceSettingsView.appearanceModeBinding(for: vm).wrappedValue = .light
        checkFileIsStillMissing()

        XCTAssertEqual(sync.syncNow(), .synced)
        let restored = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(restored.preferences.isShowIconInMenuBar, true)
        XCTAssertTrue(restored.browserRules.isEmpty)
        XCTAssertEqual(restored.preferences.terminalRules, [])
    }

    func testDisabledScopeEditDoesNotRecreateFileWhenFolderReturns() throws {
        let vm = try makePreferencesVM()
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let folder = tempDirectory.appendingPathComponent("linked", isDirectory: true)
        let url = folder.appendingPathComponent("settings.json")
        var legacy = try vm.makeSettingsBackup()
        legacy.preferences.indicatorHideDelay = nil
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try PreferencesVM.encodeSettingsBackup(legacy).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        try FileManager.default.removeItem(at: folder)
        vm.update { $0.isShowIconInMenuBar.toggle() }
        sync.flushOutgoingSync()
        XCTAssertEqual(sync.status.errorMessage, SettingsSyncError.parentDirectoryMissing.localizedDescription)
        XCTAssertFalse(sync.pendingLocalPush)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        sync.performFallbackCheckIfNeeded()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        vm.update { $0.indicatorOpacity = 0.55 }
        XCTAssertEqual(sync.flushOutgoingSync(), .synced)
        XCTAssertEqual(try vm.readSettingsBackup(from: url).preferences.indicatorOpacity, 0.55)
    }

    func testManualSyncDoesNotScheduleRecreationForDanglingSymlink() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let folder = tempDirectory.appendingPathComponent("linked", isDirectory: true)
        let target = folder.appendingPathComponent("settings.json")
        let link = tempDirectory.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "linked/settings.json")
        try sync.link(url: link, resolution: .createNew)
        try FileManager.default.removeItem(at: folder)
        XCTAssertEqual(sync.syncNow(), .failed)
        XCTAssertEqual(sync.status.errorMessage, SettingsSyncError.parentDirectoryMissing.localizedDescription)
        XCTAssertFalse(sync.pendingLocalPush)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        sync.performFallbackCheckIfNeeded()
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "linked/settings.json")
    }

    func testLocalOnlyEditDoesNotOverrideARepairAfterFailedOutgoingSync() throws {
        try checkRepairAfterLocalOnlyEdit(duringOutgoingSync: true)
    }

    func testLocalOnlyEditDoesNotOverrideARepairAfterFailedIncomingSync() throws {
        try checkRepairAfterLocalOnlyEdit(duringOutgoingSync: false)
    }

    private func checkRepairAfterLocalOnlyEdit(duringOutgoingSync: Bool) throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        try sync.link(url: url, resolution: .createNew)
        var repaired = try vm.readSettingsBackup(from: url)
        vm.update { $0.isShowIconInMenuBar.toggle() }
        try Data("broken".utf8).write(to: url, options: .atomic)
        XCTAssertEqual(duringOutgoingSync ? sync.flushOutgoingSync() : sync.performIncomingSync(), .failed)

        vm.update { $0.indicatorOpacity = 0.4 }
        repaired.preferences.indicatorOpacity = 0.6
        let data = try PreferencesVM.encodeSettingsBackup(repaired)
        try data.write(to: url, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.6)
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testRepairRespectsWhichScopesWereEditedBeforeCorruptionAcrossRestart() throws {
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.indicatorOpacity = 0.8
            $0.isEnableURLSwitchForSafari = false
            $0.isEnableURLSwitchForChrome = false
        }
        try sync.link(url: url, resolution: .createNew)
        var repaired = try vm.readSettingsBackup(from: url)
        vm.update { $0.isEnableURLSwitchForSafari = true }
        try Data("broken".utf8).write(to: url, options: .atomic)
        XCTAssertEqual(sync.performIncomingSync(), .failed)
        vm.update { $0.indicatorOpacity = 0.4 }
        sync.flushPendingAndStop()

        repaired.preferences.isEnableURLSwitchForChrome = true
        repaired.preferences.indicatorOpacity = 0.6
        try PreferencesVM.encodeSettingsBackup(repaired).write(to: url, options: .atomic)
        let reopened = makeSyncManager(for: vm)
        defer { reopened.stopSyncing() }
        reopened.start()
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.6)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.6)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForChrome, false)
    }

    func testFallbackDetectsReplacementDuringFirstImport() throws {
        let vm = try makePreferencesVM()
        let url = tempDirectory.appendingPathComponent("settings.json")
        var remote = try vm.makeSettingsBackup()
        remote.preferences.indicatorOpacity = 0.8
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url)
        remote.preferences.indicatorOpacity = 0.4
        let newerData = try PreferencesVM.encodeSettingsBackup(remote)
        var replaced = false
        let sync = makeSyncManager(for: vm, debounceInterval: 10, onAfterImport: {
            guard !replaced else { return }
            replaced = true
            do {
                try newerData.write(to: url, options: .atomic)
            } catch {
                XCTFail("Could not simulate an external save: \(error)")
            }
        })
        defer { sync.stopSyncing() }
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertTrue(replaced)
        sync.performFallbackCheckIfNeeded()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(try Data(contentsOf: url), newerData)
    }

    func testLegacyShortcutForModeAwareSourceSurvivesAppearanceEdit() throws {
        let sources = InputSource.sources
        let installedKeys = Set(sources.map(\.persistentIdentifier))
        guard let source = sources.first(where: { !installedKeys.contains($0.id) }) else {
            throw XCTSkip("Requires an input source with a separate mode identifier")
        }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        let original = try vm.makeSettingsBackup()
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let legacy = SettingsBackup(
            app: original.app,
            preferences: original.preferences,
            appRules: original.appRules,
            browserRules: original.browserRules,
            keyboardConfigs: original.keyboardConfigs,
            hotKeyGroups: original.hotKeyGroups,
            keyboardShortcuts: [source.id: shortcut]
        )
        try PreferencesVM.encodeSettingsBackup(legacy).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        let name = KeyboardShortcuts.Name(source.persistentIdentifier)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), shortcut)
        vm.update { $0.indicatorOpacity = 0.4 }
        XCTAssertEqual(sync.syncNow(), .synced)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(saved.keyboardShortcuts[source.persistentIdentifier], shortcut)
        XCTAssertNil(saved.keyboardShortcuts[source.id])
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), shortcut)
    }

    func testEnabledSourceMigratesPreviouslyUnavailableShortcutBeforeSync() throws {
        let center = NotificationCenter()
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM(inputSourceNotificationCenter: center)
        let sources = InputSource.sources
        let persistentKeys = Set(sources.map(\.persistentIdentifier))
        guard let source = sources.first(where: { !persistentKeys.contains($0.id) }) else {
            throw XCTSkip("Requires an input source with a separate mode identifier")
        }
        let oldName = KeyboardShortcuts.Name(source.id)
        let name = KeyboardShortcuts.Name(source.persistentIdentifier)
        let shortcut = try unusedTestShortcut()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) { $0.indicatorOpacity = 0.8 }
        KeyboardShortcuts.setShortcut(shortcut, for: name)
        try sync.link(url: url, resolution: .createNew)
        KeyboardShortcuts.setShortcut(nil, for: name)
        KeyboardShortcuts.setShortcut(shortcut, for: oldName)

        var received = false
        let observation = vm.enabledInputSourceChanges.sink {
            received = true
            XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), shortcut)
        }
        defer { observation.cancel() }
        center.post(name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil)
        waitUntil { received }
        XCTAssertTrue(received)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: oldName))
        vm.update { $0.indicatorOpacity = 0.4 }
        XCTAssertEqual(sync.syncNow(), .synced)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.keyboardShortcuts[source.persistentIdentifier], shortcut)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
    }

    func testRestoringSharedShortcutOwnerDoesNotRecreateDeletedFile() throws {
        try checkRestoringSharedShortcutOwner(deleteFile: true, owners: { [$0] })
    }

    func testRestoringSharedShortcutOwnerDoesNotMaskRemoteRuleChange() throws {
        try checkRestoringSharedShortcutOwner(deleteFile: false, owners: { [$0] })
    }

    func testComputedOwnerForLegacyFileDoesNotRecreateDeletedFile() throws {
        try checkRestoringSharedShortcutOwner(deleteFile: true, owners: { _ in nil })
    }

    func testComputedOwnerForEmptyOwnerListDoesNotMaskRemoteRuleChange() throws {
        try checkRestoringSharedShortcutOwner(deleteFile: false, owners: { _ in [] })
    }

    private func checkRestoringSharedShortcutOwner(deleteFile: Bool, owners: (String) -> Set<String>?) throws {
        let vm = try makePreferencesVM()
        let id = try XCTUnwrap(InputSource.sources.first?.persistentIdentifier)
        var available = false
        let sync = makeSyncManager(for: vm, debounceInterval: 10, onAfterImport: {
            vm.update(undoable: false) { $0.shortcutOwnerIDs = available ? [id] : [] }
        })
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        var preferences = SettingsBackupPreferences(vm.preferences)
        preferences.isEnableURLSwitchForSafari = false
        preferences.shortcutOwnerIDs = owners(id)
        var remote = SettingsBackup(
            app: .current, preferences: preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: [id: try unusedTestShortcut()]
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        XCTAssertEqual(vm.preferences.shortcutOwnerIDs, [])
        if deleteFile {
            try FileManager.default.removeItem(at: url)
        } else {
            remote.preferences.isEnableURLSwitchForSafari = true
            try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        }

        available = true
        vm.update(undoable: false) { $0.shortcutOwnerIDs = [id] }
        sync.flushOutgoingSync()
        if deleteFile {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        } else {
            XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
            let saved = try vm.readSettingsBackup(from: url)
            XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
            XCTAssertEqual(vm.preferences.shortcutOwnerIDs, [id])
            XCTAssertEqual(saved.preferences.shortcutOwnerIDs, remote.preferences.shortcutOwnerIDs)
            XCTAssertEqual(try Data(contentsOf: url), try PreferencesVM.encodeSettingsBackup(remote))
        }
    }

    func testLegacyModifierMigrationDoesNotMaskRemoteRuleChange() throws {
        let sources = InputSource.sources
        let persistentKeys = Set(sources.map(\.persistentIdentifier))
        guard let source = sources.first(where: { !persistentKeys.contains($0.id) }) else {
            throw XCTSkip("Requires an input source with a separate mode identifier")
        }
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm, debounceInterval: 10)
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        vm.update(undoable: false) {
            $0.isEnableURLSwitchForSafari = false
            $0.indicatorOpacity = 0.8
            $0.shortcutModeInputSourceMapping = [source.id: .singleModifier]
            $0.singleModifierTriggerInputSourceMapping = [source.id: .doublePress]
            $0.singleModifierInputSourceMapping = [source.id: ModifierCombo(keys: [.leftOption])]
        }
        try sync.link(url: url, resolution: .createNew)
        var remote = try vm.readSettingsBackup(from: url)
        vm.migrateShortcutPreferencesIfNeed()
        vm.update { $0.indicatorOpacity = 0.4 }
        remote.preferences.isEnableURLSwitchForSafari = true
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url, options: .atomic)
        XCTAssertEqual(sync.syncNow(), .synced)
        XCTAssertTrue(vm.preferences.isEnableURLSwitchForSafari)
        let saved = try vm.readSettingsBackup(from: url)
        XCTAssertEqual(saved.preferences.isEnableURLSwitchForSafari, true)
        XCTAssertEqual(saved.preferences.indicatorOpacity, 0.4)
        XCTAssertEqual(saved.preferences.shortcutModeInputSourceMapping?[source.persistentIdentifier], .singleModifier)
        XCTAssertEqual(saved.preferences.singleModifierTriggerInputSourceMapping?[source.persistentIdentifier], .doublePress)
        XCTAssertEqual(saved.preferences.singleModifierInputSourceMapping?[source.persistentIdentifier], ModifierCombo(keys: [.leftOption]))
    }

    func testEnabledSourceRestoresModifierBindingsBeforeObserversRefresh() throws {
        let center = NotificationCenter()
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM(inputSourceNotificationCenter: center)
        let sources = InputSource.sources
        let persistentKeys = Set(sources.map(\.persistentIdentifier))
        guard let source = sources.first(where: { !persistentKeys.contains($0.id) }),
              let mode = source.inputModeID else {
            throw XCTSkip("Requires an input source with a separate mode identifier")
        }
        let combo = ModifierCombo(keys: [.leftOption])
        vm.update(undoable: false) {
            $0.shortcutModeInputSourceMapping = [mode: .singleModifier]
            $0.singleModifierTriggerInputSourceMapping = [mode: .doublePress]
            $0.singleModifierInputSourceMapping = [mode: combo]
        }
        var received = false
        let observation = vm.enabledInputSourceChanges.sink {
            received = true
            XCTAssertEqual(vm.shortcutMode(for: source), .singleModifier)
            XCTAssertEqual(vm.singleModifierTrigger(for: source), .doublePress)
            XCTAssertEqual(vm.modifierCombo(for: source), combo)
            XCTAssertEqual(vm.preferences.singleModifierInputSourceMapping?[source.persistentIdentifier], combo)
        }
        defer { observation.cancel() }
        center.post(name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil)
        waitUntil { received }
        XCTAssertTrue(received)
        XCTAssertFalse(vm.undoManager.canUndo)
    }

    func testRemovingLegacyShortcutAfterTemporaryEnablementClearsMigratedBinding() throws {
        try checkShortcutAfterTemporaryEnablement(existingShortcut: nil)
    }

    func testRemovingLegacyShortcutAfterTemporaryEnablementPreservesExistingBinding() throws {
        try checkShortcutAfterTemporaryEnablement(existingShortcut: .init(.k, modifiers: [.command, .option]))
    }

    private func checkShortcutAfterTemporaryEnablement(existingShortcut: KeyboardShortcuts.Shortcut?) throws {
        final class TemporarySource: InputSource {
            override var id: String { "temporary-layout" }
            override var inputModeID: String? { "temporary-mode" }
        }

        let source = TemporarySource(tisInputSource: InputSource.getCurrentInputSource().tisInputSource)
        let mode = try XCTUnwrap(source.inputModeID)
        let name = KeyboardShortcuts.Name(source.persistentIdentifier)
        let vm = try makePreferencesVM()
        let sync = makeSyncManager(for: vm)
        vm.settingsSync = sync
        defer { sync.stopSyncing() }
        let url = tempDirectory.appendingPathComponent("settings.json")
        let shortcut = KeyboardShortcuts.Shortcut(.j, modifiers: [.command, .option])
        let local = try vm.makeSettingsBackup()
        let remote = SettingsBackup(
            app: .current,
            preferences: local.preferences,
            appRules: [], browserRules: [], keyboardConfigs: [], hotKeyGroups: [],
            keyboardShortcuts: local.keyboardShortcuts.merging([mode: shortcut]) { _, new in new }
        )
        try PreferencesVM.encodeSettingsBackup(remote).write(to: url)
        try sync.link(url: url, resolution: .loadFromFile)
        sync.setScope(.rulesAndShortcuts, enabled: false)
        KeyboardShortcuts.setShortcut(existingShortcut, for: name)
        vm.migrateShortcutPreferencesIfNeed(inputSources: [source])
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), existingShortcut ?? shortcut)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .init(mode)))

        try PreferencesVM.encodeSettingsBackup(local).write(to: url, options: .atomic)
        sync.setScope(.rulesAndShortcuts, enabled: true)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), existingShortcut)
    }
}
