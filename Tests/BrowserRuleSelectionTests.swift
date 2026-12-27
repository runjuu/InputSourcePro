import Combine
import CoreData
import KeyboardShortcuts
import SwiftUI
import XCTest
@testable import Input_Source_Pro

@MainActor
final class BrowserRuleSelectionTests: XCTestCase {
    private final class MenuInputSourceVM: InputSourceVM {
        override func select(inputSource: InputSource, app: NSRunningApplication? = nil) {}
    }

    private var preferencesVM: PreferencesVM!
    private var context: NSManagedObjectContext { preferencesVM.container.viewContext }

    override func setUpWithError() throws {
        try super.setUpWithError()
        preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
    }

    override func tearDownWithError() throws {
        preferencesVM = nil
        try super.tearDownWithError()
    }

    func testFirstEnabledRuleSkipsDisabledMatchingRule() {
        let disabled = makeRule(type: .domain, value: "example.com", disabled: true)
        let enabled = makeRule(type: .domain, value: "example.com")

        let result = BrowserRule.firstEnabledRule(
            matching: URL(string: "https://example.com/account")!,
            in: [disabled, enabled]
        )

        XCTAssertTrue(result === enabled)
    }

    func testFirstEnabledRuleReturnsNilWhenOnlyMatchIsDisabled() {
        let disabled = makeRule(type: .domain, value: "example.com", disabled: true)

        let result = BrowserRule.firstEnabledRule(
            matching: URL(string: "https://example.com/account")!,
            in: [disabled]
        )

        XCTAssertNil(result)
    }

    func testFirstEnabledRulePreservesEnabledRulePriority() {
        let first = makeRule(type: .domainSuffix, value: "example.com")
        let second = makeRule(type: .domain, value: "app.example.com")

        let result = BrowserRule.firstEnabledRule(
            matching: URL(string: "https://app.example.com/account")!,
            in: [first, second]
        )

        XCTAssertTrue(result === first)
    }

    func testFirstEnabledRuleSkipsActionlessRules() {
        let actionless = makeRule(type: .domain, value: "example.com", hideIndicator: false)
        let active = makeRule(type: .domainSuffix, value: "example.com", hideIndicator: true)

        let result = BrowserRule.firstEnabledRule(
            matching: URL(string: "https://example.com/account")!,
            in: [actionless, active]
        )

        XCTAssertTrue(result === active)
    }

    func testLookupLoadsKeyboardsOnlyForMatchingRulesAndOnlyOnce() throws {
        let missing = makeRule(type: .domain, value: "example.org", hideIndicator: false)
        missing.inputSourceId = "uninstalled"
        let active = makeRule(type: .domainSuffix, value: "example.org", hideIndicator: false)
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        active.inputSourceId = keyboard.persistentIdentifier
        var loads = 0
        let sources = {
            loads += 1
            return [keyboard]
        }

        let unrelated = URL(string: "https://unrelated.org")!
        XCTAssertNil(BrowserRule.firstEnabledRule(matching: unrelated, in: [missing, active], inputSources: sources))
        XCTAssertEqual(loads, 0)

        let matching = URL(string: "https://example.org")!
        XCTAssertTrue(BrowserRule.firstEnabledRule(matching: matching, in: [missing, active], inputSources: sources) === active)
        XCTAssertEqual(loads, 1)
    }

    func testSampleURLMatchesTheAddressUsedForBrowserRules() throws {
        XCTAssertNil(BrowserRule.sampleURL(from: "https://"))
        XCTAssertNil(BrowserRule.sampleURL(from: "chrome://"))
        XCTAssertNil(BrowserRule.sampleURL(from: "1a://example.org"))
        XCTAssertEqual(BrowserRule.sampleURL(from: "//login.example.com/path")?.absoluteString, "http://login.example.com/path")
        for bare in ["example.org:8001/docs", "example.org/?next=https://other.org", "example.org/path/https://other.org"] {
            XCTAssertEqual(BrowserRule.sampleURL(from: bare)?.absoluteString, "http://\(bare)")
        }

        let domain = try XCTUnwrap(BrowserRule.sampleURL(from: "HTTPS://example.org/path"))
        XCTAssertTrue(BrowserRule.validate(type: .domain, url: domain, value: "example.org"))

        let page = try XCTUnwrap(BrowserRule.sampleURL(from: "https://example.org/docs?q=%23#title"))
        XCTAssertTrue(BrowserRule.validate(type: .urlRegex, url: page, value: #"^https://example\.org/docs\?q=%23$"#))
    }

    func testSampleURLRecognizesBrowserNewTabs() {
        for address in [
            "favorites://", "edge://newtab/", "chrome://newtab/", "chrome://new-tab-page/",
            "chrome://vivaldi-webui/", "about:newtab",
        ] {
            XCTAssertEqual(BrowserRule.sampleURL(from: address), .newtab, address)
        }
    }

    func testSampleURLMatchesBrowserSpecificNewTabsAndRegularPages() throws {
        let whale = "chrome-extension://mdppnmkhoflepinhojdkmkanhhlkginn"
        for (browser, address, isNewTab) in [
            (Browser.EgoLite, "ego://newtab/", true),
            (.EgoLite, "ego://newtab", true),
            (.EgoLite, "ego://new-tab-page/", true),
            (.EgoLite, "ego://new-tab-page", true),
            (.EgoLite, "EGO://NewTab/", true),
            (.EgoLite, "ego://settings/", false),
            (.EgoLite, "ego://newtab-footer/", false),
            (.Whale, "\(whale)/index.html", true),
            (.Whale, "\(whale)/settings.html", false),
            (.Whale, "chrome-extension://other/index.html", false),
        ] {
            let url = try XCTUnwrap(URL(string: address))
            let runtime = browser.normalizedTabURL(url)
            let sample = try XCTUnwrap(BrowserRule.sampleURL(from: address))
            let pattern = "^\(try XCTUnwrap(url.scheme))://"
            XCTAssertEqual(runtime, isNewTab ? .newtab : url, address)
            XCTAssertEqual(sample, runtime, address)
            XCTAssertEqual(BrowserRule.validate(type: .urlRegex, url: sample, value: pattern), !isNewTab, address)
            XCTAssertEqual(Browser.Chrome.normalizedTabURL(url), url, address)
        }
    }

    func testSampleURLAcceptsHostlessBrowserPages() {
        for address in [
            "about:preferences", "file:///Users/test/Documents/task.html", "view-source:https://example.org/",
            "data:text/plain,Hello", "blob:https://example.org/123",
        ] {
            XCTAssertEqual(BrowserRule.sampleURL(from: address + "#title")?.absoluteString, address)
        }
        for host in ["about", "data", "blob", "view-source"] {
            let address = "\(host):8001/docs"
            XCTAssertEqual(BrowserRule.sampleURL(from: address)?.absoluteString, "http://\(address)")
        }
        for invalid in ["about:", "file://", "https:///path", "view-source:", "data:", "blob:"] {
            XCTAssertNil(BrowserRule.sampleURL(from: invalid), invalid)
        }
    }

    func testMenuRulesMatchTheirSavedSamplesForInternalBrowserPages() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        for url in [URL.newtab, URL(string: "chrome://settings/")!] {
            choose(keyboard, for: url)
            let rule = try XCTUnwrap(preferencesVM.getBrowserRule(url: url))
            let sample = try XCTUnwrap(rule.sample)
            let sampleURL = try XCTUnwrap(BrowserRule.sampleURL(from: sample))
            XCTAssertEqual(sampleURL, url)
            XCTAssertTrue(rule.validate(url: sampleURL), sample)
        }
    }

    func testURLRegexWithEmptyPatternMatchesNothing() {
        let emptyRegex = makeRule(type: .urlRegex, value: "   ", hideIndicator: true)

        XCTAssertFalse(emptyRegex.validate(url: URL(string: "https://example.com")!))
        XCTAssertNil(
            BrowserRule.firstEnabledRule(
                matching: URL(string: "https://example.com")!,
                in: [emptyRegex]
            )
        )
    }

    func testRuleWarningReasonForBrowserRules() {
        XCTAssertNotNil(
            RuleWarningReason.browserRuleWarning(value: "   ", hasConfiguredAction: true, hasMissingKeyboard: false)
        )
        XCTAssertNotNil(
            RuleWarningReason.browserRuleWarning(value: "example.com", hasConfiguredAction: false, hasMissingKeyboard: false)
        )
        XCTAssertNotNil(
            RuleWarningReason.browserRuleWarning(value: "example.com", hasConfiguredAction: true, hasMissingKeyboard: true)
        )
        XCTAssertNil(
            RuleWarningReason.browserRuleWarning(value: "example.com", hasConfiguredAction: true, hasMissingKeyboard: false)
        )
    }

    func testRuleWarningReasonForTerminalRules() {
        XCTAssertNotNil(
            RuleWarningReason.terminalRuleWarning(program: "  ", hasConfiguredAction: true, hasMissingKeyboard: false)
        )
        XCTAssertNotNil(
            RuleWarningReason.terminalRuleWarning(program: "nvim", hasConfiguredAction: false, hasMissingKeyboard: false)
        )
        XCTAssertNotNil(
            RuleWarningReason.terminalRuleWarning(program: "nvim", hasConfiguredAction: true, hasMissingKeyboard: true)
        )
        XCTAssertNil(
            RuleWarningReason.terminalRuleWarning(program: "nvim", hasConfiguredAction: true, hasMissingKeyboard: false)
        )
    }

    func testBrowserPickerClearsBothKeyboardsWhenRulesStopBeingMixedBeforeTheAction() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let first = makeRule(type: .domain, value: "first.example")
        let second = makeRule(type: .domain, value: "second.example")
        first.inputSourceId = keyboard.persistentIdentifier
        try context.save()
        let window = detailWindow(BrowserRuleDetailPane(selectedRules: .constant([first, second])))
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)
        ApplicationVMTerminalTests.waitUntil("The keyboard picker shows mixed rules", timeout: 2) {
            keyboardPicker(in: content, containing: keyboard.name)?.titleOfSelectedItem == PickerItem.mixed.title
        }

