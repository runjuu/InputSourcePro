import Carbon
import Combine
import KeyboardShortcuts
import XCTest
@testable import Input_Source_Pro

@MainActor
func unusedTestShortcut() throws -> KeyboardShortcuts.Shortcut {
    let stored = Set(KeyboardShortcuts.storedNames.compactMap { KeyboardShortcuts.getShortcut(for: $0) })
    let keys: [KeyboardShortcuts.Key] = [.f20, .f19, .f18, .f17, .f16, .f15, .f14, .f13]
    for key in keys {
        let shortcut = KeyboardShortcuts.Shortcut(key, modifiers: [.command, .option, .control, .shift])
        if !stored.contains(shortcut) { return shortcut }
    }
    throw XCTSkip("The available test shortcuts are already assigned")
}

final class ShortcutConflictTests: XCTestCase {
    private let abc = ShortcutAssignment(id: "abc", displayName: "ABC", shortcut: "⌘⇧A")
    private let pinyin = ShortcutAssignment(id: "pinyin", displayName: "Pinyin", shortcut: "⌘⇧B")
    private let functionKeys = ShortcutAssignment(
        id: "toggle-function-keys",
        displayName: "Toggle Function Keys",
        shortcut: "⌘⇧F"
    )

    private var assignments: [ShortcutAssignment<String>] {
        [abc, pinyin, functionKeys]
    }

    func testIgnoresTheRecorderThatIsBeingEdited() {
        XCTAssertNil(ShortcutConflict.owner(of: "⌘⇧A", excluding: "abc", in: assignments))
    }

    func testFindsTheExistingOwnerOfADuplicateShortcut() {
        let conflict = ShortcutConflict.owner(of: "⌘⇧A", excluding: "pinyin", in: assignments)

        XCTAssertEqual(conflict?.id, "abc")
        XCTAssertEqual(conflict?.displayName, "ABC")
    }

    func testStillConflictsWhenAnotherOwnerAlreadySharesTheShortcut() {
        let duplicateFunctionKeys = ShortcutAssignment(
            id: "toggle-function-keys",
            displayName: "Toggle Function Keys",
            shortcut: "⌘⇧A"
        )
        let conflict = ShortcutConflict.owner(
            of: "⌘⇧A",
            excluding: "abc",
            in: [abc, duplicateFunctionKeys]
        )

        XCTAssertEqual(conflict?.id, "toggle-function-keys")
    }

    func testFindsConflictAgainstFunctionKeysToggle() {
        let conflict = ShortcutConflict.owner(
            of: "⌘⇧F",
            excluding: "unrelated",
            in: assignments
        )

        XCTAssertEqual(conflict?.id, "toggle-function-keys")
        XCTAssertEqual(conflict?.displayName, "Toggle Function Keys")
    }

    func testAcceptsAUniqueShortcut() {
        let result = ShortcutConflict.resolve(
            proposed: "⌘⇧C",
            currentId: "pinyin",
            lastAccepted: pinyin.shortcut,
            assignments: assignments
        )

        XCTAssertEqual(result.accepted, "⌘⇧C")
        XCTAssertNil(result.conflictOwnerName)
    }

    func testRejectsAConflictAndKeepsThePreviousShortcut() {
        let result = ShortcutConflict.resolve(
            proposed: "⌘⇧A",
            currentId: "pinyin",
            lastAccepted: pinyin.shortcut,
            assignments: assignments
        )

        XCTAssertEqual(result.accepted, "⌘⇧B")
        XCTAssertEqual(result.conflictOwnerName, "ABC")
    }

    func testRejectsAConflictWhenTheRecorderWasEmpty() {
        let result = ShortcutConflict.resolve(
            proposed: "⌘⇧A",
            currentId: "new-row",
            lastAccepted: nil,
            assignments: assignments
        )

        XCTAssertNil(result.accepted)
        XCTAssertEqual(result.conflictOwnerName, "ABC")
    }

    func testClearingAShortcutIsNotAConflict() {
        let result = ShortcutConflict.resolve(
            proposed: nil as String?,
            currentId: "abc",
            lastAccepted: abc.shortcut,
            assignments: assignments
        )

        XCTAssertNil(result.accepted)
        XCTAssertNil(result.conflictOwnerName)
    }

    func testConflictMessageNamesTheExistingShortcut() {
        let message = ShortcutConflict.message(with: "ABC")

        XCTAssertTrue(message.contains("ABC"), "message should name the existing shortcut, got: \(message)")
        XCTAssertFalse(message.hasPrefix("**"), "message should be localized, got: \(message)")
    }

