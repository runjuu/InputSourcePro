import CoreData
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
        preferencesVM = try Self.makePreferencesVM()
    }

    private static func makePreferencesVM() throws -> PreferencesVM {
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        try container.persistentStoreCoordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        return PreferencesVM(permissionsVM: PermissionsVM(), container: container)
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
        let restored = try Self.makePreferencesVM()
        let restoredContext = restored.container.viewContext
        backup.browserRules.forEach { $0.insert(in: restoredContext) }
        try restoredContext.save()
        let replacement = try XCTUnwrap(restoredContext.fetch(BrowserRule.fetchRequest()).first)
        XCTAssertEqual(replacement.displayTitle, "Example")
    }

    func testRuleListsReconcileReplacedThenDeletedSelections() throws {
        let selection = RulesSelectionState()
        let app = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/Applications/Safari.app"), bundleId: "com.apple.Safari")
        let rule = makeRule(type: .domain, value: "docs.example.org")
        try context.save()
        selection.selectedApps = [app]
        selection.selectedBrowserRules = [rule]

        let backup = try PreferencesVM.decodeSettingsBackup(from: preferencesVM.exportSettingsBackupData())
        context.delete(app)
        context.delete(rule)
        backup.appRules.forEach { $0.insert(in: context) }
        backup.browserRules.forEach { $0.insert(in: context) }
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
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(selection.selectedApps, Set(try context.fetch(AppRule.fetchRequest())))
        XCTAssertEqual(selection.selectedBrowserRules, Set(try context.fetch(BrowserRule.fetchRequest())))

        try context.fetch(AppRule.fetchRequest()).forEach(context.delete)
        try context.fetch(BrowserRule.fetchRequest()).forEach(context.delete)
        try context.save()
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(selection.selectedApps.isEmpty)
        XCTAssertTrue(selection.selectedBrowserRules.isEmpty)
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