        let picker = try XCTUnwrap(keyboardPicker(in: content, containing: keyboard.name))
        picker.selectItem(withTitle: PickerItem.empty.title)
        second.inputSourceId = first.inputSourceId
        XCTAssertTrue(picker.sendAction(try XCTUnwrap(picker.action), to: picker.target))
        XCTAssertNil(first.forcedKeyboard)
        XCTAssertNil(second.forcedKeyboard)
    }

    func testAppMenuReenablesDisabledRuleOnlyWhenAssigningAKeyboard() throws {
        let rule = try XCTUnwrap(preferencesVM.addAppCustomization(.current))
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        preferencesVM.setForceKeyboard(rule, keyboard.persistentIdentifier)
        preferencesVM.setHideIndicator(rule, true)
        preferencesVM.setDisabled(rule, true)

        let clear = AppRuleMenuItem(
            app: .current, preferencesVM: preferencesVM,
            inputSourceVM: MenuInputSourceVM(preferencesVM: preferencesVM), inputSource: nil
        )
        XCTAssertEqual(clear.title, "Default".i18n())
        XCTAssertEqual(clear.toolTip, "Default Keyboard Tooltip".i18n())
        clear.forceKeyboard(clear)
        XCTAssertTrue(rule.disabled)
        XCTAssertEqual(rule.forcedKeyboard, keyboard)

        chooseForApp(keyboard)
        XCTAssertFalse(rule.disabled)
        XCTAssertTrue(rule.hideIndicator)
        XCTAssertEqual(rule.forcedKeyboard, keyboard)
    }

    func testAppMenuPublishesOnlyTheSelectedKeyboardWhenCreatingOrReenablingARule() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let vm = try XCTUnwrap(preferencesVM)
        var selections: [String?] = []
        let observation = vm.runtimeRuleChanges.sink {
            selections.append(vm.getActiveAppCustomization(app: .current)?.inputSourceId)
        }
        defer { observation.cancel() }

        chooseForApp(nil)
        XCTAssertNil(vm.getAppCustomization(app: .current))
        XCTAssertTrue(selections.isEmpty)
        chooseForApp(keyboard)
        XCTAssertEqual(selections, [keyboard.persistentIdentifier])
        let rule = try XCTUnwrap(vm.getAppCustomization(app: .current))
        vm.setDisabled(rule, true)
        vm.setForceKeyboard(rule, nil)
        XCTAssertTrue(rule.disabled)

        selections.removeAll()
        chooseForApp(keyboard)
        XCTAssertEqual(selections, [keyboard.persistentIdentifier])
    }

    func testAppDetailResolvesUnavailableKeyboardAgainOnRedraw() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let rule = try XCTUnwrap(preferencesVM.addAppCustomization(.current))
        rule.inputSourceId = "uninstalled"
        try context.save()
        let detail = ApplicationDetail(selectedApp: .constant([rule]))
        try assertKeyboardChange(in: detail, from: nil, to: keyboard) {
            rule.inputSourceId = keyboard.persistentIdentifier
            preferencesVM.objectWillChange.send()
        }
    }

    func testBrowserDetailResolvesUnavailableKeyboardAgainOnRedraw() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let rule = makeRule(type: .domain, value: "example.org")
        rule.inputSourceId = "uninstalled"
        try context.save()
        let detail = BrowserRuleDetailPane(selectedRules: .constant([rule]))
        try assertKeyboardChange(in: detail, from: nil, to: keyboard) {
            rule.inputSourceId = keyboard.persistentIdentifier
            preferencesVM.objectWillChange.send()
        }
    }

    func testAppDetailFollowsMenuChangesWithoutReselecting() throws {
        let rule = try XCTUnwrap(preferencesVM.addAppCustomization(.current))
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        preferencesVM.setForceKeyboard(rule, keyboard.persistentIdentifier)
        let detail = ApplicationDetail(selectedApp: .constant([rule]))
        try assertKeyboardChange(in: detail, from: keyboard, to: nil) {
            chooseForApp(nil)
        }
    }

    func testBrowserDetailFollowsMenuChangesWithoutReselecting() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let url = URL(string: "https://docs.example.org")!
        choose(keyboard, for: url)
        let rule = try XCTUnwrap(preferencesVM.getBrowserRule(url: url))
        let detail = BrowserRuleDetailPane(selectedRules: .constant([rule]))
        try assertKeyboardChange(in: detail, from: keyboard, to: nil) {
            choose(nil, for: url)
        }
    }

    func testBrowserMatchCommitsMarkedTextWhenSwitchingRules() throws {
        try assertBrowserEditOnSelectionChange(\.value)
    }

    func testBrowserFriendlyNameCommitsMarkedTextWhenSwitchingRules() throws {
        try assertBrowserEditOnSelectionChange(\.friendlyName)
    }

    func testBrowserMatchStaysWithOriginalRuleWhenSelectionChangesBeforeResigning() throws {
        try assertBrowserEditOnSelectionChange(\.value, selectFirst: true)
    }

    private func assertBrowserEditOnSelectionChange(
        _ field: KeyPath<BrowserRule, String?>, selectFirst: Bool = false
    ) throws {
        struct Detail: View {
            @ObservedObject var selection: RulesSelectionState

            var body: some View {
                BrowserRuleDetailPane(selectedRules: $selection.selectedBrowserRules)
            }
        }

        let first = makeRule(type: .urlRegex, value: "one.example.org")
        first.friendlyName = "One"
        let second = makeRule(type: .urlRegex, value: "two.example.org")
        second.friendlyName = "Two"
        try context.save()
        preferencesVM.resetUndoHistory()

        let selection = RulesSelectionState()
        selection.selectedBrowserRules = [first]
        let window = detailWindow(Detail(selection: selection))
        defer { window.orderOut(nil) }
        let original = try XCTUnwrap(first[keyPath: field])
        let other = try XCTUnwrap(second[keyPath: field])
        try commitMarkedText(in: window, replacing: original, switchingTo: other, selectFirst: selectFirst) {
            selection.selectedBrowserRules = [second]
        }

        XCTAssertEqual(first[keyPath: field], "漢字")
        XCTAssertEqual(second[keyPath: field], other)
        XCTAssertTrue(preferencesVM.undoManager.canUndo)
        preferencesVM.undoManager.undo()
        XCTAssertEqual(first[keyPath: field], original)
        XCTAssertEqual(second[keyPath: field], other)
        XCTAssertFalse(preferencesVM.undoManager.canUndo)
    }

    func testTerminalProgramStaysWithOriginalRuleWhenSelectionChangesBeforeResigning() throws {
        struct Detail: View {
            @ObservedObject var selection: RulesSelectionState

            var body: some View {
                TerminalRuleDetailPane(selectedRuleIds: $selection.selectedTerminalRuleIds)
            }
        }

        let first = TerminalRule(program: "vim", hideIndicator: true)
        let second = TerminalRule(program: "less", hideIndicator: true)
        try restoreDefaultsAfterTest(["terminalRules"])
        preferencesVM.update { $0.terminalRules = [first, second] }
        preferencesVM.resetUndoHistory()

        let selection = RulesSelectionState()
        selection.selectedTerminalRuleIds = [first.id]
        let window = detailWindow(Detail(selection: selection))
        defer { window.orderOut(nil) }
        try commitMarkedText(in: window, replacing: first.program, switchingTo: second.program, selectFirst: true) {
            selection.selectedTerminalRuleIds = [second.id]
        }

        XCTAssertEqual(preferencesVM.terminalRules.map(\.program), ["漢字", second.program])
        preferencesVM.undoManager.undo()
        XCTAssertEqual(preferencesVM.terminalRules.map(\.program), [first.program, second.program])
    }

    func testAddingBrowserRuleCommitsMarkedTextToOriginalRule() throws {
        try checkBrowserComposition(.add)
    }

    func testDuplicatingBrowserRuleCopiesCommittedText() throws {
        try checkBrowserComposition(.duplicate)
    }

    func testSelectingBrowserRowCommitsMarkedTextToOriginalRule() throws {
        try checkBrowserComposition(.select)
    }

    func testAddingTerminalRuleCommitsMarkedTextToOriginalRule() throws {
        try checkTerminalComposition(.add)
    }

    func testDuplicatingTerminalRuleCopiesCommittedText() throws {
        try checkTerminalComposition(.duplicate)
    }

    func testAddingTerminalRuleRevealsSelectionInLongList() throws {
        try restoreDefaultsAfterTest(["terminalRules"])
        preferencesVM.update {
            $0.terminalRules = [TerminalRule(program: "")] + (1..<60).map { TerminalRule(program: "cmd\($0)") }
        }
        try performWhileComposing(.add, in: TerminalRulesSettingsView())
    }

    func testAddingTerminalRuleReplacesOffscreenSelection() throws {
        try checkNewTerminalRuleSelection(filter: "")
    }

    func testAddingFilteredTerminalRuleReplacesOffscreenSelection() throws {
        try checkNewTerminalRuleSelection(filter: "cmd")
    }

    private func checkNewTerminalRuleSelection(filter: String) throws {
        try restoreDefaultsAfterTest(["terminalRules"])
        let matches = (0..<60).map { TerminalRule(program: "cmd\($0)") }
        let rules = [TerminalRule(program: "vim")] + matches + [TerminalRule(program: "ssh")]
        preferencesVM.update { $0.terminalRules = rules }

        let selection = RulesSelectionState()
        selection.terminalSearchQuery = filter
        var buttons = [CGFloat: PrimitiveButtonStyleConfiguration]()
        let list = TerminalRulesListColumn()
            .environmentObject(selection)
            .environmentObject(RulesLayoutState())
            .environment(\.layoutDirection, .leftToRight)
            .buttonStyle(ListButton { buttons[$0] = $1 })
        let window = detailWindow(list)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(ruleList(in: content))
        ApplicationVMTerminalTests.waitUntil("The first matching rule is selected", timeout: 2) {
            table.numberOfRows == (filter.isEmpty ? rules.count : matches.count) && table.selectedRow == 0
        }
        let lastRow = table.numberOfRows - 1
        table.scrollRowToVisible(lastRow)
        ApplicationVMTerminalTests.waitUntil("The selection is offscreen", timeout: 2) {
            table.rowView(atRow: 0, makeIfNecessary: false) == nil
                && table.rowView(atRow: lastRow, makeIfNecessary: false) != nil
        }

        try XCTUnwrap(buttons.min { $0.key < $1.key }?.value).trigger()
        waitForLastRowSelection(rules.count, in: content)
        XCTAssertEqual(selection.terminalSearchQuery, "")
        XCTAssertEqual(selection.selectedTerminalRuleIds, [try XCTUnwrap(preferencesVM.terminalRules.last).id])
    }

    func testAddingAnExistingAppRevealsThatRule() throws {
        for i in 0..<60 {
            _ = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/A\(i).app"), bundleId: "test.app.\(i)")
        }
        let url = URL(fileURLWithPath: "/Z.app")
        _ = preferencesVM.addAppCustomization(url, bundleId: "test.last")
        let selection = RulesSelectionState()
        let list = AppRulesListColumn()
            .environment(\.managedObjectContext, context)
            .environmentObject(selection)
            .environmentObject(RulesLayoutState())
        let window = detailWindow(list)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)
        ApplicationVMTerminalTests.waitUntil("The first app is selected", timeout: 2) {
            ruleList(in: content)?.selectedRow == 0
        }

        let existing = preferencesVM.addAppCustomization(url, bundleId: "test.last")
        selection.selectAddedApps([existing])
        waitForLastRowSelection(60, in: content)
    }

    func testConfirmingAppDeletionKeepsAppsSelectedByALateDrop() throws {
        func app(_ name: String) -> AppRule {
            preferencesVM.addAppCustomization(URL(fileURLWithPath: "/\(name).app"), bundleId: "test.\(name)")
        }
        let selection = RulesSelectionState()
        selection.selectedApps = [app("A"), app("B")]
        let dropped: Set<AppRule> = [app("C"), app("D")]
        var buttons = [CGFloat: PrimitiveButtonStyleConfiguration]()
        let list = AppRulesListColumn()
            .environment(\.managedObjectContext, context)
            .environmentObject(selection)
            .environmentObject(RulesLayoutState())
            .environment(\.layoutDirection, .leftToRight)
            .buttonStyle(ListButton { buttons[$0] = $1 })
        let window = detailWindow(list)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)
        ApplicationVMTerminalTests.waitUntil("Both original apps are selected", timeout: 2) {
            ruleList(in: content)?.selectedRowIndexes == IndexSet(0..<2) && buttons.count == 2
        }
        try XCTUnwrap(buttons.max { $0.key < $1.key }?.value).trigger()
        ApplicationVMTerminalTests.waitUntil("Delete confirmation opens", timeout: 2) {
            window.attachedSheet != nil
        }
        let alert = try XCTUnwrap(window.attachedSheet?.contentView)
        let delete = try XCTUnwrap(controls(in: alert).first { $0.title == "Delete".i18n() })
        selection.selectAddedApps(dropped)
        delete.performClick(nil)

        ApplicationVMTerminalTests.waitUntil("The confirmed apps are removed", timeout: 2) {
            ruleList(in: content)?.numberOfRows == 2
        }
        XCTAssertEqual(Set(try context.fetch(AppRule.fetchRequest())), dropped)
        XCTAssertEqual(selection.selectedApps, dropped)
    }

    func testDuplicatingBrowserRuleRevealsSelectionInLongList() throws {
        _ = makeRule(type: .domain, value: "")
        for i in 1..<60 { _ = makeRule(type: .domain, value: "site\(i).example") }
        try context.save()
        try performWhileComposing(.duplicate, in: BrowserRulesSettingsView())
    }

    func testSelectingTerminalRowCommitsMarkedTextToOriginalRule() throws {
        try checkTerminalComposition(.select)
    }

    func testAppDetailShowsLastRowAfterRapidSelectionChanges() throws {
        let first = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/First.app"), bundleId: "test.first")
        let second = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/Second.app"), bundleId: "test.second")
        preferencesVM.setFunctionKeyMode(first, .mediaKeys)
        preferencesVM.setFunctionKeyMode(second, .functionKeys)
        let window = detailWindow(RulesSettingsView().environment(\.managedObjectContext, context), width: 800)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)
        let title = "Use Function Keys".i18n()
        ApplicationVMTerminalTests.waitUntil("The first app shows media keys", timeout: 2) {
            keyboardPicker(in: content, containing: title)?.titleOfSelectedItem == "Use Media Keys".i18n()
        }

        let table = try XCTUnwrap(ruleList(in: content))
        for row in [1, 0, 1] {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        ApplicationVMTerminalTests.waitUntil("The second app shows function keys", timeout: 2) {
            table.selectedRow == 1 && keyboardPicker(in: content, containing: title)?.titleOfSelectedItem == title
        }
    }

    func testBrowserDetailShowsLastRowAfterRapidSelectionChanges() throws {
        try checkBrowserComposition(.reselect)
    }

    func testTerminalDetailShowsLastRowAfterRapidSelectionChanges() throws {
        try checkTerminalComposition(.reselect)
    }

    private enum ListAction {
        case add, duplicate, select, reselect

        var secondRuleValue: String? {
            switch self {
            case .add, .duplicate: return nil
            case .select: return ""
            case .reselect: return "second.example"
            }
        }
    }

    private func checkBrowserComposition(_ action: ListAction) throws {
        let first = makeRule(type: .domain, value: "")
        if let value = action.secondRuleValue { _ = makeRule(type: .domain, value: value) }
        try context.save()
        try performWhileComposing(action, in: BrowserRulesSettingsView())

        let rules = try context.fetch(BrowserRule.fetchRequest())
        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(first.value, "漢字")
        XCTAssertEqual(rules.first { $0 != first }?.value, action == .duplicate ? "漢字" : action.secondRuleValue ?? "")
    }

    private func checkTerminalComposition(_ action: ListAction) throws {
        try installTerminalRule(TerminalRule(program: ""))
        if let value = action.secondRuleValue { preferencesVM.saveTerminalRule(TerminalRule(program: value)) }
        try performWhileComposing(action, in: TerminalRulesSettingsView())
        XCTAssertEqual(preferencesVM.terminalRules.map(\.program), ["漢字", action == .duplicate ? "漢字" : action.secondRuleValue ?? ""])
    }

    private struct ListButton: PrimitiveButtonStyle {
        @Environment(\.controlSize) private var size
        let capture: (CGFloat, Configuration) -> Void

        func makeBody(configuration: Configuration) -> some View {
            Button(configuration)
                .buttonStyle(.automatic)
                .background(GeometryReader { geometry in
                    Color.clear.onAppear {
                        if size == .regular { capture(geometry.frame(in: .global).minX, configuration) }
                    }
                })
        }
    }

    private func ruleList(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.ruleList(in: $0) }.first
    }

    private func waitForLastRowSelection(_ row: Int, in content: NSView) {
        ApplicationVMTerminalTests.waitUntil("Only row \(row) is selected and visible", timeout: 2) {
            guard let table = self.ruleList(in: content) else { return false }
            return table.numberOfRows == row + 1
                && table.selectedRowIndexes == IndexSet(integer: row)
                && table.rows(in: table.visibleRect).contains(row)
        }
    }

    private func performWhileComposing(_ action: ListAction, in settings: some View) throws {
        preferencesVM.resetUndoHistory()
        var buttons = [CGFloat: PrimitiveButtonStyleConfiguration]()
        let view = settings
            .environment(\.managedObjectContext, context)
            .environment(\.layoutDirection, .leftToRight)
            .buttonStyle(ListButton { buttons[$0] = $1 })
        let window = detailWindow(view, width: 800)
        defer { window.orderOut(nil) }

        let expectedValue = action == .reselect ? action.secondRuleValue : nil
        try commitMarkedText(in: window, replacing: "", switchingTo: expectedValue, selectFirst: true) {
            let content = try XCTUnwrap(window.contentView)
            let table = try XCTUnwrap(ruleList(in: content))
            let targetRow = action == .add || action == .duplicate ? table.numberOfRows : 1
            switch action {
            case .add:
                try XCTUnwrap(buttons.min { $0.key < $1.key }?.value).trigger()
            case .duplicate:
                let row = table.convert(table.rect(ofRow: 0), to: nil)
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: .rightMouseDown, location: NSPoint(x: row.midX, y: row.midY),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                let menu = try XCTUnwrap(table.menu(for: event))
                menu.update()
                let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "Duplicate".i18n() })
                menu.performActionForItem(at: index)
            case .select, .reselect:
                for row in action == .reselect ? [1, 0, 1] : [1] {
                    table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
            }
            window.layoutIfNeeded()
            waitForLastRowSelection(targetRow, in: content)
        }
    }

    private func textField(in view: NSView, showing text: String) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, field.stringValue == text { return field }
        return view.subviews.lazy.compactMap { self.textField(in: $0, showing: text) }.first
    }

    private func commitMarkedText(
        in window: NSWindow, replacing original: String, switchingTo other: String?,
        selectFirst: Bool, select: () throws -> Void
    ) throws {
        let content = try XCTUnwrap(window.contentView)
        ApplicationVMTerminalTests.waitUntil("The first rule appears", timeout: 2) {
            textField(in: content, showing: original) != nil
        }
        let input = try XCTUnwrap(textField(in: content, showing: original))
        XCTAssertTrue(window.makeFirstResponder(input))
        let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
        editor.setMarkedText(
            "漢字", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: 0, length: editor.string.utf16.count)
        )
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(preferencesVM.undoManager.canUndo)

        if selectFirst { try select() }
        XCTAssertTrue(window.makeFirstResponder(nil))
        if !selectFirst { try select() }
        guard let other else { return }
        ApplicationVMTerminalTests.waitUntil("The second rule appears", timeout: 2) {
            textField(in: content, showing: other) != nil
        }
    }

    private func restoreDefaultsAfterTest(_ keys: [String]) throws {
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let previous = defaults.persistentDomain(forName: domain)
        addTeardownBlock {
            for key in keys { defaults.set(previous?[key], forKey: key) }
        }
    }

    private func installTerminalRule(_ rule: TerminalRule) throws {
        try restoreDefaultsAfterTest(["terminalRules"])
        preferencesVM.update { $0.terminalRules = [rule] }
    }

    func testBrowserListOffersEnhancedModeForConfiguredSafari() throws {
        try restoreDefaultsAfterTest(["isDetectSpotlightLikeApp", "isEnableURLSwitchForSafari"])
        preferencesVM.permissionsVM.isAccessibilityEnabled = true
        preferencesVM.update {
            $0.isEnableURLSwitchForSafari = true
            $0.isEnhancedModeEnabled = false
        }
        _ = makeRule(type: .domain, value: "example.org")
        try context.save()

        struct BannerButton: PrimitiveButtonStyle {
            @Environment(\.controlSize) private var size
            let capture: (Configuration?) -> Void

            func makeBody(configuration: Configuration) -> some View {
                Button(configuration)
                    .buttonStyle(.automatic)
                    .onAppear {
                        if size == .small { capture(configuration) }
                    }
                    .onDisappear {
                        if size == .small { capture(nil) }
                    }
            }
        }

        var action: PrimitiveButtonStyleConfiguration?
        let list = BrowserRulesListColumn()
            .environmentObject(RulesLayoutState())
            .environment(\.managedObjectContext, context)
            .buttonStyle(BannerButton { action = $0 })
        let window = detailWindow(list)
        defer { window.orderOut(nil) }
        ApplicationVMTerminalTests.waitUntil("The browser list offers an action", timeout: 2) {
            action != nil
        }
        try XCTUnwrap(action).trigger()
        XCTAssertTrue(preferencesVM.preferences.isEnhancedModeEnabled)
        XCTAssertTrue(preferencesVM.isBrowserEnabled(.Safari))
        ApplicationVMTerminalTests.waitUntil("The Enhanced Mode prompt disappears", timeout: 2) {
            action == nil
        }

        preferencesVM.permissionsVM.isAccessibilityEnabled = false
        ApplicationVMTerminalTests.waitUntil("Revoking Accessibility brings back the browser setup action", timeout: 2) {
            action != nil
        }
        XCTAssertTrue(preferencesVM.preferences.isEnhancedModeEnabled)
        preferencesVM.permissionsVM.isAccessibilityEnabled = true
        ApplicationVMTerminalTests.waitUntil("Restoring Accessibility clears the browser setup action", timeout: 2) {
            action == nil
        }
    }

    func testSelectingTerminalRulePreservesImportedProgramUntilEdited() throws {
        let rule = TerminalRule(program: " nvim ", hideIndicator: true)
        try installTerminalRule(rule)
        preferencesVM.resetUndoHistory()
        let window = detailWindow(TerminalRuleDetailPane(selectedRuleIds: .constant([rule.id])))
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)

        func programField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { programField(in: $0) }.first
        }

        ApplicationVMTerminalTests.waitUntil("The terminal process appears", timeout: 2) {
            programField(in: content)?.stringValue == rule.program
        }
        XCTAssertEqual(preferencesVM.terminalRules.first?.program, rule.program)
        XCTAssertFalse(preferencesVM.undoManager.canUndo)

        let field = try XCTUnwrap(programField(in: content))
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertEqual(editor.string, rule.program)
        XCTAssertFalse(preferencesVM.undoManager.canUndo)
        editor.insertText(" vim ", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        ApplicationVMTerminalTests.waitUntil("The edited process is saved", timeout: 2) {
            self.preferencesVM.terminalRules.first?.program == "vim"
        }
        XCTAssertTrue(preferencesVM.undoManager.canUndo)
        preferencesVM.undoManager.undo()
        ApplicationVMTerminalTests.waitUntil("Undo restores the imported process", timeout: 2) {
            field.stringValue == rule.program
        }
        XCTAssertEqual(preferencesVM.terminalRules.first?.program, rule.program)
        XCTAssertTrue(preferencesVM.undoManager.canRedo)
        preferencesVM.undoManager.redo()
        ApplicationVMTerminalTests.waitUntil("Redo restores the edited process", timeout: 2) {
            field.stringValue == "vim"
        }
        XCTAssertEqual(preferencesVM.terminalRules.first?.program, "vim")
    }

    func testTerminalDetailFollowsReplacementWithSameID() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let rule = TerminalRule(program: "vim", inputSourceId: keyboard.persistentIdentifier)
        try installTerminalRule(rule)
        let detail = TerminalRuleDetailPane(selectedRuleIds: .constant([rule.id]))
        try assertKeyboardChange(in: detail, from: keyboard, to: nil) {
            preferencesVM.saveTerminalRule(TerminalRule(id: rule.id, program: "nvim", hideIndicator: true))
        }
    }

    func testAppDetailReflectsDisableAndResetWithoutReselecting() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let rule = try XCTUnwrap(preferencesVM.addAppCustomization(.current))
        preferencesVM.setForceKeyboard(rule, keyboard.persistentIdentifier)
        preferencesVM.setKeyboardRestoreStrategy(.RestorePreviouslyUsedOne, for: [rule])
        preferencesVM.setFunctionKeyMode(rule, .functionKeys)
        preferencesVM.setHideIndicator(rule, true)
        preferencesVM.setForceEnglishPunctuation(rule, true)

        try checkReset(
            in: ApplicationDetail(selectedApp: .constant([rule])),
            keyboard: keyboard, fallback: "Use Global Setting".i18n(),
            disable: { self.preferencesVM.setDisabled(rule, true) },
            reset: { self.preferencesVM.resetAppRuleSettings(rule) }
        )
        XCTAssertTrue(rule.disabled)
        XCTAssertNil(preferencesVM.keyboardRestoreStrategy(for: rule))
    }

    func testBrowserDetailReflectsDisableAndResetWithoutReselecting() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let rule = makeRule(type: .urlRegex, value: "example.org")
        rule.inputSourceId = keyboard.persistentIdentifier
        rule.keyboardRestoreStrategyRaw = KeyboardRestoreStrategy.RestorePreviouslyUsedOne.rawValue
        rule.functionKeyMode = .functionKeys
        rule.forceEnglishPunctuation = true
        rule.friendlyName = "Documentation"
        try context.save()

        try checkReset(
            in: BrowserRuleDetailPane(selectedRules: .constant([rule])),
            keyboard: keyboard, fallback: "Default".i18n(),
            disable: { self.preferencesVM.setBrowserRuleDisabled(rule, true) },
            reset: { self.preferencesVM.resetBrowserRuleSettings(rule) }
        )
        XCTAssertTrue(rule.disabled)
        XCTAssertEqual(rule.displayTitle, "Documentation")
        XCTAssertEqual(rule.value, "example.org")
        XCTAssertFalse(rule.hasConfiguredAction)
    }

    func testTerminalDetailReflectsDisableAndResetWithoutReselecting() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        var rule = TerminalRule(
            program: "vim", inputSourceId: keyboard.persistentIdentifier,
            hideIndicator: true, forceEnglishPunctuation: true
        )
        rule.keyboardRestoreStrategy = .RestorePreviouslyUsedOne
        rule.functionKeyMode = .functionKeys
        try installTerminalRule(rule)

        try checkReset(
            in: TerminalRuleDetailPane(selectedRuleIds: .constant([rule.id])),
            keyboard: keyboard, fallback: "Default".i18n(),
            disable: {
                rule.disabled = true
                self.preferencesVM.saveTerminalRule(rule)
            },
            reset: { self.preferencesVM.resetTerminalRuleSettings(rule) }
        )
        let updated = try XCTUnwrap(preferencesVM.terminalRules.first)
        XCTAssertTrue(updated.disabled)
        XCTAssertEqual(updated.id, rule.id)
        XCTAssertEqual(updated.program, "vim")
    }

    private func controls(in view: NSView) -> [NSButton] {
        if let button = view as? NSButton { return [button] }
        return view.subviews.flatMap(controls)
    }

    private func checkReset(
        in detail: some View, keyboard: InputSource, fallback: String, disable: () -> Void, reset: () -> Void
    ) throws {
        let window = detailWindow(detail)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)

        func badgeImage() -> Data? {
            window.layoutIfNeeded()
            let top = content.isFlipped ? CGRectEdge.minYEdge : .maxYEdge
            let trailing = content.userInterfaceLayoutDirection == .rightToLeft ? CGRectEdge.minXEdge : .maxXEdge
            let header = content.bounds.divided(atDistance: 44, from: top).slice
            let band = header.divided(atDistance: 24, from: top).remainder
            let badge = band.divided(atDistance: band.width / 3, from: trailing).slice.integral
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: badge) else { return nil }
            content.cacheDisplay(in: badge, to: bitmap)
            return bitmap.representation(using: .png, properties: [:])
        }

        func displaysActions(_ active: Bool) -> Bool {
            let buttons = controls(in: content)
            let titles = buttons.compactMap { ($0 as? NSPopUpButton)?.titleOfSelectedItem }
            let expectedState: NSControl.StateValue = active ? .on : .off
            return titles.contains(active ? keyboard.name : PickerItem.empty.title)
                && titles.contains(active ? "Use Function Keys".i18n() : fallback)
                && titles.contains(active ? KeyboardRestoreStrategy.RestorePreviouslyUsedOne.name : fallback)
                && (active || titles.filter { $0 == fallback }.count == 2)
                && buttons.first { $0.title == "Hide Indicator".i18n() }?.state == expectedState
                && buttons.first { $0.title == "Force English Punctuation".i18n() }?.state == expectedState
        }

        ApplicationVMTerminalTests.waitUntil("Detail shows the rule actions", timeout: 2) { displaysActions(true) }
        let enabledHeader = try XCTUnwrap(badgeImage())
        disable()
        ApplicationVMTerminalTests.waitUntil("Detail shows the disabled badge", timeout: 2) {
            badgeImage().map { $0 != enabledHeader } == true
        }
        XCTAssertTrue(displaysActions(true))
        var published = 0
        let observation = preferencesVM.runtimeRuleChanges.sink { published += 1 }
        defer { observation.cancel() }
        reset()
        XCTAssertEqual(published, 1)
        ApplicationVMTerminalTests.waitUntil("Detail clears all rule actions", timeout: 2) { displaysActions(false) }

        let defaultKeyboard = keyboardPicker(in: content, containing: keyboard.name)
        let functionKeys = keyboardPicker(in: content, containing: "Use Function Keys".i18n())
        let restore = keyboardPicker(in: content, containing: KeyboardRestoreStrategy.RestorePreviouslyUsedOne.name)
        XCTAssertEqual(defaultKeyboard?.cell?.accessibilityLabel(), "Default Keyboard".i18n())
        XCTAssertEqual(functionKeys?.cell?.accessibilityLabel(), "Function Keys".i18n())
        XCTAssertEqual(restore?.cell?.accessibilityLabel(), "Keyboard Restore Strategy".i18n())
    }

    func testResettingUnchangedRulesKeepsRedo() throws {
        let vm = try XCTUnwrap(preferencesVM)
        let app = try XCTUnwrap(vm.addAppCustomization(.current))
        let browser = vm.addBrowserRule(
            type: .domain, value: "example.org", sample: "", inputSourceId: "",
            hideIndicator: false, keyboardRestoreStrategy: nil
        )
        vm.resetUndoHistory()
        vm.setHideIndicator(app, true)
        vm.undoManager.undo()
        try context.save()
        XCTAssertFalse(app.hideIndicator)
        XCTAssertTrue(vm.undoManager.canRedo)

        vm.resetAppRuleSettings(app)
        vm.resetBrowserRuleSettings(browser)
        vm.setForceKeyboard(app, PickerItem.empty.id)
        vm.setKeyboardRestoreStrategy(nil, for: [app])
        vm.setFunctionKeyMode(app, nil)
        vm.setBrowserRuleFunctionKeyMode(browser, nil)

        XCTAssertFalse(vm.undoManager.canUndo)
        guard vm.undoManager.canRedo else { return XCTFail("Repeating default settings erased Redo") }
        vm.undoManager.redo()
        XCTAssertTrue(app.hideIndicator)
    }

    func testReselectingTheCurrentAppAndHostKeyboardKeepsRedo() throws {
        let vm = try XCTUnwrap(preferencesVM)
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let url = URL(string: "https://example.org")!
        chooseForApp(keyboard)
        choose(keyboard, for: url)
        let app = try XCTUnwrap(vm.getAppCustomization(app: .current))
        let browser = try XCTUnwrap(vm.getBrowserRule(url: url))
        vm.resetUndoHistory()
        vm.setBrowserRuleDisabled(browser, true)
        vm.undoManager.undo()
        try context.save()
        XCTAssertFalse(browser.disabled)
        XCTAssertTrue(vm.undoManager.canRedo)

        vm.setForceKeyboard(app, keyboard.persistentIdentifier)
        vm.updateBrowserRule(
            browser, type: .domain, value: "example.org", sample: url.absoluteString,
            inputSourceId: keyboard.persistentIdentifier, hideIndicator: false, keyboardRestoreStrategy: nil
        )
        chooseForApp(keyboard)
        choose(keyboard, for: url)

        XCTAssertFalse(vm.undoManager.canUndo)
        guard vm.undoManager.canRedo else { return XCTFail("Reselecting the same keyboard erased Redo") }
        vm.undoManager.redo()
        XCTAssertTrue(browser.disabled)
    }

    private func chooseForApp(_ keyboard: InputSource?) {
        let item = AppRuleMenuItem(
            app: .current, preferencesVM: preferencesVM,
            inputSourceVM: MenuInputSourceVM(preferencesVM: preferencesVM), inputSource: keyboard
        )
        item.forceKeyboard(item)
    }

    private func detailWindow(_ detail: some View, width: CGFloat = 470) -> NSWindow {
        let view = detail
            .environmentObject(preferencesVM!)
            .environmentObject(preferencesVM.permissionsVM)
            .environmentObject(RulesSelectionState())
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.setContentSize(NSSize(width: width, height: 800))
        window.layoutIfNeeded()
        return window
    }

    private func keyboardPicker(in view: NSView, containing title: String) -> NSPopUpButton? {
        if let button = view as? NSPopUpButton, button.itemTitles.contains(title) {
            return button
        }
        return view.subviews.lazy.compactMap { self.keyboardPicker(in: $0, containing: title) }.first
    }

    private func assertKeyboardChange(
        in detail: some View, from initial: InputSource?, to updated: InputSource?, change: () -> Void
    ) throws {
        let window = detailWindow(detail)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)

        let keyboard = try XCTUnwrap(initial ?? updated)
        func checkTitle(_ title: String) {
            ApplicationVMTerminalTests.waitUntil("The keyboard picker shows \(title)", timeout: 2) {
                keyboardPicker(in: content, containing: keyboard.name)?.titleOfSelectedItem == title
            }
        }

        checkTitle(initial?.name ?? PickerItem.empty.title)
        change()
        checkTitle(updated?.name ?? PickerItem.empty.title)
    }

    func testEarlierURLRuleKeepsPriorityUntilMenuAssignsHostKeyboard() throws {
        let url = URL(string: "https://docs.example.org/fr")!
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let regex = makeRule(type: .urlRegex, value: #"docs\.example\.org/fr"#)
        regex.inputSourceId = keyboard.persistentIdentifier
        try context.save()
        let exact = makeRule(type: .domain, value: "docs.example.org", hideIndicator: false)
        exact.inputSourceId = keyboard.persistentIdentifier
        try context.save()

        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === regex)
        XCTAssertEqual(preferencesVM.browserHostKeyboard(for: url, in: [keyboard]), keyboard)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: URL(string: "https://docs.example.org/en")!) === exact)
        choose(keyboard, for: url)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === exact)
        choose(nil, for: url)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === regex)
        XCTAssertTrue(regex.hideIndicator)
        XCTAssertEqual(regex.forcedKeyboard, keyboard)
    }

    func testNoHostOverrideClearsAllEnabledExactKeyboardsInOneUndo() throws {
        let url = URL(string: "https://docs.example.org/page")!
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let first = makeRule(type: .domain, value: "docs.example.org")
        let second = makeRule(type: .domain, value: "DOCS.example.org.", hideIndicator: false)
        second.forceEnglishPunctuation = true
        let disabled = makeRule(type: .domain, value: "docs.example.org", disabled: true)
        let suffix = makeRule(type: .domainSuffix, value: "example.org")
        let regex = makeRule(type: .urlRegex, value: "example.org/page")
        let sibling = makeRule(type: .domain, value: "work.example.org")
        for rule in [first, second, disabled, suffix, regex, sibling] {
            rule.inputSourceId = keyboard.persistentIdentifier
        }
        try context.save()
        preferencesVM.resetUndoHistory()
        var changes = 0
        let observation = preferencesVM.runtimeRuleChanges.sink { changes += 1 }
        defer { observation.cancel() }

        choose(nil, for: url)

        XCTAssertNil(first.inputSourceId)
        XCTAssertNil(second.inputSourceId)
        XCTAssertNil(preferencesVM.browserHostKeyboard(for: url, in: [keyboard]))
        XCTAssertTrue(first.hideIndicator)
        XCTAssertTrue(second.forceEnglishPunctuation)
        XCTAssertTrue(disabled.disabled)
        for rule in [disabled, suffix, regex, sibling] {
            XCTAssertEqual(rule.forcedKeyboard, keyboard)
        }
        XCTAssertEqual(changes, 1)
        preferencesVM.undoManager.undo()
        XCTAssertEqual(first.forcedKeyboard, keyboard)
        XCTAssertEqual(second.forcedKeyboard, keyboard)
    }

    func testMenuChoiceSurvivesBackupAndStaysWithTheOriginalHost() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let url = URL(string: "https://docs.example.org")!
        let suffix = makeRule(type: .domainSuffix, value: "example.org")
        suffix.createdAt = Date(timeIntervalSinceReferenceDate: 800_000_000.125)
        try context.save()
        choose(keyboard, for: url)
        let host = try XCTUnwrap(preferencesVM.getBrowserRule(url: url))
        host.createdAt = Date(timeIntervalSinceReferenceDate: 800_000_000.875)
        try context.save()

        let backup = try PreferencesVM.decodeSettingsBackup(from: preferencesVM.exportSettingsBackupData())
        let restored = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        backup.browserRules.forEach { $0.insert(in: restored.container.viewContext) }
        try restored.container.viewContext.save()
        let exact = try XCTUnwrap(restored.getBrowserRule(url: url))
        XCTAssertEqual(exact.type, .domain)
        XCTAssertEqual(exact.forcedKeyboard, keyboard)
        XCTAssertEqual(exact.createdAt, host.createdAt)
        restored.updateBrowserRule(
            exact, type: .domain, value: "work.example.org", sample: url.absoluteString,
            inputSourceId: keyboard.persistentIdentifier, hideIndicator: false, keyboardRestoreStrategy: nil
        )
        let renamed = URL(string: "https://work.example.org")!
        let fallback = try XCTUnwrap(restored.getBrowserRule(url: renamed))
        XCTAssertEqual(fallback.type, .domainSuffix)
        XCTAssertEqual(fallback.createdAt, suffix.createdAt)
        XCTAssertEqual(exact.forcedKeyboard, keyboard)
    }

    func testMenuReplacesUnavailableOverrideWithoutChangingADuplicate() throws {
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let url = URL(string: "https://docs.example.org")!
        choose(keyboard, for: url)
        let original = try XCTUnwrap(preferencesVM.getBrowserRule(url: url))
        original.inputSourceId = "uninstalled"
        let duplicate = makeRule(type: .domain, value: "docs.example.org")
        duplicate.inputSourceId = keyboard.persistentIdentifier
        try context.save()

        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === duplicate)
        choose(keyboard, for: url)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === original)
        XCTAssertEqual(original.forcedKeyboard, keyboard)
        XCTAssertEqual(duplicate.forcedKeyboard, keyboard)
        XCTAssertTrue(duplicate.hideIndicator)
    }

    func testMenuReusesClearedExactRule() throws {
        let url = URL(string: "https://docs.example.org")!
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        choose(keyboard, for: url)
        let original = try XCTUnwrap(preferencesVM.getBrowserRule(url: url))
        choose(nil, for: url)
        XCTAssertNil(preferencesVM.getBrowserRule(url: url))
        choose(keyboard, for: url)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === original)
        XCTAssertEqual(try context.count(for: BrowserRule.fetchRequest()), 1)
    }

    func testMenuReenablesExistingHostOnlyWhenAssigningAKeyboard() throws {
        let url = URL(string: "https://docs.example.org/page")!
        let rule = makeRule(type: .domain, value: "docs.example.org", disabled: true)
        try context.save()
        choose(nil, for: url)
        XCTAssertTrue(rule.disabled)
        choose(try XCTUnwrap(InputSource.sources.first), for: url)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === rule)
        XCTAssertTrue(rule.hideIndicator)
        XCTAssertEqual(try context.count(for: BrowserRule.fetchRequest()), 1)
    }

    func testMenuOverridesBroaderRulesOnlyForTheSelectedHost() throws {
        let url = URL(string: "https://docs.example.org/page")!
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let suffix = makeRule(type: .domainSuffix, value: "example.org")
        let regex = makeRule(type: .urlRegex, value: "example.org/page")
        let exact = makeRule(type: .domain, value: "DOCS.example.org.", hideIndicator: false)
        try context.save()

        choose(keyboard, for: url)

        XCTAssertEqual(exact.forcedKeyboard, keyboard)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === exact)
        let sibling = URL(string: "https://work.example.org/page")!
        XCTAssertTrue(suffix.validate(url: sibling))
        XCTAssertTrue(regex.validate(url: sibling))
        XCTAssertEqual(try context.count(for: BrowserRule.fetchRequest()), 3)
    }

    func testNoHostOverrideExplainsThatBroaderRulesStillApply() throws {
        let url = URL(string: "https://docs.example.org/page")!
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let suffix = makeRule(type: .domainSuffix, value: "example.org", hideIndicator: false)
        suffix.inputSourceId = keyboard.persistentIdentifier
        try context.save()
        choose(keyboard, for: url)

        let clear = BrowserRuleMenuItem(
            app: .current, url: url, preferencesVM: preferencesVM,
            inputSourceVM: MenuInputSourceVM(preferencesVM: preferencesVM), inputSource: nil
        )
        XCTAssertEqual(clear.title, "No Host Override".i18n())
        XCTAssertEqual(clear.toolTip, "No Host Override Tooltip".i18n())
        clear.forceKeyboard(clear)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === suffix)
        XCTAssertEqual(suffix.forcedKeyboard, keyboard)
    }

    func testMenuCreatesHostOverrideWhenOnlyRegexMatches() throws {
        let url = URL(string: "https://docs.example.org/page")!
        let regex = makeRule(type: .urlRegex, value: "example.org/page")
        try context.save()
        choose(try XCTUnwrap(InputSource.sources.first), for: url)
        XCTAssertEqual(preferencesVM.getBrowserRule(url: url)?.type, .domain)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: URL(string: "https://work.example.org/page")!) === regex)
        choose(nil, for: url)
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === regex)
    }

    func testBackupRestoresURLRegexDisplayName() throws {
        let rule = makeRule(type: .urlRegex, value: #"example\.org/page"#)
        rule.friendlyName = "Example"
        try context.save()
        let backup = try PreferencesVM.decodeSettingsBackup(from: preferencesVM.exportSettingsBackupData())
        let restored = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let restoredContext = restored.container.viewContext
        backup.browserRules.forEach { $0.insert(in: restoredContext) }
        try restoredContext.save()
        let replacement = try XCTUnwrap(restoredContext.fetch(BrowserRule.fetchRequest()).first)
        XCTAssertEqual(replacement.displayTitle, "Example")
    }

    private func makeRulesWindow() throws -> PreferencesWindowController {
        try restoreDefaultsAfterTest([
            "shortcutOwnerIDs", "PreferencesRulesListWidth", "NSWindow Frame \(PreferencesWindowController.frameAutosaveName)",
        ])
        addTeardownBlock { KeyboardShortcuts.removeAllHandlers() }

        let application = ApplicationVM(preferencesVM: preferencesVM, environment: .init(
            frontmostApplication: { nil }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) }, terminalPanelFocus: .live
        ))
        let inputSource = MenuInputSourceVM(preferencesVM: preferencesVM)
        let indicator = IndicatorVM(
            permissionsVM: preferencesVM.permissionsVM, preferencesVM: preferencesVM,
            applicationVM: application, inputSourceVM: inputSource
        )
        let navigation = NavigationVM()
        navigation.selection = .appRules
        return PreferencesWindowController(
            navigationVM: navigation, permissionsVM: preferencesVM.permissionsVM,
            preferencesVM: preferencesVM, indicatorVM: indicator, feedbackVM: FeedbackVM(), inputSourceVM: inputSource
        )
    }

    func testFindImmediatelyAfterSelectingBrowserRulesFocusesItsSearchField() throws {
        let controller = try makeRulesWindow()
        controller.navigationVM.selection = .browserRules
        controller.focusRulesSearch(nil)

        ApplicationVMTerminalTests.waitUntil("Find focuses the new rule search field", timeout: 2) {
            controller.rulesSearchToolbarItem?.searchField.currentEditor() is NSTextView
        }

        let editor = try XCTUnwrap(controller.rulesSearchToolbarItem?.searchField.currentEditor() as? NSTextView)
        editor.insertText("Docs", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(controller.rulesSelection.browserSearchQuery, "Docs")
    }

    func testBrowserMatchUndoKeepsRedoAfterLeavingField() throws {
        let rule = makeRule(type: .domain, value: "example.org")
        try context.save()
        let controller = try makeRulesWindow()
        controller.navigationVM.selection = .browserRules
        try checkRuleTextUndo(in: controller, replacing: "example.org", with: "example.net") { rule.value }
    }

    func testTerminalProgramUndoKeepsRedoAfterLeavingField() throws {
        try installTerminalRule(TerminalRule(program: "vim", hideIndicator: true))
        let controller = try makeRulesWindow()
        controller.navigationVM.selection = .terminalRules
        try checkRuleTextUndo(in: controller, replacing: "vim", with: "nvim") {
            preferencesVM.terminalRules.first?.program
        }
    }

    func testUndoRestoresWhitespaceRemovedFromImportedProgram() throws {
        try installTerminalRule(TerminalRule(program: " nvim ", hideIndicator: true))
        let controller = try makeRulesWindow()
        controller.navigationVM.selection = .terminalRules
        try checkRuleTextUndo(in: controller, replacing: " nvim ", with: "nvim") {
            preferencesVM.terminalRules.first?.program
        }
    }

    private func checkRuleTextUndo(
        in controller: PreferencesWindowController, replacing original: String, with replacement: String,
        storedValue: () -> String?
    ) throws {
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(window.contentView)
        ApplicationVMTerminalTests.waitUntil("The rule text appears", timeout: 2) {
            textField(in: content, showing: original) != nil
        }
        let field = try XCTUnwrap(textField(in: content, showing: original))
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let commands = AppMenu(title: "").items.compactMap(\.submenu).flatMap(\.items).filter { $0.keyEquivalent == "z" }
        let undo = try XCTUnwrap(commands.first { $0.keyEquivalentModifierMask == .command })
        let redo = try XCTUnwrap(commands.first { $0.keyEquivalentModifierMask == [.command, .shift] })

        preferencesVM.resetUndoHistory()
        editor.insertText(replacement, replacementRange: NSRange(location: 0, length: original.utf16.count))
        XCTAssertEqual(storedValue(), replacement)
        XCTAssertTrue(editor.tryToPerform(try XCTUnwrap(undo.action), with: undo))
        ApplicationVMTerminalTests.waitUntil("Undo restores the field", timeout: 2) {
            field.stringValue == original
        }
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(storedValue(), original)
        XCTAssertFalse(preferencesVM.undoManager.canUndo)
        XCTAssertTrue(preferencesVM.undoManager.canRedo)
        XCTAssertTrue(window.tryToPerform(try XCTUnwrap(redo.action), with: redo))
        ApplicationVMTerminalTests.waitUntil("Redo restores the field", timeout: 2) {
            field.stringValue == replacement
        }
        XCTAssertEqual(storedValue(), replacement)
    }

    func testClearingUnfocusedRuleSearchRemovesOnlyTheCurrentFilter() throws {
        let controller = try makeRulesWindow()
        let navigation = controller.navigationVM
        let selection = controller.rulesSelection
        selection.appSearchQuery = "Restored"
        selection.browserSearchQuery = "Docs"
        selection.terminalSearchQuery = "vim"
        let toolbar = try XCTUnwrap(controller.window?.toolbar)
        let item = try XCTUnwrap(controller.toolbar(
            toolbar, itemForItemIdentifier: .rulesSearch, willBeInsertedIntoToolbar: true
        ) as? NSSearchToolbarItem)
        let field = item.searchField
        let clear = try XCTUnwrap((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 28), styleMask: .titled, backing: .buffered, defer: true
        )
        window.contentView = field
        XCTAssertEqual(field.stringValue, "Restored")
        clear.performClick(field)
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(selection.appSearchQuery, "")

        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("Abc", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(selection.appSearchQuery, "Abc")
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(selection.appSearchQuery, "Abc")
        clear.performClick(field)
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(selection.appSearchQuery, "")

        XCTAssertTrue(window.makeFirstResponder(field))
        navigation.selection = .browserRules
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(selection.browserSearchQuery, "Docs")
        XCTAssertEqual(selection.terminalSearchQuery, "vim")
    }

    func testFilteredRulesStaySelectedWhileEditingUntilTheSearchChanges() throws {
        let selection = RulesSelectionState()
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        let app = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/Applications/Editor.app"), bundleId: "org.example.Editor")
        preferencesVM.setForceKeyboard(app, keyboard.persistentIdentifier)
        let browser = makeRule(type: .urlRegex, value: "example.org")
        preferencesVM.setBrowserRuleFriendlyName(browser, "Documentation")
        var terminal = TerminalRule(program: "vim", hideIndicator: true)
        try installTerminalRule(terminal)
        selection.appSearchQuery = keyboard.name
        selection.browserSearchQuery = "Documentation"
        selection.terminalSearchQuery = "vim"

        let lists = HStack {
            AppRulesListColumn()
            BrowserRulesListColumn()
            TerminalRulesListColumn()
        }
        .environmentObject(preferencesVM!)
        .environmentObject(preferencesVM.permissionsVM)
        .environmentObject(selection)
        .environmentObject(RulesLayoutState())
        .environment(\.managedObjectContext, context)
        let window = NSWindow(contentViewController: NSHostingController(rootView: lists))
        window.setContentSize(NSSize(width: 960, height: 600))
        defer { window.orderOut(nil) }

        func checkSelection(_ selected: Bool, line: UInt = #line) {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertEqual(selection.selectedApps, selected ? [app] : [], line: line)
            XCTAssertEqual(selection.selectedBrowserRules, selected ? [browser] : [], line: line)
            XCTAssertEqual(selection.selectedTerminalRuleIds, selected ? [terminal.id] : [], line: line)
        }

        checkSelection(true)
        preferencesVM.setForceKeyboard(app, nil)
        preferencesVM.setBrowserRuleFriendlyName(browser, "R")
        terminal.program = "n"
        preferencesVM.saveTerminalRule(terminal)
        checkSelection(true)

        selection.appSearchQuery = "unrelated"
        selection.browserSearchQuery = "unrelated"
        selection.terminalSearchQuery = "unrelated"
        checkSelection(false)
    }

    func testRuleListsReconcileReplacedThenDeletedSelections() throws {
        let selection = RulesSelectionState()
        let app = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/Applications/Safari.app"), bundleId: "com.apple.Safari")
        let rule = makeRule(type: .domain, value: "docs.example.org")
        try context.save()
        selection.selectedApps = [app]
        selection.selectedBrowserRules = [rule]

        let savedApp = SettingsBackupAppRule(app)
        let savedRule = SettingsBackupBrowserRule(rule)
        context.delete(app)
        context.delete(rule)
        savedApp.insert(in: context)
        savedRule.insert(in: context)
        try context.save()

        let lists = HStack {
            AppRulesListColumn()
            BrowserRulesListColumn()
        }
        .environmentObject(preferencesVM!)
        .environmentObject(preferencesVM.permissionsVM)
        .environmentObject(selection)
        .environmentObject(RulesLayoutState())
        .environment(\.managedObjectContext, context)
        let window = NSWindow(contentViewController: NSHostingController(rootView: lists))
        window.setContentSize(NSSize(width: 640, height: 600))
        defer { window.orderOut(nil) }
        func waitForCurrentSelection() throws {
            let apps = Set(try context.fetch(AppRule.fetchRequest()))
            let rules = Set(try context.fetch(BrowserRule.fetchRequest()))
            let ready = expectation(description: "Selection reflects the replacement records")
            let subscription = selection.$selectedApps.combineLatest(selection.$selectedBrowserRules)
                .first { $0 == apps && $1 == rules }
                .sink { _ in ready.fulfill() }
            defer { subscription.cancel() }
            window.layoutIfNeeded()
            wait(for: [ready], timeout: 2)
        }
        try waitForCurrentSelection()

        try context.fetch(AppRule.fetchRequest()).forEach(context.delete)
        try context.fetch(BrowserRule.fetchRequest()).forEach(context.delete)
        try context.save()
        try waitForCurrentSelection()
    }

    private func choose(_ keyboard: InputSource?, for url: URL) {
        let item = BrowserRuleMenuItem(
            app: .current, url: url, preferencesVM: preferencesVM,
            inputSourceVM: MenuInputSourceVM(preferencesVM: preferencesVM), inputSource: keyboard
        )
        item.forceKeyboard(item)
    }

    private func makeRule(
        type: BrowserRuleType,
        value: String,
        disabled: Bool = false,
        hideIndicator: Bool = true
    ) -> BrowserRule {
        let rule = NSEntityDescription.insertNewObject(
            forEntityName: "BrowserRule",
            into: context
        ) as! BrowserRule
        rule.createdAt = Date()
        rule.type = type
        rule.value = value
        rule.disabled = disabled
        rule.hideIndicator = hideIndicator
        return rule
    }
}