    func testPersistWritesRestoresCurrentAndReassertsOwnerShortcut() {
        let writes = ShortcutConflict.persistWrites(
            proposed: "⌘⇧A",
            currentId: "pinyin",
            decision: .init(accepted: "⌘⇧B", conflictOwnerName: "ABC"),
            assignments: assignments
        )

        XCTAssertEqual(
            writes,
            [
                ShortcutConflict.PersistWrite(id: "pinyin", shortcut: "⌘⇧B"),
                ShortcutConflict.PersistWrite(id: "abc", shortcut: "⌘⇧A")
            ]
        )
    }

    func testPersistWritesReassertsOwnerWhenCurrentHadNoShortcut() {
        let writes = ShortcutConflict.persistWrites(
            proposed: "⌘⇧A",
            currentId: "new-row",
            decision: .init(accepted: nil, conflictOwnerName: "ABC"),
            assignments: assignments
        )

        XCTAssertEqual(
            writes,
            [
                ShortcutConflict.PersistWrite(id: "new-row", shortcut: nil),
                ShortcutConflict.PersistWrite(id: "abc", shortcut: "⌘⇧A")
            ]
        )
    }

    func testPersistWritesNoOpsWhenThereIsNoConflict() {
        let writes = ShortcutConflict.persistWrites(
            proposed: "⌘⇧C",
            currentId: "pinyin",
            decision: .init(accepted: "⌘⇧C", conflictOwnerName: nil),
            assignments: assignments
        )

        XCTAssertTrue(writes.isEmpty)
    }

    func testModifierComboConflictsUseTheSameResolver() {
        let leftShift = ModifierCombo(keys: [.leftShift])
        let rightCommand = ModifierCombo(keys: [.rightCommand])
        let assignments = [
            ShortcutAssignment(id: "abc", displayName: "ABC", shortcut: leftShift)
        ]

        let result = ShortcutConflict.resolve(
            proposed: leftShift,
            currentId: "pinyin",
            lastAccepted: rightCommand,
            assignments: assignments
        )

        XCTAssertEqual(result.accepted, rightCommand)
        XCTAssertEqual(result.conflictOwnerName, "ABC")
    }

    @MainActor
    func testSavingUnchangedGroupPreservesOrderAndUnavailableSourcesWithoutUndo() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let sources = InputSource.sources
        let stored = sources.reversed().map(\.persistentIdentifier) + ["test.offline"]
        vm.addHotKeyGroup(inputSources: [])
        let group = try XCTUnwrap(vm.getHotKeyGroups().first)
        group.updatePersistedInputSourceIdentifiers(stored)
        XCTAssertTrue(vm.saveContext())
        vm.resetUndoHistory()

        vm.updateHotKeyGroup(group, inputSources: sources)

