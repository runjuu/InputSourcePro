import Combine
import CoreData
import KeyboardShortcuts
import XCTest
@testable import Input_Source_Pro

@MainActor
final class RuntimeRuleChangeNotifierTests: XCTestCase {
    private var cancellables: Set<AnyCancellable> = []

    override func tearDown() {
        cancellables.removeAll()
        super.tearDown()
    }

    func testChangesDoesNotEmitInitialVersion() {
        let notifier = RuntimeRuleChangeNotifier()
        var emissionCount = 0

        notifier.changes
            .sink { emissionCount += 1 }
            .store(in: &cancellables)

        XCTAssertEqual(emissionCount, 0)
    }

    func testNotifyIncrementsVersionAndEmitsChange() {
        let notifier = RuntimeRuleChangeNotifier()
        var emissionCount = 0

        notifier.changes
            .sink { emissionCount += 1 }
            .store(in: &cancellables)

        notifier.notify()
        notifier.notify()

        XCTAssertEqual(notifier.version, 2)
        XCTAssertEqual(emissionCount, 2)
    }

    func testRuleActiveIconColumnsAccountsForWarningAndKeyboardSlots() {
        let warningOnly = RuleActiveIconColumns(hideIndicator: true, warningOnly: true)
        XCTAssertEqual(warningOnly.trailingSlotWidth, RuleSettingIconStyle.size)
        XCTAssertEqual(warningOnly.alignedColumnsWidth, RuleSettingIconStyle.size * 2 + 6)
        XCTAssertTrue(warningOnly.shouldAlign(inListWidth: 220))

        let withKeyboardAndWarning = RuleActiveIconColumns(
            hideIndicator: true,
            warningBeforeKeyboard: true,
            forcedKeyboard: true,
            warningOnly: true
        )
        XCTAssertEqual(withKeyboardAndWarning.trailingSlotWidth, 22)
        XCTAssertEqual(
            withKeyboardAndWarning.alignedColumnsWidth,
            RuleSettingIconStyle.size * 2 + 22 + 12
        )
        XCTAssertFalse(withKeyboardAndWarning.shouldAlign(inListWidth: 220))
        XCTAssertTrue(withKeyboardAndWarning.shouldAlign(inListWidth: 260))
    }

    func testRuleSearchFilterMatchesAcrossFieldsAndTokens() {
        XCTAssertTrue(RuleSearchFilter.matches(query: "", fields: ["Safari"]))
        XCTAssertTrue(RuleSearchFilter.matches(query: "   \n ", fields: [nil]))
        XCTAssertTrue(RuleSearchFilter.matches(query: "saf", fields: ["Safari", "com.apple.Safari"]))
        XCTAssertTrue(RuleSearchFilter.matches(query: "apple us", fields: ["Safari", "com.apple.Safari", "ABC - US"]))
        XCTAssertFalse(RuleSearchFilter.matches(query: "chrome", fields: ["Safari", "com.apple.Safari"]))
        XCTAssertFalse(RuleSearchFilter.matches(query: "safari", fields: [nil, ""]))
    }

    func testRuleDeletionPolicyRequiresConfirmationOnlyForMultipleItems() {
        XCTAssertFalse(RuleDeletionPolicy.requiresConfirmation(count: 0))
        XCTAssertFalse(RuleDeletionPolicy.requiresConfirmation(count: 1))
        XCTAssertTrue(RuleDeletionPolicy.requiresConfirmation(count: 2))
        XCTAssertTrue(RuleDeletionPolicy.requiresConfirmation(count: 10))
    }

