import CoreData
import XCTest
@testable import Input_Source_Pro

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

    private func makeRule(
        type: BrowserRuleType,
        value: String,
        disabled: Bool = false
    ) -> BrowserRule {
        let rule = NSEntityDescription.insertNewObject(
            forEntityName: "BrowserRule",
            into: context
        ) as! BrowserRule
        rule.createdAt = Date()
        rule.type = type
        rule.value = value
        rule.disabled = disabled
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

@MainActor
final class BrowserRuleMenuItemTests: XCTestCase {
    private let url = URL(string: "https://docs.google.com/document")!
    private let otherURL = URL(string: "https://mail.google.com/")!

    func testMenuAddsAWebsiteRuleAndKeepsTheBroaderOne() throws {
        for (type, value) in [(BrowserRuleType.domainSuffix, "google.com"), (.urlRegex, #"google\.com"#)] {
            let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
            let broad = try addRule(preferencesVM, type, value, at: 100)
            broad.hideIndicator = true
            broad.keyboardRestoreStrategyRaw = KeyboardRestoreStrategy.UseDefaultKeyboardInstead.rawValue

            chooseDefaultKeyboard(preferencesVM)

            XCTAssertEqual(broad.type, type)
            XCTAssertEqual(broad.value, value)
            XCTAssertEqual(broad.inputSourceId, "saved")
            XCTAssertTrue(preferencesVM.getBrowserRule(url: otherURL) === broad)

            let own = try XCTUnwrap(preferencesVM.getBrowserRule(url: url))
            XCTAssertEqual(own.type, .domain)
            XCTAssertEqual(own.value, "docs.google.com")
            XCTAssertEqual(own.inputSourceId, "")
            XCTAssertTrue(own.hideIndicator)
            XCTAssertEqual(own.createdAt, Date(timeIntervalSinceReferenceDate: 99))
            XCTAssertEqual(own.keyboardRestoreStrategy, .UseDefaultKeyboardInstead)
        }
    }

    func testMenuUpdatesTheWebsitesOwnRuleInPlace() throws {
        let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let own = try addRule(preferencesVM, .domain, "docs.google.com", at: 100)

        chooseDefaultKeyboard(preferencesVM)

        XCTAssertEqual(try rules(preferencesVM), [own])
        XCTAssertEqual(own.inputSourceId, "")
        XCTAssertEqual(own.createdAt, Date(timeIntervalSinceReferenceDate: 100))
    }

    func testMenuMovesAnOverriddenWebsiteRuleAheadOfTheBroaderOne() throws {
        let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let earlier = try addRule(preferencesVM, .urlRegex, "/inbox$", at: 50)
        let broad = try addRule(preferencesVM, .domainSuffix, "google.com", at: 100)
        let own = try addRule(preferencesVM, .domain, "docs.google.com", at: 200)

        chooseDefaultKeyboard(preferencesVM)

        XCTAssertEqual(try rules(preferencesVM), [earlier, own, broad])
        XCTAssertEqual(broad.inputSourceId, "saved")
        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === own)
        XCTAssertEqual(own.inputSourceId, "")
    }

    func testMenuRuleWinsOverAnImportedRuleWithoutACreationDate() throws {
        let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let context = preferencesVM.container.viewContext
        let imported = #"{"typeValue": \#(BrowserRuleType.domainSuffix.rawValue), "value": "google.com"}"#
        try JSONDecoder().decode(SettingsBackupBrowserRule.self, from: Data(imported.utf8)).insert(in: context)
        try context.save()

        chooseDefaultKeyboard(preferencesVM)

        XCTAssertEqual(try rules(preferencesVM).map(\.value), ["docs.google.com", "google.com"])
        XCTAssertEqual(preferencesVM.getBrowserRule(url: url)?.type, .domain)
        XCTAssertEqual(preferencesVM.getBrowserRule(url: otherURL)?.type, .domainSuffix)
    }

    func testEarliestCreatedRuleWinsRegardlessOfInsertionOrder() throws {
        let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        for time in 101...110 {
            _ = try addRule(preferencesVM, .domainSuffix, "google.com", at: TimeInterval(time))
        }
        let earliest = try addRule(preferencesVM, .domain, "docs.google.com", at: 100)
        for time in 111...120 {
            _ = try addRule(preferencesVM, .domainSuffix, "google.com", at: TimeInterval(time))
        }

        XCTAssertTrue(preferencesVM.getBrowserRule(url: url) === earliest)
    }

    /// Picks the menu's empty item, which changes the rule without switching the real input source.
    private func chooseDefaultKeyboard(_ preferencesVM: PreferencesVM) {
        BrowserRuleMenuItem(
            app: .current,
            url: url,
            preferencesVM: preferencesVM,
            inputSourceVM: InputSourceVM(preferencesVM: preferencesVM),
            inputSource: nil
        ).forceKeyboard(self)
    }

    private func addRule(
        _ preferencesVM: PreferencesVM,
        _ type: BrowserRuleType,
        _ value: String,
        at time: TimeInterval
    ) throws -> BrowserRule {
        let rule = BrowserRule(context: preferencesVM.container.viewContext)
        rule.createdAt = Date(timeIntervalSinceReferenceDate: time)
        rule.type = type
        rule.value = value
        rule.inputSourceId = "saved"
        try preferencesVM.container.viewContext.save()
        return rule
    }

    private func rules(_ preferencesVM: PreferencesVM) throws -> [BrowserRule] {
        let request = BrowserRule.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        return try preferencesVM.container.viewContext.fetch(request)
    }
}
