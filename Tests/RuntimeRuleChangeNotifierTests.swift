import Combine
import CoreData
import KeyboardShortcuts
import SwiftUI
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

    private func makePreferencesVM(restoring keys: [String]) -> PreferencesVM {
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        let restoredKeys = keys + [UpdateChannelSettings.preferenceKey]
        addTeardownBlock {
            for key in restoredKeys {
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

        return vm
    }

    func testQuickChangesInSeparateEventsUndoIndependently() {
        let vm = makePreferencesVM(restoring: ["isShowIconInMenuBar", "isActiveWhenSwitchApp"])
        let initialIcon = vm.preferences.isShowIconInMenuBar
        let initialTrigger = vm.preferences.isActiveWhenSwitchApp

        vm.undoManager.groupsByEvent = false
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.isShowIconInMenuBar.toggle() }
        vm.undoManager.endUndoGrouping()
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.isActiveWhenSwitchApp.toggle() }
        vm.undoManager.endUndoGrouping()

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, !initialIcon)
        XCTAssertEqual(vm.preferences.isActiveWhenSwitchApp, initialTrigger)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, initialIcon)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, !initialIcon)
        XCTAssertEqual(vm.preferences.isActiveWhenSwitchApp, initialTrigger)
    }

    func testReturningSliderToStartPreservesUndoAndRedo() {
        let vm = makePreferencesVM(restoring: ["indicatorOpacity", "isShowIconInMenuBar"])
        vm.update(undoable: false) { $0.indicatorOpacity = 1 }
        let initialIcon = vm.preferences.isShowIconInMenuBar
        vm.update { $0.isShowIconInMenuBar.toggle() }
        vm.undoManager.undo()

        let drag = UUID()
        vm.withContinuousEdit(drag) { vm.update { $0.indicatorOpacity = 0.5 } }
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        XCTAssertTrue(vm.undoManager.canRedo)
        vm.withContinuousEdit(drag) { vm.update { $0.indicatorOpacity = 1 } }
        vm.endContinuousEdit(drag)

        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertFalse(vm.undoManager.canUndo)
        guard vm.undoManager.canRedo else { return XCTFail("Returning to the start erased Redo") }
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, !initialIcon)
    }

    func testReturningSlidersToLegacyValuesPreservesRawSettingsAndRedo() {
        let vm = makePreferencesVM(restoring: [
            "indicatorSize", "indicatorCustomSize", "indicatorPositionSpacing", "indicatorCustomSpacing",
            "indicatorGlassCornerRoundness", "indicatorIconGlassCornerRoundness",
            "indicatorAnimationSpeed", "indicatorHideDelay", "isShowIconInMenuBar",
        ])
        vm.update(undoable: false) {
            $0.indicatorSize = .medium
            $0.indicatorCustomSize = 0
            $0.indicatorPositionSpacing = .s
            $0.indicatorCustomSpacing = -1
            $0.indicatorGlassCornerRoundness = -1
            $0.indicatorIconGlassCornerRoundness = -1
            $0.indicatorAnimationSpeed = 4
            $0.indicatorHideDelay = 0.1
        }
        let initialIcon = vm.preferences.isShowIconInMenuBar
        vm.update { $0.isShowIconInMenuBar.toggle() }
        vm.undoManager.undo()

        func drag(_ away: (inout Preferences) -> Void, back: (inout Preferences) -> Void) {
            let id = UUID()
            vm.withContinuousEdit(id) { vm.update(away) }
            vm.withContinuousEdit(id) { vm.update(back) }
            vm.endContinuousEdit(id)
        }

        drag {
            $0.indicatorSize = .large
            $0.indicatorCustomSize = 36
        } back: {
            $0.indicatorSize = .medium
            $0.indicatorCustomSize = 24
        }
        XCTAssertEqual(vm.preferences.indicatorCustomSize, 0)
        drag {
            $0.indicatorPositionSpacing = .xl
            $0.indicatorCustomSpacing = 0.21
        } back: {
            $0.indicatorPositionSpacing = .s
            $0.indicatorCustomSpacing = 0.05
        }
        XCTAssertEqual(vm.preferences.indicatorCustomSpacing, -1)
        drag { $0.indicatorGlassCornerRoundness = 0 } back: { $0.indicatorGlassCornerRoundness = 0.5 }
        drag { $0.indicatorIconGlassCornerRoundness = 0 } back: { $0.indicatorIconGlassCornerRoundness = 1 }
        drag { $0.indicatorAnimationSpeed = 1 } back: { $0.indicatorAnimationSpeed = 2 }
        drag { $0.indicatorHideDelay = 2 } back: { $0.indicatorHideDelay = 0.5 }
        XCTAssertEqual(vm.preferences.indicatorGlassCornerRoundness, -1)
        XCTAssertEqual(vm.preferences.indicatorIconGlassCornerRoundness, -1)
        XCTAssertEqual(vm.preferences.indicatorAnimationSpeed, 4)
        XCTAssertEqual(vm.preferences.indicatorHideDelay, 0.1)
        XCTAssertFalse(vm.undoManager.canUndo)
        guard vm.undoManager.canRedo else { return XCTFail("Returning to legacy values erased Redo") }
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, !initialIcon)
    }

    func testReturningToImplicitSizePresetKeepsLaterChanges() {
        let vm = makePreferencesVM(restoring: ["indicatorCustomSize", "indicatorSize"])
        vm.update(undoable: false) {
            $0.indicatorSize = nil
            $0.indicatorCustomSize = 0
        }
        let drag = UUID()
        vm.withContinuousEdit(drag) {
            vm.update {
                $0.indicatorSize = .medium
                $0.indicatorCustomSize = 24
            }
        }
        vm.update(undoable: false) { $0.indicatorCustomSize = 27 }
        vm.endContinuousEdit(drag)

        XCTAssertNil(vm.preferences.indicatorSize)
        XCTAssertEqual(vm.preferences.indicatorCustomSize, 27)
        XCTAssertFalse(vm.undoManager.canUndo)
    }

    func testChangingOnlyTheSizePresetStillUndoesAndRedoes() {
        let vm = makePreferencesVM(restoring: ["indicatorCustomSize", "indicatorSize"])
        vm.update(undoable: false) {
            $0.indicatorSize = .small
            $0.indicatorCustomSize = 24
        }
        let drag = UUID()
        vm.withContinuousEdit(drag) { vm.update { $0.indicatorSize = .medium } }
        vm.endContinuousEdit(drag)

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorSize, .small)
        XCTAssertEqual(vm.preferences.indicatorCustomSize, 24)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorSize, .medium)
        XCTAssertEqual(vm.preferences.indicatorCustomSize, 24)
    }

    func testReturningSliderToStartKeepsUnrelatedChangesOutOfUndo() {
        let vm = makePreferencesVM(restoring: ["indicatorOpacity", "isShowIconInMenuBar", "isShowCapsLockStatus"])
        vm.update(undoable: false) { $0.indicatorOpacity = 1 }
        let initialIcon = vm.preferences.isShowIconInMenuBar
        let initialCapsLock = vm.preferences.isShowCapsLockStatus
        vm.undoManager.groupsByEvent = false
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.isShowIconInMenuBar.toggle() }
        vm.undoManager.endUndoGrouping()
        vm.undoManager.groupsByEvent = true

        let drag = UUID()
        vm.withContinuousEdit(drag) { vm.update { $0.indicatorOpacity = 0.5 } }
        vm.update(undoable: false) { $0.isShowCapsLockStatus.toggle() }
        vm.withContinuousEdit(drag) { vm.update { $0.indicatorOpacity = 1 } }
        vm.endContinuousEdit(drag)

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, initialIcon)
        XCTAssertEqual(vm.preferences.isShowCapsLockStatus, !initialCapsLock)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertFalse(vm.undoManager.canUndo)
    }

    func testSliderDragsEachUndoInOneStep() {
        let vm = makePreferencesVM(restoring: ["indicatorOpacity", "isShowIconInMenuBar"])
        vm.update { $0.indicatorOpacity = 1 }
        vm.resetUndoHistory()
        let initialOpacity = vm.preferences.indicatorOpacity
        let initialIcon = vm.preferences.isShowIconInMenuBar
        let firstDrag = UUID()
        let secondDrag = UUID()

        func setOpacity(_ opacity: Double, drag: UUID) {
            vm.withContinuousEdit(drag) {
                vm.update { $0.indicatorOpacity = opacity }
            }
        }

        vm.undoManager.groupsByEvent = false
        vm.undoManager.beginUndoGrouping()
        setOpacity(0.3, drag: firstDrag)
        setOpacity(0.4, drag: firstDrag)
        vm.endContinuousEdit(firstDrag)
        vm.undoManager.endUndoGrouping()
        vm.undoManager.beginUndoGrouping()
        setOpacity(0.5, drag: secondDrag)
        setOpacity(0.6, drag: secondDrag)
        vm.endContinuousEdit(secondDrag)
        vm.undoManager.endUndoGrouping()
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.isShowIconInMenuBar.toggle() }
        vm.undoManager.endUndoGrouping()

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, initialIcon)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.6)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, initialOpacity)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.4)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.6)
    }

    func testUndoingAGroupDeletionKeepsUnrelatedLayoutOwnershipChanges() {
        let vm = makePreferencesVM(restoring: ["shortcutOwnerIDs"])
        vm.update(undoable: false) { $0.shortcutOwnerIDs = ["group", "abc"] }
        vm.update { $0.shortcutOwnerIDs = ["fr", "abc"] }
        vm.update(undoable: false) { $0.shortcutOwnerIDs = ["fr", "pinyin"] }

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.shortcutOwnerIDs, ["group", "pinyin"])

        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.shortcutOwnerIDs, ["fr", "pinyin"])
    }

    func testUndoAndRedoRestoreRecordedKeyboardShortcuts() {
        let vm = makePreferencesVM(restoring: [])
        let name = KeyboardShortcuts.Name(UUID().uuidString)
        let original = KeyboardShortcuts.Shortcut(.f18, modifiers: .command)
        let replacement = KeyboardShortcuts.Shortcut(.f19, modifiers: .command)
        KeyboardShortcuts.setShortcut(original, for: name)
        defer { KeyboardShortcuts.reset([name]) }

        KeyboardShortcuts.setShortcut(replacement, for: name)
        vm.registerKeyboardShortcutUndo(for: name, restoring: original)
        vm.undoManager.undo()
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), original)
        vm.undoManager.redo()
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), replacement)
    }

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

    func testPreviewAppearanceChangeKeepsTheInputSourceRememberedByAnAppRule() throws {
        let vm = makePreferencesVM(restoring: [
            "isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId", "isAutoAppearanceMode", "appearanceMode",
            "shortcutOwnerIDs",
        ])
        vm.update {
            $0.isRestorePreviouslyUsedInputSource = false
            $0.systemWideDefaultKeyboardId = ""
            $0.isAutoAppearanceMode = true
            $0.appearanceMode = .light
        }
        let app = AppKind.normal(app: .current, info: (nil, false))
        let rule = try XCTUnwrap(vm.addAppCustomization(.current))
        vm.setKeyboardRestoreStrategy(.RestorePreviouslyUsedOne, for: [rule])
        let source = try XCTUnwrap(InputSource.sources.first)
        defer { KeyboardShortcuts.removeAllHandlers() }
        withExtendedLifetime(makeIndicator(vm)) {
            vm.cacheKeyboardFor(app, keyboard: source)
            XCTAssertEqual(vm.getAppAutoSwitchKeyboard(app)?.inputSource, source)

            vm.syncPreviewAppearance(with: .dark)
            XCTAssertEqual(vm.preferences.appearanceMode, .dark)
            XCTAssertEqual(vm.getAppAutoSwitchKeyboard(app)?.inputSource, source)
        }
    }

    func testUndoOfAppearanceLeavesSystemDefaultsAndActiveRulesAlone() throws {
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let systemKeys = ["isFunctionKeysEnabled", "isLaunchAtLogin"]
        let vm = makePreferencesVM(restoring: systemKeys + ["indicatorOpacity", "terminalRules"])
        for key in systemKeys {
            defaults.removeObject(forKey: key)
        }
        vm.update { $0.indicatorOpacity = 1 }
        vm.resetUndoHistory()

        func undoAndWait() {
            let applied = expectation(description: "Undo applied")
            let observation = vm.undoRedoChanges.first().sink { applied.fulfill() }
            vm.undoManager.undo()
            wait(for: [applied], timeout: 2)
            observation.cancel()
        }

        var notifications = [RuntimeRuleChangeNotifier.Scope]()
        vm.runtimeRuleChangeNotifier.scopedChanges
            .sink { notifications.append($0) }
            .store(in: &cancellables)
        vm.update { $0.indicatorOpacity = 0.5 }
        undoAndWait()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertTrue(notifications.isEmpty)
        for key in systemKeys {
            XCTAssertNil(defaults.persistentDomain(forName: domain)?[key], key)
        }

        vm.saveTerminalRule(TerminalRule(program: "vim", hideIndicator: true))
        notifications.removeAll()
        undoAndWait()
        XCTAssertEqual(notifications, [.terminal])
        vm.addBrowserRule(type: .domain, value: "example.org", sample: "", inputSourceId: "",
                          hideIndicator: true, keyboardRestoreStrategy: nil)
        notifications.removeAll()
        undoAndWait()
        XCTAssertEqual(notifications, [.browser])
    }

    func testUndoAndRedoKeepUnrelatedDefaultsChangedOutsideTheSettingsWindow() {
        let vm = makePreferencesVM(restoring: ["isShowIconInMenuBar", "indicatorOpacity"])
        vm.update {
            $0.isShowIconInMenuBar = true
            $0.indicatorOpacity = 1
        }
        vm.resetUndoHistory()
        UserDefaults.standard.set(false, forKey: "isShowIconInMenuBar")
        vm.update { $0.indicatorOpacity = 0.5 }

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
    }

    func testUndoAndRedoKeepExternalChangesBetweenSettingsEdits() {
        let vm = makePreferencesVM(restoring: ["isShowIconInMenuBar", "indicatorOpacity", "isShowCapsLockStatus"])
        vm.update {
            $0.isShowIconInMenuBar = true
            $0.indicatorOpacity = 1
            $0.isShowCapsLockStatus = true
        }
        vm.resetUndoHistory()
        vm.undoManager.groupsByEvent = false
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.indicatorOpacity = 0.5 }
        vm.undoManager.endUndoGrouping()

        UserDefaults.standard.set(false, forKey: "isShowIconInMenuBar")
        vm.undoManager.beginUndoGrouping()
        vm.binding(\.isShowCapsLockStatus).wrappedValue = false
        vm.undoManager.endUndoGrouping()

        vm.undoManager.undo()
        XCTAssertTrue(vm.preferences.isShowCapsLockStatus)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)

        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        vm.undoManager.redo()
        XCTAssertFalse(vm.preferences.isShowCapsLockStatus)
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
    }

    func testSliderDragRestoresBothTheContinuousSizeAndItsChangedPreset() {
        let vm = makePreferencesVM(restoring: ["indicatorCustomSize", "indicatorSize", "isShowIconInMenuBar"])
        vm.update {
            $0.isShowIconInMenuBar = true
            $0.indicatorCustomSize = 24
            $0.indicatorSize = .medium
        }
        vm.resetUndoHistory()
        let drag = UUID()
        vm.withContinuousEdit(drag) {
            vm.update { $0.indicatorCustomSize = 25 }
        }
        UserDefaults.standard.set(false, forKey: "isShowIconInMenuBar")
        vm.withContinuousEdit(drag) {
            vm.update {
                $0.indicatorCustomSize = 36
                $0.indicatorSize = .large
            }
        }
        vm.endContinuousEdit(drag)

        vm.undoManager.undo()
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        XCTAssertEqual(vm.preferences.indicatorCustomSize, 24)
        XCTAssertEqual(vm.preferences.indicatorSize, .medium)
        vm.undoManager.redo()
        XCTAssertFalse(vm.preferences.isShowIconInMenuBar)
        XCTAssertEqual(vm.preferences.indicatorCustomSize, 36)
        XCTAssertEqual(vm.preferences.indicatorSize, .large)
    }

    func testSyncedAppearancePreviewPreservesUndoAndRedo() {
        let vm = makePreferencesVM(restoring: ["isAutoAppearanceMode", "appearanceMode", "indicatorOpacity"])
        vm.update(undoable: false) {
            $0.isAutoAppearanceMode = true
            $0.appearanceMode = .light
            $0.indicatorOpacity = 1
        }
        let picker = AppearanceSettingsView.appearanceModeBinding(for: vm)
        vm.undoManager.groupsByEvent = false
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.indicatorOpacity = 0.5 }
        vm.undoManager.endUndoGrouping()
        vm.undoManager.groupsByEvent = true

        picker.wrappedValue = .dark
        XCTAssertEqual(vm.preferences.appearanceMode, .dark)
        vm.syncPreviewAppearance(with: .light)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertEqual(vm.preferences.appearanceMode, .light)
        XCTAssertFalse(vm.undoManager.canUndo)

        picker.wrappedValue = .dark
        guard vm.undoManager.canRedo else { return XCTFail("Previewing a color scheme erased Redo") }
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        XCTAssertEqual(vm.preferences.appearanceMode, .dark)
    }

    func testManualAppearanceSelectionUndoesAndRedoes() {
        let vm = makePreferencesVM(restoring: ["isAutoAppearanceMode", "appearanceMode"])
        vm.update(undoable: false) {
            $0.isAutoAppearanceMode = false
            $0.appearanceMode = .light
        }
        let picker = AppearanceSettingsView.appearanceModeBinding(for: vm)
        picker.wrappedValue = .dark
        XCTAssertEqual(vm.preferences.appearanceMode, .dark)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.appearanceMode, .light)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.appearanceMode, .dark)
    }

    func testUndoTurningOnSyncRestoresTheManualAppearance() {
        let vm = makePreferencesVM(restoring: ["isAutoAppearanceMode", "appearanceMode"])
        vm.update {
            $0.isAutoAppearanceMode = false
            $0.appearanceMode = .dark
        }
        vm.resetUndoHistory()
        vm.update { $0.isAutoAppearanceMode = true }
        vm.syncPreviewAppearance(with: .light)

        vm.undoManager.undo()
        XCTAssertFalse(vm.preferences.isAutoAppearanceMode)
        XCTAssertEqual(vm.preferences.appearanceMode, .dark)
        vm.undoManager.redo()
        XCTAssertTrue(vm.preferences.isAutoAppearanceMode)
        XCTAssertEqual(vm.preferences.appearanceMode, .light)
    }

    func testOpeningGeneralCannotUndoLostAccessibilityAccess() {
        let vm = makePreferencesVM(restoring: ["isDetectSpotlightLikeApp", "indicatorOpacity", "shortcutOwnerIDs"])
        vm.permissionsVM.isAccessibilityEnabled = false
        vm.update {
            $0.isEnhancedModeEnabled = true
            $0.indicatorOpacity = 1
        }
        vm.resetUndoHistory()
        vm.undoManager.groupsByEvent = false
        vm.undoManager.beginUndoGrouping()
        vm.update { $0.indicatorOpacity = 0.5 }
        vm.undoManager.endUndoGrouping()
        vm.undoManager.groupsByEvent = true

        let indicator = makeIndicator(vm)
        defer { KeyboardShortcuts.removeAllHandlers() }
        let view = GeneralSettingsView()
            .environment(\.managedObjectContext, vm.container.viewContext)
            .environmentObject(NavigationVM())
            .environmentObject(vm)
            .environmentObject(vm.permissionsVM)
            .environmentObject(indicator)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.setContentSize(NSSize(width: 650, height: 720))
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        vm.undoManager.undo()
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        vm.undoManager.redo()
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
    }

    func testUndoAfterAccessibilityReturnsKeepsEnhancedModeOff() {
        let vm = makePreferencesVM(restoring: ["isDetectSpotlightLikeApp", "indicatorOpacity"])
        vm.update {
            $0.isEnhancedModeEnabled = true
            $0.indicatorOpacity = 1
        }
        vm.resetUndoHistory()
        vm.update { $0.indicatorOpacity = 0.5 }
        vm.permissionsVM.isAccessibilityEnabled = false
        vm.disableEnhancedModeIfUnavailable()
        vm.permissionsVM.isAccessibilityEnabled = true

        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)

        vm.resetUndoHistory()
        vm.update { $0.isEnhancedModeEnabled = true }
        vm.undoManager.undo()
        XCTAssertFalse(vm.preferences.isEnhancedModeEnabled)
        vm.undoManager.redo()
        XCTAssertTrue(vm.preferences.isEnhancedModeEnabled)
    }

    func testUndoKeepsTheAutomaticPreviewInTheSystemAppearance() throws {
        let vm = makePreferencesVM(restoring: [
            "isAutoAppearanceMode", "appearanceMode", "indicatorOpacity", "shortcutOwnerIDs",
        ])
        vm.update {
            $0.isAutoAppearanceMode = true
            $0.appearanceMode = .dark
            $0.indicatorOpacity = 1
        }
        vm.resetUndoHistory()
        let indicator = makeIndicator(vm)
        defer { KeyboardShortcuts.removeAllHandlers() }
        let view = AppearanceSettingsView()
            .environmentObject(vm)
            .environmentObject(NavigationVM())
            .environmentObject(indicator)
            .environmentObject(InputSourceVM(preferencesVM: vm))
            .environment(\.colorScheme, .light)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.setContentSize(NSSize(width: 650, height: 720))
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(vm.preferences.appearanceMode, .light)
        XCTAssertFalse(vm.undoManager.canUndo)
        vm.update { $0.indicatorOpacity = 0.5 }
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 1)
        XCTAssertEqual(vm.preferences.appearanceMode, .light)

        vm.syncPreviewAppearance(with: .dark)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.indicatorOpacity, 0.5)
        XCTAssertEqual(vm.preferences.appearanceMode, .dark)
    }

    func testShortcutModeUndoAndRedoUpdateActiveHandlers() throws {
        let vm = makePreferencesVM(restoring: ["shortcutOwnerIDs", "shortcutModeGroupMapping", "singleModifierGroupMapping"])
        vm.addHotKeyGroup(inputSources: [])
        let group = try XCTUnwrap(vm.getHotKeyGroups().first)
        let name = KeyboardShortcuts.Name(try XCTUnwrap(group.id))
        let shortcut = try unusedTestShortcut()
        KeyboardShortcuts.setShortcut(shortcut, for: name)
        defer {
            KeyboardShortcuts.removeAllHandlers()
            KeyboardShortcuts.reset([name])
        }
        vm.updateShortcutMode(.keyboardShortcut, for: group)
        vm.resetUndoHistory()

        let indicator = makeIndicator(vm)

        func performAndWait(_ action: () -> Void) {
            let restored = expectation(description: "Undo or redo applied")
            let observation = vm.undoRedoChanges.first().sink { restored.fulfill() }
            action()
            wait(for: [restored], timeout: 2)
            observation.cancel()
        }

        withExtendedLifetime(indicator) {
            XCTAssertTrue(KeyboardShortcuts.isEnabled(for: name))
            vm.updateShortcutMode(.singleModifier, for: group)
            indicator.refreshShortcut()
            XCTAssertFalse(KeyboardShortcuts.isEnabled(for: name))
            performAndWait(vm.undoManager.undo)
            XCTAssertTrue(KeyboardShortcuts.isEnabled(for: name))
            performAndWait(vm.undoManager.redo)
            XCTAssertFalse(KeyboardShortcuts.isEnabled(for: name))
        }
    }

    func testDeletingSwitchingGroupUndoesAndRedoesItsShortcut() throws {
        let vm = makePreferencesVM(restoring: [
            "shortcutModeGroupMapping", "singleModifierTriggerGroupMapping", "singleModifierGroupMapping",
        ])
        vm.addHotKeyGroup(inputSources: [])
        let group = try XCTUnwrap(vm.getHotKeyGroups().first)
        let id = try XCTUnwrap(group.id)
        let name = KeyboardShortcuts.Name(id)
        let shortcut = KeyboardShortcuts.Shortcut(.a, modifiers: [.command, .option, .shift])
        KeyboardShortcuts.setShortcut(shortcut, for: name)
        defer { KeyboardShortcuts.reset([name]) }
        vm.updateShortcutMode(.keyboardShortcut, for: group)
        vm.resetUndoHistory()

        vm.deleteHotKeyGroup(group)
        XCTAssertTrue(vm.getHotKeyGroups().isEmpty)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: name))

        vm.undoManager.undo()
        XCTAssertEqual(vm.getHotKeyGroups().first?.id, id)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name), shortcut)

        vm.undoManager.redo()
        XCTAssertTrue(vm.getHotKeyGroups().isEmpty)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: name))
    }

    func testUndoAndRedoForPreferencesAppRuleBrowserRuleAndTerminalRule() throws {
        let vm = makePreferencesVM(restoring: [
            "indicatorOpacity", "indicatorAnimationSpeed", "indicatorHideDelay", "isActiveWhenSwitchApp", "terminalRules",
        ])
        let container = vm.container
        vm.update {
            $0.indicatorOpacity = 1
            $0.indicatorAnimationSpeed = 1
            $0.indicatorHideDelay = 1
        }
        vm.resetUndoHistory()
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

    func testFailedSettingsImportPreservesAppRulesAndUndoRedo() throws {
        let vm = makePreferencesVM(restoring: [])
        let rule = vm.addAppCustomization(
            URL(fileURLWithPath: "/Applications/Safari.app"),
            bundleId: "com.apple.Safari"
        )
        vm.undoManager.endUndoGrouping()
        vm.undoManager.beginUndoGrouping()
        vm.setHideIndicator(rule, true)
        vm.undoManager.endUndoGrouping()
        vm.undoManager.beginUndoGrouping()
        vm.setForceEnglishPunctuation(rule, true)
        vm.undoManager.undo()
        try vm.container.viewContext.save()

        let json: [String: Any] = [
            "schemaVersion": 1, "preferences": [:],
            "appRules": [[:]], "browserRules": [], "keyboardConfigs": [], "hotKeyGroups": [],
            "keyboardShortcuts": [:],
        ]
        let backup = try PreferencesVM.decodeSettingsBackup(from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try vm.importSettingsBackup(backup))
        XCTAssertEqual(try vm.container.viewContext.fetch(AppRule.fetchRequest()), [rule])
        XCTAssertTrue(rule.hideIndicator)
        XCTAssertFalse(rule.forceEnglishPunctuation)

        vm.undoManager.undo()
        XCTAssertFalse(rule.hideIndicator)
        vm.undoManager.redo()
        XCTAssertTrue(rule.hideIndicator)
        vm.undoManager.redo()
        XCTAssertTrue(rule.forceEnglishPunctuation)
    }

    func testShowCurrentInputSourceDefaultsUndoRedoAndSettingsBackup() throws {
        let keys = Mirror(reflecting: SettingsBackupPreferences()).children.compactMap { $0.label }
            .map { $0 == "isEnhancedModeEnabled" ? "isDetectSpotlightLikeApp" : $0 }
        let vm = makePreferencesVM(restoring: keys)
        let names = Set(InputSource.sources.flatMap { [$0.id, $0.persistentIdentifier] })
            .union([PreferencesVM.functionKeysToggleShortcutId, PreferencesVM.showCurrentInputSourceShortcutId])
            .map { KeyboardShortcuts.Name($0) }
        let savedShortcuts = names.map { ($0, KeyboardShortcuts.getShortcut(for: $0)) }
        defer {
            for (name, shortcut) in savedShortcuts where KeyboardShortcuts.getShortcut(for: name) != shortcut {
                KeyboardShortcuts.setShortcut(shortcut, for: name)
            }
        }

        let shortcutName = KeyboardShortcuts.Name(PreferencesVM.showCurrentInputSourceShortcutId)
        KeyboardShortcuts.setShortcut(nil, for: shortcutName)
        for key in [
            "showCurrentInputSourceShortcutMode",
            "showCurrentInputSourceSingleModifierTrigger",
            "showCurrentInputSourceModifierCombo",
        ] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        vm.resetUndoHistory()

        XCTAssertEqual(vm.showCurrentInputSourceMode(), .keyboardShortcut)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .singlePress)
        XCTAssertNil(vm.showCurrentInputSourceCombo())
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: shortcutName))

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

        let shortcut = KeyboardShortcuts.Shortcut(.i, modifiers: [.command, .shift])
        KeyboardShortcuts.setShortcut(shortcut, for: shortcutName)
        vm.update { $0.shortcutOwnerIDs = [PreferencesVM.showCurrentInputSourceShortcutId] }
        let exportedData = try vm.exportSettingsBackupData()
        vm.update { $0.shortcutOwnerIDs = [] }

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
        XCTAssertEqual(vm.preferences.shortcutOwnerIDs, [PreferencesVM.showCurrentInputSourceShortcutId])
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .singleModifier)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .doublePress)
        XCTAssertEqual(vm.showCurrentInputSourceCombo(), combo)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: shortcutName), shortcut)

        let source = try XCTUnwrap(InputSource.sources.first)
        var legacyPreferences = SettingsBackupPreferences()
        legacyPreferences.shortcutModeInputSourceMapping = [source.persistentIdentifier: .singleModifier]
        legacyPreferences.singleModifierTriggerInputSourceMapping = [source.persistentIdentifier: .doublePress]
        legacyPreferences.singleModifierInputSourceMapping = [source.persistentIdentifier: combo]
        let legacyBackup = SettingsBackup(
            app: .current,
            preferences: legacyPreferences,
            appRules: [],
            browserRules: [],
            keyboardConfigs: [],
            hotKeyGroups: [],
            keyboardShortcuts: [:]
        )
        try vm.importSettingsBackup(legacyBackup)
        XCTAssertEqual(vm.preferences.shortcutOwnerIDs, [])
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: shortcutName))
        XCTAssertEqual(vm.showCurrentInputSourceMode(), .keyboardShortcut)
        XCTAssertEqual(vm.showCurrentInputSourceTrigger(), .singlePress)
        XCTAssertNil(vm.showCurrentInputSourceCombo())
        XCTAssertEqual(vm.shortcutMode(for: source), .singleModifier)
        XCTAssertEqual(vm.singleModifierTrigger(for: source), .doublePress)
        XCTAssertEqual(vm.modifierCombo(for: source), combo)
        XCTAssertFalse(vm.undoManager.canUndo)
    }
}
