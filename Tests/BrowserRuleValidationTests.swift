import SwiftUI
import XCTest
@testable import Input_Source_Pro

final class BrowserRuleValidationTests: XCTestCase {
    func testDomainSuffixMatchesExactDomain() {
        XCTAssertTrue(BrowserRule.validate(
            type: .domainSuffix,
            url: URL(string: "https://example.com/settings")!,
            value: "example.com"
        ))
    }

    func testDomainSuffixMatchesSubdomain() {
        XCTAssertTrue(BrowserRule.validate(
            type: .domainSuffix,
            url: URL(string: "https://mail.example.com/inbox")!,
            value: "example.com"
        ))
    }

    func testDomainSuffixRequiresLabelBoundary() {
        XCTAssertFalse(BrowserRule.validate(
            type: .domainSuffix,
            url: URL(string: "https://notexample.com")!,
            value: "example.com"
        ))
    }

    func testDomainSuffixTreatsDotsAsLiteralCharacters() {
        XCTAssertFalse(BrowserRule.validate(
            type: .domainSuffix,
            url: URL(string: "https://exampleXcom")!,
            value: "example.com"
        ))
    }

    func testDomainSuffixNormalizesCaseWhitespaceAndTrailingDots() {
        XCTAssertTrue(BrowserRule.validate(
            type: .domainSuffix,
            url: URL(string: "https://Sub.Example.COM./")!,
            value: "  EXAMPLE.com. "
        ))
    }

    func testDomainMatchesOnlyExactHost() {
        XCTAssertTrue(BrowserRule.validate(
            type: .domain,
            url: URL(string: "https://Example.com")!,
            value: "example.com"
        ))
        XCTAssertFalse(BrowserRule.validate(
            type: .domain,
            url: URL(string: "https://sub.example.com")!,
            value: "example.com"
        ))
    }

    func testURLRegexStillMatchesFullURL() {
        XCTAssertTrue(BrowserRule.validate(
            type: .urlRegex,
            url: URL(string: "https://example.com/projects/123")!,
            value: #"example\.com/projects/\d+"#
        ))
    }
}

@MainActor
final class BrowserRuleEditViewTests: XCTestCase {
    func testSavingKeepsAnInputSourceThatIsDisabledInTheSystem() throws {
        let disabled = "com.example.disabled-input-source"
        XCTAssertNil(InputSource.resolvePersistedIdentifier(disabled))

        try withEditor(inputSourceId: disabled) { rule, popUps, save in
            XCTAssertTrue(popUps.contains { $0.titleOfSelectedItem == disabled })
            try save()
            XCTAssertEqual(rule.inputSourceId, disabled)
        }
    }

    func testDisabledInputSourceCanStillBeCleared() throws {
        let disabled = "com.example.disabled-input-source"

        try withEditor(inputSourceId: disabled) { rule, popUps, save in
            let picker = try XCTUnwrap(popUps.first { $0.itemTitles.contains(disabled) })
            picker.selectItem(at: 0)
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            flushUI()
            try save()
            XCTAssertEqual(rule.inputSourceId, "")
        }
    }

    func testEnabledInputSourceIsListedOnce() throws {
        let source = InputSource.getCurrentInputSource()
        let id = source.persistentIdentifier

        try withEditor(inputSourceId: id) { rule, popUps, save in
            let picker = try XCTUnwrap(popUps.first { $0.titleOfSelectedItem == source.name })
            XCTAssertEqual(picker.itemArray.filter { $0.toolTip == id }.count, 1)
            try save()
            XCTAssertEqual(rule.inputSourceId, id)
        }
    }

    private func withEditor(
        inputSourceId: String,
        _ body: (BrowserRule, [NSPopUpButton], () throws -> Void) throws -> Void
    ) throws {
        let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let rule = BrowserRule(context: preferencesVM.container.viewContext)
        rule.createdAt = Date()
        rule.type = .domain
        rule.value = "example.com"
        rule.inputSourceId = inputSourceId

        var isPresented = true
        let binding = Binding(get: { isPresented }, set: { isPresented = $0 })
        let host = NSHostingView(
            rootView: BrowserRuleEditView(isPresented: binding, rule: rule).environmentObject(preferencesVM)
        )
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 480, height: 500),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        flushUI()

        try body(rule, descendants(of: host).compactMap { $0 as? NSPopUpButton }) {
            // SwiftUI buttons are not NSButtons; press Return for the default action, Save.
            let returnKey = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            ))
            XCTAssertTrue(window.performKeyEquivalent(with: returnKey))
            flushUI()
            XCTAssertFalse(isPresented, "Save did not run")
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func flushUI() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
}