        XCTAssertEqual(group.persistedInputSourceIdentifiers, stored)
        XCTAssertFalse(vm.undoManager.canUndo)
    }

    @MainActor
    func testGroupEditOnlyDropsDeselectedSourcesAndAppendsNewMembers() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        vm.addHotKeyGroup(inputSources: [])
        let group = try XCTUnwrap(vm.getHotKeyGroups().first)
        group.updatePersistedInputSourceIdentifiers(["B", "offline", "legacy-A"])
        let installed = ["A": "A", "B": "B", "legacy-A": "A", "C": "C"]

        let edited = group.inputSourceIdentifiers(selecting: ["C", "A"]) { installed[$0] }

        XCTAssertEqual(edited, ["offline", "legacy-A", "C"])
    }

    func testDraftCanCombineIndividuallyAssignedModifiers() {
        let assignments = [
            ShortcutAssignment(id: "abc", displayName: "ABC", shortcut: ModifierCombo(keys: [.leftShift])),
            ShortcutAssignment(id: "pinyin", displayName: "Pinyin", shortcut: ModifierCombo(keys: [.rightOption]))
        ]
        var draft = ModifierComboDraft()
        draft.set(.leftShift, isOn: true)
        draft.set(.rightOption, isOn: true)

        let decision = ShortcutConflict.resolve(
            proposed: draft.combo,
            currentId: "group",
            lastAccepted: nil,
            assignments: assignments
        )

        XCTAssertNil(decision.conflictOwnerName)
        XCTAssertEqual(decision.accepted, ModifierCombo(keys: [.leftShift, .rightOption]))
    }

    func testDraftOnlyAllowsOneSideOfAModifier() {
        var draft = ModifierComboDraft(ModifierCombo(keys: [.leftCommand]))
        XCTAssertTrue(draft.isDisabled(.rightCommand))
        draft.set(.rightCommand, isOn: true)
        XCTAssertEqual(draft.combo, ModifierCombo(keys: [.leftCommand]))

        draft.set(.leftCommand, isOn: false)
        XCTAssertNil(draft.combo)
        XCTAssertFalse(draft.isDisabled(.rightCommand))
        draft.set(.rightCommand, isOn: true)
        XCTAssertEqual(draft.combo, ModifierCombo(keys: [.rightCommand]))
    }

    @MainActor
    func testDisplayCurrentChordAndTriggerUndoTogether() throws {
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        defer {
            for key in ["showCurrentInputSourceModifierCombo", "showCurrentInputSourceSingleModifierTrigger"] {
                defaults.set(domain[key], forKey: key)
            }
        }
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let single = ModifierCombo(keys: [.rightOption])
        let chord = ModifierCombo(keys: [.leftShift, .rightOption])
        vm.updateShowCurrentInputSourceCombo(single)
        vm.updateShowCurrentInputSourceTrigger(.doublePress)
        vm.resetUndoHistory()

        vm.updateShowCurrentInputSourceCombo(chord)

        XCTAssertEqual(vm.showCurrentInputSourceCombo(), chord)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .singlePress)
        vm.undoManager.undo()
        XCTAssertEqual(vm.showCurrentInputSourceCombo(), single)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .doublePress)
        XCTAssertFalse(vm.undoManager.canUndo)
        vm.undoManager.redo()
        XCTAssertEqual(vm.showCurrentInputSourceCombo(), chord)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .singlePress)
    }

    func testSwitchingBackToKeyboardModeRejectsAReusedShortcutBeforeApplyingChanges() {
        let shortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command, .shift])
        let combo = ModifierCombo(keys: [.leftShift])
        var mode = ShortcutTriggerMode.singleModifier
        var savedCombo: ModifierCombo? = combo
        var registrationCount = 0

        let conflict = ShortcutConflict.updateMode(
            .keyboardShortcut,
            currentId: "abc",
            keyboardShortcut: shortcut,
            modifierCombo: savedCombo,
            keyboardAssignments: [.init(id: "pinyin", displayName: "Pinyin", shortcut: shortcut)],
            modifierAssignments: [],
            apply: {
                mode = $0
                savedCombo = nil
                registrationCount += 1
            }
        )

        XCTAssertEqual(conflict, "Pinyin")
        XCTAssertEqual(mode, .singleModifier)
        XCTAssertEqual(savedCombo, combo)
        XCTAssertEqual(registrationCount, 0)
    }

    func testModeChangeChecksTheFunctionKeysToggleForConflicts() {
        let shortcut = KeyboardShortcuts.Shortcut(.f, modifiers: [.command, .shift])
        let conflict = ShortcutConflict.updateMode(
            .keyboardShortcut,
            currentId: "switch-group",
            keyboardShortcut: shortcut,
            modifierCombo: nil,
            keyboardAssignments: [.init(
                id: PreferencesVM.functionKeysToggleShortcutId,
                displayName: "Toggle Function Keys",
                shortcut: shortcut
            )],
            modifierAssignments: [],
            apply: { _ in XCTFail("A conflicting mode must not be applied") }
        )

        XCTAssertEqual(conflict, "Toggle Function Keys")
    }

    func testModeChangeAllowsAnEmptyOrSelfOwnedKeyboardShortcut() {
        let shortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command, .shift])
        for savedShortcut in [nil, shortcut] {
            var mode = ShortcutTriggerMode.singleModifier
            let conflict = ShortcutConflict.updateMode(
                .keyboardShortcut,
                currentId: "abc",
                keyboardShortcut: savedShortcut,
                modifierCombo: nil,
                keyboardAssignments: [.init(id: "abc", displayName: "ABC", shortcut: shortcut)],
                modifierAssignments: [],
                apply: { mode = $0 }
            )

            XCTAssertNil(conflict)
            XCTAssertEqual(mode, .keyboardShortcut)
        }
    }

    func testSwitchingToModifierModeIgnoresTheInactiveKeyboardShortcut() {
        let shortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command, .shift])
        var mode = ShortcutTriggerMode.keyboardShortcut
        let conflict = ShortcutConflict.updateMode(
            .singleModifier,
            currentId: "abc",
            keyboardShortcut: shortcut,
            modifierCombo: nil,
            keyboardAssignments: [.init(id: "pinyin", displayName: "Pinyin", shortcut: shortcut)],
            modifierAssignments: [],
            apply: { mode = $0 }
        )

        XCTAssertNil(conflict)
        XCTAssertEqual(mode, .singleModifier)
    }

    func testSwitchingToModifierModeRejectsARetainedConflictingCombo() {
        let combo = ModifierCombo(keys: [.leftShift])
        let conflict = ShortcutConflict.updateMode(
            .singleModifier,
            currentId: PreferencesVM.functionKeysToggleShortcutId,
            keyboardShortcut: nil,
            modifierCombo: combo,
            keyboardAssignments: [],
            modifierAssignments: [.init(id: "switch-group", displayName: "ABC / Pinyin", shortcut: combo)],
            apply: { _ in XCTFail("A conflicting mode must not be applied") }
        )

        XCTAssertEqual(conflict, "ABC / Pinyin")
    }

    @MainActor
    private func saveShortcuts(_ names: [KeyboardShortcuts.Name], keys: [String]) throws -> () -> Void {
        let saved = names.map { ($0, KeyboardShortcuts.getShortcut(for: $0)) }
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let previous = defaults.persistentDomain(forName: domain) ?? [:]
        return {
            KeyboardShortcuts.removeAllHandlers()
            for (name, shortcut) in saved {
                KeyboardShortcuts.setShortcut(shortcut, for: name)
            }
            for key in keys + ["shortcutOwnerIDs", "shortcutModeInputSourceMapping"] {
                defaults.set(previous[key], forKey: key)
            }
        }
    }

    @MainActor
    private func makeIndicator(_ vm: PreferencesVM) -> IndicatorVM {
        let application = ApplicationVM(preferencesVM: vm, environment: .init(
            frontmostApplication: { nil },
            focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(),
            isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: .live
        ))
        return IndicatorVM(
            permissionsVM: vm.permissionsVM,
            preferencesVM: vm,
            applicationVM: application,
            inputSourceVM: InputSourceVM(preferencesVM: vm)
        )
    }

    @MainActor
    func testRedoKeepsTheRecordedShortcutWhenAnotherBindingReturns() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        vm.addHotKeyGroup(inputSources: [])
        let editedID = try XCTUnwrap(vm.getHotKeyGroups().first?.id)
        let returningID = PreferencesVM.functionKeysToggleShortcutId
        let edited = KeyboardShortcuts.Name(editedID)
        let returning = KeyboardShortcuts.Name(returningID)
        let restore = try saveShortcuts([edited, returning], keys: [
            "shortcutModeGroupMapping", "functionKeysToggleShortcutMode", "functionKeysToggleModifierCombo",
        ])
        defer { restore() }
        vm.update(undoable: false) {
            var groupModes = $0.shortcutModeGroupMapping ?? [:]
            groupModes[editedID] = .keyboardShortcut
            $0.shortcutModeGroupMapping = groupModes
            $0.functionKeysToggleShortcutMode = .keyboardShortcut
            $0.functionKeysToggleModifierCombo = nil
        }
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(shortcut, for: returning)
        let original = try unusedTestShortcut()
        let indicator = makeIndicator(vm)

        func setReturningMode(_ mode: ShortcutTriggerMode) {
            vm.update(undoable: false) { $0.functionKeysToggleShortcutMode = mode }
            indicator.refreshShortcut(undoable: false)
        }

        for previous in [nil, original] {
            KeyboardShortcuts.setShortcut(previous, for: edited)
            setReturningMode(.keyboardShortcut)
            XCTAssertTrue(KeyboardShortcuts.isEnabled(for: returning))
            setReturningMode(.singleModifier)
            vm.resetUndoHistory()

            KeyboardShortcuts.setShortcut(shortcut, for: edited)
            vm.registerKeyboardShortcutUndo(for: edited, restoring: previous)
            indicator.refreshShortcut()
            setReturningMode(.keyboardShortcut)
            XCTAssertEqual(indicator.shortcutConflicts[returningID], editedID)

            vm.undoManager.undo()
            ApplicationVMTerminalTests.waitUntil("Undo releases the recorded shortcut") {
                indicator.shortcutConflicts[returningID] == nil
            }
            XCTAssertEqual(KeyboardShortcuts.getShortcut(for: edited), previous)
            XCTAssertTrue(KeyboardShortcuts.isEnabled(for: returning))

            vm.undoManager.redo()
            ApplicationVMTerminalTests.waitUntil("Redo resolves the shared shortcut") {
                indicator.shortcutConflicts[editedID] != nil || indicator.shortcutConflicts[returningID] != nil
            }
            XCTAssertEqual(indicator.shortcutConflicts[returningID], editedID)
            XCTAssertTrue(KeyboardShortcuts.isEnabled(for: edited))
            XCTAssertFalse(KeyboardShortcuts.isEnabled(for: returning))
            XCTAssertEqual(KeyboardShortcuts.getShortcut(for: returning), shortcut)
        }
    }

    @MainActor
    func testRedoClearingDisplayKeepsTheFirstReturningShortcutActive() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        vm.addHotKeyGroup(inputSources: [])
        let groupID = try XCTUnwrap(vm.getHotKeyGroups().first?.id)
        let toggleID = PreferencesVM.functionKeysToggleShortcutId
        let displayID = PreferencesVM.showCurrentInputSourceShortcutId
        let group = KeyboardShortcuts.Name(groupID)
        let toggle = KeyboardShortcuts.Name(toggleID)
        let display = KeyboardShortcuts.Name(displayID)
        let restore = try saveShortcuts([group, toggle, display], keys: [
            "shortcutModeGroupMapping", "functionKeysToggleShortcutMode", "showCurrentInputSourceShortcutMode",
        ])
        defer { restore() }
        vm.update(undoable: false) {
            var modes = $0.shortcutModeGroupMapping ?? [:]
            modes[groupID] = .keyboardShortcut
            $0.shortcutModeGroupMapping = modes
            $0.functionKeysToggleShortcutMode = .keyboardShortcut
            $0.showCurrentInputSourceShortcutMode = .keyboardShortcut
        }
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(shortcut, for: display)
        KeyboardShortcuts.setShortcut(nil, for: toggle)
        let indicator = makeIndicator(vm)
        vm.resetUndoHistory()

        KeyboardShortcuts.setShortcut(nil, for: display)
        vm.registerKeyboardShortcutUndo(for: display, restoring: shortcut)
        indicator.refreshShortcut()

        for (first, second) in [(group, toggle), (toggle, group)] {
            KeyboardShortcuts.setShortcut(nil, for: second)
            KeyboardShortcuts.setShortcut(shortcut, for: first)
            indicator.refreshShortcut(undoable: false)
            KeyboardShortcuts.setShortcut(shortcut, for: second)
            indicator.refreshShortcut(undoable: false)
            XCTAssertEqual(indicator.shortcutConflicts[second.rawValue], first.rawValue)

            vm.undoManager.undo()
            ApplicationVMTerminalTests.waitUntil("Undo restores Display") {
                indicator.shortcutConflicts[first.rawValue] == displayID
            }
            XCTAssertEqual(indicator.shortcutConflicts[second.rawValue], displayID)

            vm.undoManager.redo()
            ApplicationVMTerminalTests.waitUntil("Redo clears Display") {
                indicator.shortcutConflicts[first.rawValue] != displayID
            }
            XCTAssertEqual(indicator.shortcutConflicts[second.rawValue], first.rawValue)
            XCTAssertTrue(KeyboardShortcuts.isEnabled(for: first))
            XCTAssertFalse(KeyboardShortcuts.isEnabled(for: second))
        }
    }

    @MainActor
    func testUndoKeepsTheActiveShortcutWhenItsFormerOwnerIsUnavailable() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        vm.addHotKeyGroup(inputSources: [])
        vm.addHotKeyGroup(inputSources: [])
        let groups = vm.getHotKeyGroups()
        let formerID = try XCTUnwrap(groups.first?.id)
        let activeID = try XCTUnwrap(groups.dropFirst().first?.id)
        let returningID = PreferencesVM.functionKeysToggleShortcutId
        let former = KeyboardShortcuts.Name(formerID)
        let active = KeyboardShortcuts.Name(activeID)
        let returning = KeyboardShortcuts.Name(returningID)
        let restore = try saveShortcuts([former, active, returning], keys: [
            "shortcutModeGroupMapping", "functionKeysToggleShortcutMode",
        ])
        defer { restore() }
        vm.update(undoable: false) {
            var modes = $0.shortcutModeGroupMapping ?? [:]
            modes[formerID] = .keyboardShortcut
            modes[activeID] = .keyboardShortcut
            $0.shortcutModeGroupMapping = modes
            $0.functionKeysToggleShortcutMode = .keyboardShortcut
        }
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(nil, for: returning)
        KeyboardShortcuts.setShortcut(shortcut, for: former)
        let indicator = makeIndicator(vm)
        KeyboardShortcuts.setShortcut(shortcut, for: active)
        indicator.refreshShortcut(undoable: false)
        XCTAssertEqual(indicator.shortcutConflicts[activeID], formerID)
        vm.resetUndoHistory()

        KeyboardShortcuts.setShortcut(nil, for: former)
        vm.registerKeyboardShortcutUndo(for: former, restoring: shortcut)
        indicator.refreshShortcut()
        vm.update(undoable: false) { $0.shortcutModeGroupMapping?[formerID] = .singleModifier }
        KeyboardShortcuts.setShortcut(shortcut, for: returning)
        indicator.refreshShortcut(undoable: false)
        XCTAssertEqual(indicator.shortcutConflicts[returningID], activeID)

        let restored = expectation(description: "Undo reapplies shortcuts")
        let observation = vm.undoRedoChanges.first().sink { restored.fulfill() }
        vm.undoManager.undo()
        wait(for: [restored], timeout: 2)
        observation.cancel()
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: former), shortcut)
        XCTAssertEqual(indicator.shortcutConflicts[returningID], activeID)
        XCTAssertTrue(KeyboardShortcuts.isEnabled(for: active))
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: returning))
    }

    @MainActor
    func testUndoGroupDeletionRestoresItsPriorityOverAReturningLayout() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        vm.addHotKeyGroup(inputSources: InputSource.sources)
        let group = try XCTUnwrap(vm.getHotKeyGroups().first)
        let groupID = try XCTUnwrap(group.id)
        let sourceID = try XCTUnwrap(InputSource.sources.first?.persistentIdentifier)
        let sourceName = KeyboardShortcuts.Name(sourceID)
        let groupName = KeyboardShortcuts.Name(groupID)
        let restore = try saveShortcuts([sourceName, groupName], keys: [
            "shortcutModeGroupMapping", "singleModifierTriggerGroupMapping", "singleModifierGroupMapping",
        ])
        defer { restore() }
        vm.update(undoable: false) {
            var layoutModes = $0.shortcutModeInputSourceMapping ?? [:]
            layoutModes[sourceID] = .keyboardShortcut
            $0.shortcutModeInputSourceMapping = layoutModes
            var groupModes = $0.shortcutModeGroupMapping ?? [:]
            groupModes[groupID] = .keyboardShortcut
            $0.shortcutModeGroupMapping = groupModes
        }
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(nil, for: sourceName)
        KeyboardShortcuts.setShortcut(shortcut, for: groupName)
        let indicator = makeIndicator(vm)
        KeyboardShortcuts.setShortcut(shortcut, for: sourceName)
        indicator.refreshShortcut()
        XCTAssertEqual(indicator.shortcutConflicts[sourceID], groupID)

        vm.resetUndoHistory()
        vm.deleteHotKeyGroup(group)
        indicator.refreshShortcut()
        XCTAssertNil(indicator.shortcutConflicts[sourceID])
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: sourceName), shortcut)

        vm.undoManager.undo()
        ApplicationVMTerminalTests.waitUntil("Undo reactivates the group") {
            KeyboardShortcuts.isEnabled(for: groupName)
        }
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: sourceName))
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: groupName), shortcut)
        XCTAssertEqual(indicator.shortcutConflicts[sourceID], groupID)
        XCTAssertNil(indicator.shortcutConflicts[groupID])
        XCTAssertFalse(vm.undoManager.canUndo)

        vm.undoManager.redo()
        ApplicationVMTerminalTests.waitUntil("Redo reactivates the layout") {
            KeyboardShortcuts.isEnabled(for: sourceName)
        }
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: groupName))
        XCTAssertNil(indicator.shortcutConflicts[sourceID])
        XCTAssertFalse(vm.undoManager.canRedo)
    }

    @MainActor
    func testRelaunchKeepsTheExistingLayoutShortcutWhenALaterBindingReturns() throws {
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let layouts = InputSource.sources.prefix(2).map(\.persistentIdentifier)
        let currentID = try XCTUnwrap(layouts.first)
        let returningID = layouts.dropFirst().first ?? PreferencesVM.functionKeysToggleShortcutId
        let current = KeyboardShortcuts.Name(currentID)
        let returning = KeyboardShortcuts.Name(returningID)
        let restore = try saveShortcuts([current, returning], keys: ["functionKeysToggleShortcutMode"])
        defer { restore() }
        vm.update(undoable: false) {
            $0.shortcutOwnerIDs = []
            var layoutModes = $0.shortcutModeInputSourceMapping ?? [:]
            for id in layouts {
                layoutModes[id] = .keyboardShortcut
            }
            $0.shortcutModeInputSourceMapping = layoutModes
            if returningID == PreferencesVM.functionKeysToggleShortcutId {
                $0.functionKeysToggleShortcutMode = .keyboardShortcut
            }
        }
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(shortcut, for: current)
        KeyboardShortcuts.setShortcut(nil, for: returning)
        let indicator = makeIndicator(vm)
        KeyboardShortcuts.setShortcut(shortcut, for: returning)
        indicator.refreshShortcut(undoable: false)
        XCTAssertEqual(indicator.shortcutConflicts[returningID], currentID)
        XCTAssertFalse(vm.undoManager.canUndo)

        let restarted = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let relaunched = makeIndicator(restarted)
        XCTAssertEqual(relaunched.shortcutConflicts[returningID], currentID)
        XCTAssertNil(relaunched.shortcutConflicts[currentID])
        XCTAssertTrue(KeyboardShortcuts.isEnabled(for: current))
        XCTAssertFalse(KeyboardShortcuts.isEnabled(for: returning))
        XCTAssertFalse(restarted.undoManager.canUndo)
    }

    @MainActor
    func testEnabledLayoutChangesRefreshDisplayShortcutConflicts() async throws {
        let center = NotificationCenter()
        let vm = try ApplicationVMTerminalTests.inMemoryPreferencesVM(inputSourceNotificationCenter: center)
        let sourceID = try XCTUnwrap(InputSource.sources.first?.persistentIdentifier)
        let source = KeyboardShortcuts.Name(sourceID)
        let displayID = PreferencesVM.showCurrentInputSourceShortcutId
        let display = KeyboardShortcuts.Name(displayID)
        let restore = try saveShortcuts([source, display], keys: ["showCurrentInputSourceShortcutMode"])
        defer { restore() }
        vm.update(undoable: false) {
            var layoutModes = $0.shortcutModeInputSourceMapping ?? [:]
            layoutModes[sourceID] = .keyboardShortcut
            $0.shortcutModeInputSourceMapping = layoutModes
            $0.showCurrentInputSourceShortcutMode = .keyboardShortcut
        }
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(shortcut, for: display)
        KeyboardShortcuts.setShortcut(nil, for: source)
        let indicator = makeIndicator(vm)

        func post(_ name: Notification.Name) async {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    center.post(name: name, object: nil)
                    DispatchQueue.main.async { continuation.resume() }
                }
            }
        }

        var redraws = 0
        let redraw = vm.objectWillChange.sink { redraws += 1 }
        let ruleChange = vm.runtimeRuleChanges.sink { XCTFail("Changing enabled layouts should not reapply rules") }
        defer {
            redraw.cancel()
            ruleChange.cancel()
        }

        KeyboardShortcuts.setShortcut(shortcut, for: source)
        await post(Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String))
        XCTAssertNil(indicator.shortcutConflicts[sourceID])
        XCTAssertNil(indicator.shortcutConflicts[displayID])
        XCTAssertEqual(redraws, 0)

        let enabledChanged = Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String)
        await post(enabledChanged)
        XCTAssertEqual(indicator.shortcutConflicts[sourceID], displayID)
        XCTAssertNil(indicator.shortcutConflicts[displayID])
        XCTAssertEqual(redraws, 1)

        KeyboardShortcuts.setShortcut(nil, for: source)
        await post(enabledChanged)
        XCTAssertNil(indicator.shortcutConflicts[sourceID])
        XCTAssertNil(indicator.shortcutConflicts[displayID])
        XCTAssertEqual(redraws, 2)
    }

    func testReturningLayoutDoesNotAlsoFireTheFunctionKeysShortcut() {
        var calls: [String] = []
        func binding(_ id: String) -> ShortcutBinding {
            ShortcutBinding(
                id: id, mode: .keyboardShortcut, modifierCombo: nil,
                singleModifierTrigger: .singlePress, onTrigger: { calls.append(id) }
            )
        }
        let source = binding("fr")
        let toggle = binding(PreferencesVM.functionKeysToggleShortcutId)
        let shortcut = KeyboardShortcuts.Shortcut(.f, modifiers: [.control, .option])
        var saved = [source.id: shortcut, toggle.id: shortcut]
        let unavailable = ShortcutConflict.registrations(for: [toggle]) { saved[$0] }
        let restored = ShortcutConflict.registrations(
            for: [source, toggle], previousOwners: unavailable.owners
        ) { saved[$0] }

        for binding in restored.active where saved[binding.id] == shortcut {
            binding.onTrigger()
        }
        XCTAssertEqual(calls, [toggle.id])
        XCTAssertEqual(restored.conflicts, [source.id: toggle.id])

        saved[toggle.id] = nil
        let cleared = ShortcutConflict.registrations(
            for: [source, toggle], previousOwners: restored.owners
        ) { saved[$0] }
        XCTAssertTrue(cleared.active.contains { $0.id == source.id })
        XCTAssertTrue(cleared.conflicts.isEmpty)
    }

    func testReturningLayoutDoesNotTakeOverAGroupModifierShortcut() {
        let combo = ModifierCombo(keys: [.rightOption])
        let source = ShortcutBinding(
            id: "fr", mode: .singleModifier, modifierCombo: combo,
            singleModifierTrigger: .singlePress, onTrigger: {}
        )
        let group = ShortcutBinding(
            id: UUID().uuidString, mode: .singleModifier, modifierCombo: combo,
            singleModifierTrigger: .doublePress, onTrigger: {}
        )

        let unavailable = ShortcutConflict.registrations(for: [group]) { _ in nil }
        let restored = ShortcutConflict.registrations(
            for: [source, group], previousOwners: unavailable.owners
        ) { _ in nil }

        XCTAssertEqual(restored.active.map(\.id), [group.id])
        XCTAssertEqual(restored.conflicts, [source.id: group.id])
    }

    func testExistingLayoutKeepsItsShortcutRegardlessOfTheReturningLayoutOrder() {
        func binding(_ id: String) -> ShortcutBinding {
            ShortcutBinding(
                id: id, mode: .keyboardShortcut, modifierCombo: nil,
                singleModifierTrigger: .singlePress, onTrigger: {}
            )
        }
        let current = binding("abc")
        let returning = binding("fr")
        let display = binding(PreferencesVM.showCurrentInputSourceShortcutId)
        let shortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command, .shift])
        let unavailable = ShortcutConflict.registrations(for: [current]) { _ in shortcut }

        for layouts in [[current, returning], [returning, current]] {
            let restored = ShortcutConflict.registrations(
                for: layouts, previousOwners: unavailable.owners
            ) { _ in shortcut }
            XCTAssertEqual(restored.active.map(\.id), [current.id])
            XCTAssertEqual(restored.conflicts, [returning.id: current.id])

            let displaying = ShortcutConflict.registrations(
                for: [display] + layouts, previousOwners: restored.owners
            ) { _ in shortcut }
            XCTAssertEqual(displaying.active.map(\.id), [display.id])
            XCTAssertEqual(displaying.conflicts, [returning.id: display.id, current.id: display.id])
        }
    }

    func testRestoredKeyboardShortcutCannotSwitchLayoutsWhileDisplayingCurrentSource() {
        let displayID = PreferencesVM.showCurrentInputSourceShortcutId
        let shortcut = KeyboardShortcuts.Shortcut(.d, modifiers: [.command, .shift])
        let source = ShortcutBinding(
            id: "restored", mode: .keyboardShortcut, modifierCombo: nil,
            singleModifierTrigger: .singlePress, onTrigger: {}
        )
        let display = ShortcutBinding(
            id: displayID, mode: .keyboardShortcut, modifierCombo: nil,
            singleModifierTrigger: .singlePress, onTrigger: {}
        )
        var saved = [source.id: shortcut, displayID: shortcut]

        let unavailable = ShortcutConflict.registrations(for: [display]) { saved[$0] }
        XCTAssertEqual(unavailable.active.map(\.id), [displayID])
        XCTAssertTrue(unavailable.conflicts.isEmpty)

        let restored = ShortcutConflict.registrations(for: [source, display]) { saved[$0] }
        XCTAssertEqual(restored.active.map(\.id), [displayID])
        XCTAssertEqual(restored.conflicts, [source.id: display.id])

        saved[displayID] = nil
        let cleared = ShortcutConflict.registrations(for: [source, display]) { saved[$0] }
        XCTAssertTrue(cleared.active.contains { $0.id == source.id })
        XCTAssertTrue(cleared.conflicts.isEmpty)
    }

    func testDisplayConflictsOnlyWithBindingsInTheSameMode() {
        let combo = ModifierCombo(keys: [.rightOption])
        let shortcut = KeyboardShortcuts.Shortcut(.d, modifiers: [.command, .shift])
        let display = ShortcutBinding(
            id: PreferencesVM.showCurrentInputSourceShortcutId, mode: .singleModifier, modifierCombo: combo,
            singleModifierTrigger: .singlePress, onTrigger: {}
        )
        let group = ShortcutBinding(
            id: UUID().uuidString, mode: .keyboardShortcut, modifierCombo: combo,
            singleModifierTrigger: .singlePress, onTrigger: {}
        )
        let source = ShortcutBinding(
            id: "restored", mode: .singleModifier, modifierCombo: combo,
            singleModifierTrigger: .doublePress, onTrigger: {}
        )

        let restored = ShortcutConflict.registrations(for: [display, group, source]) { _ in shortcut }

        XCTAssertEqual(restored.active.map(\.id), [display.id, group.id])
        XCTAssertEqual(restored.conflicts, [source.id: display.id])
    }

    func testFindsConflictAgainstShowCurrentInputSourceShortcut() {
        let showCurrent = ShortcutAssignment(
            id: PreferencesVM.showCurrentInputSourceShortcutId,
            displayName: "Display Current Input Source",
            shortcut: "⌘⇧D"
        )
        let conflict = ShortcutConflict.owner(
            of: "⌘⇧D",
            excluding: "abc",
            in: assignments + [showCurrent]
        )

        XCTAssertEqual(conflict?.id, PreferencesVM.showCurrentInputSourceShortcutId)
        XCTAssertEqual(conflict?.displayName, "Display Current Input Source")
    }

    func testSwitchingToModifierModeRejectsConflictWithShowCurrentInputSource() {
        let combo = ModifierCombo(keys: [.rightOption])
        let conflict = ShortcutConflict.updateMode(
            .singleModifier,
            currentId: "abc",
            keyboardShortcut: nil,
            modifierCombo: combo,
            keyboardAssignments: [],
            modifierAssignments: [.init(
                id: PreferencesVM.showCurrentInputSourceShortcutId,
                displayName: "Display Current Input Source",
                shortcut: combo
            )],
            apply: { _ in XCTFail("A conflicting mode must not be applied") }
        )

        XCTAssertEqual(conflict, "Display Current Input Source")
    }
}