    func testUndoAndRedoForPreferencesAppRuleBrowserRuleAndTerminalRule() throws {
        let keys = [
            "indicatorOpacity",
            "indicatorAnimationSpeed",
            "indicatorHideDelay",
            "isActiveWhenSwitchApp",
            "terminalRules",
        ]
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer {
            for key in keys {
                if let value = domain[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }

        let container = NSPersistentContainer(
            name: "Main",
            managedObjectModel: PreferencesVM.managedObjectModel
        )
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]

        let loadExpectation = expectation(description: "Load in-memory store")
        container.loadPersistentStores { _, error in
            XCTAssertNil(error)
            loadExpectation.fulfill()
        }
        wait(for: [loadExpectation], timeout: 5)

        let permissionsVM = PermissionsVM()
        let vm = PreferencesVM(permissionsVM: permissionsVM, container: container)
        vm.resetUndoHistory()

        // 1. Preferences undo / redo
        let initialOpacity = vm.preferences.indicatorOpacity
        let initialAnimationSpeed = vm.preferences.indicatorAnimationSpeed
        let initialHideDelay = vm.preferences.indicatorHideDelay
        vm.update {
            $0.indicatorOpacity = 0.42
            $0.indicatorAnimationSpeed = 1.6
            $0.indicatorHideDelay = 2.4
        }
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.42, accuracy: 0.001)
        XCTAssertEqual(vm.preferences.indicatorAnimationSpeed, 1.6, accuracy: 0.001)
        XCTAssertEqual(vm.preferences.indicatorHideDelay, 2.4, accuracy: 0.001)
        XCTAssertTrue(vm.undoManager.canUndo)

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, initialOpacity, accuracy: 0.001)
        XCTAssertEqual(vm.preferences.indicatorAnimationSpeed, initialAnimationSpeed, accuracy: 0.001)
        XCTAssertEqual(vm.preferences.indicatorHideDelay, initialHideDelay, accuracy: 0.001)
        XCTAssertTrue(vm.undoManager.canRedo)

        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.42, accuracy: 0.001)
        XCTAssertEqual(vm.preferences.indicatorAnimationSpeed, 1.6, accuracy: 0.001)
        XCTAssertEqual(vm.preferences.indicatorHideDelay, 2.4, accuracy: 0.001)

        // 2. AppRule undo / redo
        vm.resetUndoHistory()
        let appRule = vm.addAppCustomization(
            URL(fileURLWithPath: "/Applications/Safari.app"),
            bundleId: "com.apple.Safari"
        )
        vm.setHideIndicator(appRule, true)
        XCTAssertTrue(appRule.hideIndicator)

        vm.undoManager.undo()
        XCTAssertFalse(appRule.hideIndicator)

        vm.undoManager.redo()
        XCTAssertTrue(appRule.hideIndicator)

        // 3. BrowserRule delete undo / redo
        vm.resetUndoHistory()
        let browserRule = vm.addBrowserRule(
            type: .domainSuffix,
            value: "example.com",
            sample: "https://example.com",
            inputSourceId: "",
            hideIndicator: false,
            keyboardRestoreStrategy: nil
        )
        vm.undoManager.endUndoGrouping()
        vm.undoManager.beginUndoGrouping()
        vm.deleteBrowserRule(browserRule)
        XCTAssertEqual(try container.viewContext.fetch(BrowserRule.fetchRequest()).count, 0)

        vm.undoManager.undo()
        XCTAssertEqual(try container.viewContext.fetch(BrowserRule.fetchRequest()).count, 1)

        vm.undoManager.redo()
        XCTAssertEqual(try container.viewContext.fetch(BrowserRule.fetchRequest()).count, 0)

        // 4. TerminalRule save / delete undo / redo
        vm.resetUndoHistory()
        let terminalRule = TerminalRule(
            program: "nvim",
            hideIndicator: true
        )
        vm.saveTerminalRule(terminalRule)
        XCTAssertTrue(vm.terminalRules.contains(where: { $0.id == terminalRule.id }))

        vm.undoManager.undo()
        XCTAssertFalse(vm.terminalRules.contains(where: { $0.id == terminalRule.id }))

        vm.undoManager.redo()
        XCTAssertTrue(vm.terminalRules.contains(where: { $0.id == terminalRule.id }))
    }

    func testShowCurrentInputSourceDefaultsUndoRedoAndSettingsBackup() throws {
        let keys = [
            "showCurrentInputSourceShortcutMode",
            "showCurrentInputSourceSingleModifierTrigger",
            "showCurrentInputSourceModifierCombo",
        ]
        let shortcutName = KeyboardShortcuts.Name(PreferencesVM.showCurrentInputSourceShortcutId)
        let previousShortcut = KeyboardShortcuts.getShortcut(for: shortcutName)
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer {
            for key in keys {
                if let value = domain[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
            KeyboardShortcuts.setShortcut(previousShortcut, for: shortcutName)
        }

        for key in keys {
            defaults.removeObject(forKey: key)
        }
        KeyboardShortcuts.setShortcut(nil, for: shortcutName)

        let container = NSPersistentContainer(
            name: "Main",
            managedObjectModel: PreferencesVM.managedObjectModel
        )
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]

        let loadExpectation = expectation(description: "Load in-memory store")
        container.loadPersistentStores { _, error in
            XCTAssertNil(error)
            loadExpectation.fulfill()
        }
        wait(for: [loadExpectation], timeout: 5)

        let vm = PreferencesVM(permissionsVM: PermissionsVM(), container: container)
        vm.resetUndoHistory()

        // 1. Defaults are empty / keyboard shortcut mode
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .keyboardShortcut)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .singlePress)
        XCTAssertNil(vm.showCurrentInputSourceCombo())
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: shortcutName))

        // 2. Undo / Redo for mode, trigger, and modifier combo
        let combo = ModifierCombo(keys: [.rightOption])
        vm.updateShowCurrentInputSourceMode(.singleModifier)
        vm.updateShowCurrentInputSourceTrigger(.doublePress)
        vm.updateShowCurrentInputSourceCombo(combo)
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .singleModifier)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .doublePress)
        XCTAssertEqual(vm.showCurrentInputSourceCombo(), combo)
        XCTAssertTrue(vm.undoManager.canUndo)

        vm.undoManager.undo()
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .keyboardShortcut)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .singlePress)
        XCTAssertNil(vm.showCurrentInputSourceCombo())
        XCTAssertTrue(vm.undoManager.canRedo)

        vm.undoManager.redo()
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .singleModifier)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .doublePress)
        XCTAssertEqual(vm.showCurrentInputSourceCombo(), combo)

        // 3. SettingsBackup export / import round-trip (preferences + KeyboardShortcuts)
        let shortcut = KeyboardShortcuts.Shortcut(.i, modifiers: [.command, .shift])
        KeyboardShortcuts.setShortcut(shortcut, for: shortcutName)
        let exportedData = try vm.exportSettingsBackupData()

        // Mutate state and clear shortcut before importing back
        vm.updateShowCurrentInputSourceMode(.keyboardShortcut)
        vm.updateShowCurrentInputSourceTrigger(.singlePress)
        vm.updateShowCurrentInputSourceCombo(nil)
        KeyboardShortcuts.setShortcut(nil, for: shortcutName)

        let decodedBackup = try PreferencesVM.decodeSettingsBackup(from: exportedData)
        XCTAssertEqual(decodedBackup.preferences.showCurrentInputSourceShortcutMode, .singleModifier)
        XCTAssertEqual(decodedBackup.preferences.showCurrentInputSourceSingleModifierTrigger, .doublePress)
        XCTAssertEqual(decodedBackup.preferences.showCurrentInputSourceModifierCombo, combo)
        XCTAssertEqual(decodedBackup.keyboardShortcuts[PreferencesVM.showCurrentInputSourceShortcutId], shortcut)

        try vm.importSettingsBackup(decodedBackup)
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .singleModifier)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .doublePress)
        XCTAssertEqual(vm.showCurrentInputSourceCombo(), combo)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: shortcutName), shortcut)

        // Importing a backup without this shortcut resets it
        let emptyBackup = SettingsBackup(
            app: .current,
            preferences: SettingsBackupPreferences(),
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )
        try vm.importSettingsBackup(emptyBackup)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: shortcutName))
    }
}
