import Combine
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
}
