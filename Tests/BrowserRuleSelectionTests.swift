import CoreData
import XCTest
@testable import Input_Source_Pro

@MainActor
final class BrowserRuleSelectionTests: XCTestCase {
    private var context: NSManagedObjectContext!

    override func setUpWithError() throws {
        try super.setUpWithError()
        context = try Self.makeManagedObjectContext()
    }

    override func tearDownWithError() throws {
        context = nil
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

    private static func makeManagedObjectContext() throws -> NSManagedObjectContext {
        let bundles = [Bundle.main, Bundle(for: BrowserRule.self)]
        let modelURL = bundles.lazy.compactMap {
            $0.url(forResource: "Main", withExtension: "momd")
        }.first

        guard let modelURL,
              let model = NSManagedObjectModel(contentsOf: modelURL)
        else {
            throw XCTSkip("Unable to load Main Core Data model")
        }

        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }
}
