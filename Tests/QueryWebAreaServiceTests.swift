import ApplicationServices
import AXSwift
import XCTest
@testable import Input_Source_Pro

final class QueryWebAreaServiceTests: XCTestCase {
    private let pageURL = URL(string: "https://example.com/page")!

    func testSkipsPersistentNewTabFooterWithoutWindowDocument() throws {
        let footer = element("chrome://newtab-footer/")
        let page = element(pageURL.absoluteString)

        XCTAssertTrue(try query([footer, page]).perform() === page)
    }

    func testPrefersWindowDocumentOverEarlierSidebarWebArea() throws {
        let sidebar = element("https://sidebar.example/")
        let page = element(pageURL.absoluteString)

        XCTAssertTrue(try query([sidebar, page]).perform(documentURL: pageURL) === page)
    }

    func testKeepsFirstEligibleWebAreaWhenDocumentDoesNotMatch() throws {
        let first = element(pageURL.absoluteString)
        let second = element("https://other.example/")

        XCTAssertTrue(try query([first, second]).perform(
            documentURL: URL(string: "https://stale.example/")!
        ) === first)
    }

    func testKeepsFirstEligibleWebAreaWithoutWindowDocument() throws {
        let first = element(pageURL.absoluteString)
        let second = element("https://other.example/")

        XCTAssertTrue(try query([first, second]).perform() === first)
    }

    func testDocumentCannotSelectFooterOrExtensionWebArea() throws {
        for address in ["chrome://newtab-footer/", "chrome-extension://extension/popup.html"] {
            let excluded = element(address)
            let page = element(pageURL.absoluteString)

            XCTAssertTrue(try query([excluded, page]).perform(
                documentURL: excluded.url
            ) === page, address)
        }
    }

    func testPreservesRealNewTabAndOtherInternalPages() throws {
        for address in ["chrome://newtab/", "chrome://new-tab-page/", "chrome://settings/"] {
            let page = element(address)
            let footer = element("chrome://newtab-footer/")

            XCTAssertTrue(try query([footer, page]).perform() === page, address)
            // AXDocument and AXURL can expose different aliases for the NTP.
            XCTAssertTrue(try query([footer, page]).perform(
                documentURL: URL(string: "chrome://newtab/")!
            ) === page, address)
        }
    }

    func testFooterExclusionDoesNotMatchOtherSchemesOrHosts() throws {
        for address in ["https://newtab-footer/", "chrome://newtab-footer.example/", "ego://newtab-footer.example/"] {
            let page = element(address)
            XCTAssertTrue(try query([page]).perform() === page, address)
        }
    }

    func testSkipsPersistentNewTabFooterForEgoAndEdgeSchemes() throws {
        for address in ["ego://newtab-footer/", "edge://newtab-footer/", "EGO://NewTab-Footer/"] {
            let footer = element(address)
            let page = element(pageURL.absoluteString)

            XCTAssertTrue(try query([footer, page]).perform() === page, address)
            XCTAssertTrue(try query([footer, page]).perform(documentURL: footer.url) === page, address)
        }

        for address in ["ego://newtab/", "ego://new-tab-page/", "ego://settings/"] {
            let page = element(address)
            let footer = element("ego://newtab-footer/")

            XCTAssertTrue(try query([footer, page]).perform() === page, address)
        }
    }

    func testReturnsNilWithNoEligibleWebArea() throws {
        let footer = element("chrome://newtab-footer/")
        let popup = element("chrome-extension://extension/popup.html")

        XCTAssertNil(try query([]).perform(documentURL: pageURL))
        XCTAssertNil(try query([footer, popup]).perform(documentURL: pageURL))
    }

    func testCanMatchDocumentAfterWebAreaWithNoURL() throws {
        let loading = element(nil)
        let page = element(pageURL.absoluteString)

        XCTAssertTrue(try query([loading, page]).perform(documentURL: pageURL) === page)
        XCTAssertTrue(try query([loading, page]).perform() === loading)
    }

    func testDoesNotTraversePageContentsWhileLookingForDocument() throws {
        let window = element(nil, role: "AXWindow")
        let sidebar = element("https://sidebar.example/")
        let page = element(pageURL.absoluteString)
        let service = QueryWebAreaService(windowElement: window) { node in
            guard node === window else {
                XCTFail("Web areas should be treated as leaves")
                return []
            }
            return [page, sidebar]
        }

        XCTAssertTrue(try service.perform(documentURL: pageURL) === page)
    }

    func testDoesNotTraverseExcludedWebAreaContents() throws {
        let window = element(nil, role: "AXWindow")
        let footer = element("chrome://newtab-footer/")
        let popup = element("chrome-extension://extension/popup.html")
        let page = element(pageURL.absoluteString)
        let service = QueryWebAreaService(windowElement: window) { node in
            guard node === window else {
                XCTFail("Excluded web areas must not expose nested candidates")
                return []
            }
            return [page, popup, footer]
        }

        XCTAssertTrue(try service.perform(documentURL: pageURL) === page)
    }

    func testStopsBeforeLaterSiblingsOnceDocumentMatches() throws {
        let window = element(nil, role: "AXWindow")
        let later = element(nil, role: "AXGroup")
        let page = element(pageURL.absoluteString)
        let service = QueryWebAreaService(windowElement: window) { node in
            guard node === window else {
                XCTFail("The document match should end the search")
                return []
            }
            return [later, page]
        }

        XCTAssertTrue(try service.perform(documentURL: pageURL) === page)
        XCTAssertTrue(try service.perform() === page)
    }

    func testKeepsFallbackWhenLaterAccessibilityReadFails() throws {
        let window = element(nil, role: "AXWindow")
        let unavailable = element(nil, role: "AXGroup")
        let first = element("https://sidebar.example/")
        let service = QueryWebAreaService(windowElement: window) { node in
            if node === window { return [unavailable, first] }
            throw ReadFailure.unavailable
        }

        XCTAssertTrue(try service.perform(documentURL: pageURL) === first)
    }

    func testContinuesLookingForDocumentAfterFailedReadWithFallback() throws {
        let window = element(nil, role: "AXWindow")
        let unavailable = element(nil, role: "AXGroup")
        let first = element("https://sidebar.example/")
        let page = element(pageURL.absoluteString)
        let service = QueryWebAreaService(windowElement: window) { node in
            if node === window { return [page, unavailable, first] }
            throw ReadFailure.unavailable
        }

        XCTAssertTrue(try service.perform(documentURL: pageURL) === page)
    }

    func testPropagatesAccessibilityFailureBeforeFindingAnyCandidate() {
        let service = QueryWebAreaService(windowElement: element(nil, role: "AXWindow")) { _ in
            throw ReadFailure.unavailable
        }

        XCTAssertThrowsError(try service.perform(documentURL: pageURL)) { error in
            XCTAssertTrue(error is ReadFailure)
        }
    }

    func testPropagatesAccessibilityFailureBeforePendingDocumentMatch() {
        let window = element(nil, role: "AXWindow")
        let unavailable = element(nil, role: "AXGroup")
        let content = element(nil, role: "AXGroup")
        let page = element(pageURL.absoluteString)
        var didReadContent = false
        let service = QueryWebAreaService(windowElement: window) { node in
            if node === window { return [content, unavailable] }
            if node === unavailable { throw ReadFailure.unavailable }
            if node === content {
                didReadContent = true
                return [page]
            }
            return []
        }

        XCTAssertThrowsError(try service.perform(documentURL: pageURL)) { error in
            XCTAssertTrue(error is ReadFailure)
        }
        XCTAssertFalse(didReadContent)
    }

    func testPropagatesAccessibilityFailureBeforePendingPageWithoutDocument() {
        let window = element(nil, role: "AXWindow")
        let unavailable = element(nil, role: "AXGroup")
        let content = element(nil, role: "AXGroup")
        let page = element(pageURL.absoluteString)
        var didReadContent = false
        let service = QueryWebAreaService(windowElement: window) { node in
            if node === window { return [content, unavailable] }
            if node === unavailable { throw ReadFailure.unavailable }
            if node === content {
                didReadContent = true
                return [page]
            }
            return []
        }

        XCTAssertThrowsError(try service.perform()) { error in
            XCTAssertTrue(error is ReadFailure)
        }
        XCTAssertFalse(didReadContent)
    }

    private final class FocusNode: UIElement {
        var values: [String: Any] = [:]
        var unreadableAttribute: String?
        var reads: [String] = []

        override func attribute<T>(_ attribute: String) throws -> T? {
            reads.append(attribute)
            if attribute == unreadableAttribute { throw AXError.cannotComplete }
            return values[attribute] as? T
        }
    }

    func testWhaleUsesEnclosingPaneWhenFocusIsInsideAnIframe() throws {
        let window = Element(rawElement: AXUIElementCreateSystemWide(), role: "AXWindow", url: nil)
        let page = element(pageURL.absoluteString)
        let pane = FocusNode(page.rawElement)
        pane.values = ["AXRole": "AXWebArea", "AXURL": pageURL, "AXParent": UIElement(window.rawElement)]
        let iframe = FocusNode(AXUIElementCreateApplication(1_000_001))
        iframe.values = ["AXRole": "AXWebArea", "AXURL": URL(string: "https://iframe.example/")!, "AXParent": pane]

        let padding = Array(repeating: element(nil, role: "AXGroup"), count: 2047)
        for children in [[page], [page] + padding] {
            let service = QueryWebAreaService(windowElement: window) { $0 === window ? children : [] }
            let content = try service.whaleContent(focusedElement: iframe)
            XCTAssertEqual(content.focusedURL, pageURL)
            XCTAssertEqual(content.urls, [pageURL])
        }
    }

    func testWhaleRejectsFocusFromAnotherWindow() throws {
        let otherPane = FocusNode(AXUIElementCreateSystemWide())
        otherPane.values = ["AXRole": "AXWebArea", "AXURL": URL(string: "https://other.example/")!]
        let service = query([element(pageURL.absoluteString)])
        let content = try service.whaleContent(focusedElement: otherPane)
        XCTAssertNil(content.focusedURL)
        XCTAssertEqual(content.urls, [pageURL])
    }

    func testWhaleRejectsUnverifiedFocusAfterAnAncestorReadFails() throws {
        let window = Element(rawElement: AXUIElementCreateSystemWide(), role: "AXWindow", url: nil)
        let padding = Array(repeating: element(nil, role: "AXGroup"), count: 2048)
        let service = QueryWebAreaService(windowElement: window) { $0 === window ? padding : [] }
        let parent = FocusNode(AXUIElementCreateApplication(getpid()))
        let frame = FocusNode(AXUIElementCreateApplication(1_000_001))
        frame.values = ["AXRole": "AXWebArea", "AXURL": URL(string: "https://frame.example/")!, "AXParent": parent]
        parent.values = ["AXRole": "AXWebArea", "AXURL": pageURL, "AXParent": UIElement(window.rawElement)]
        parent.unreadableAttribute = "AXRole"
        XCTAssertNil(try service.whaleContent(focusedElement: frame).focusedURL)
        XCTAssertEqual(parent.reads.last, "AXRole")

        parent.values["AXRole"] = "AXGroup"
        parent.values["AXDOMClassList"] = ["SidebarHost"]
        parent.unreadableAttribute = "AXDOMClassList"
        XCTAssertNil(try service.whaleContent(focusedElement: frame).focusedURL)
        XCTAssertEqual(parent.reads.last, "AXDOMClassList")
    }

    func testWhaleOnlyExcludesSidebarHostsOutsideThePage() throws {
        let window = Element(rawElement: AXUIElementCreateSystemWide(), role: "AXWindow", url: nil)
        let page = element(pageURL.absoluteString)
        let pane = FocusNode(page.rawElement)
        let group = FocusNode(AXUIElementCreateApplication(1_000_001))
        group.values = ["AXRole": "AXGroup", "AXDOMClassList": ["SidebarHost"], "AXParent": pane]
        pane.values = ["AXRole": "AXWebArea", "AXURL": pageURL, "AXParent": UIElement(window.rawElement)]

        let complete = QueryWebAreaService(windowElement: window) { $0 === window ? [page] : [] }
        XCTAssertEqual(try complete.whaleContent(focusedElement: group).focusedURL, pageURL)

        let padding = Array(repeating: element(nil, role: "AXGroup"), count: 2047)
        let partial = QueryWebAreaService(windowElement: window) { $0 === window ? [page] + padding : [] }
        XCTAssertEqual(try partial.whaleContent(focusedElement: group).focusedURL, pageURL)

        group.values["AXParent"] = UIElement(window.rawElement)
        pane.values["AXParent"] = group
        XCTAssertNil(try partial.whaleContent(focusedElement: pane).focusedURL)
    }

    func testWhaleContentPreservesCollectedURLsOnTransientChildFailure() throws {
        let window = element(nil, role: "AXWindow")
        let unavailable = element(nil, role: "AXGroup")
        let page = element(pageURL.absoluteString)
        let service = QueryWebAreaService(windowElement: window) { node in
            if node === window { return [unavailable, page] }
            throw ReadFailure.unavailable
        }

        let result = try service.whaleContent(focusedElement: nil)
        XCTAssertEqual(result.urls, [pageURL])
    }

    func testWhaleStopsReadingAfterTimeoutAndKeepsCollectedURLs() throws {
        let window = Element(rawElement: AXUIElementCreateSystemWide(), role: "AXWindow", url: nil)
        let page = element(pageURL.absoluteString)
        let group = element(nil, role: "AXGroup")
        var failedReads = 0
        let service = QueryWebAreaService(windowElement: window) { node in
            if node === window { return [group, group, page] }
            failedReads += 1
            throw AXError.cannotComplete
        }

        let focus = FocusNode(page.rawElement)
        let content = try service.whaleContent(focusedElement: focus)
        XCTAssertEqual(failedReads, 1)
        XCTAssertEqual(content.urls, [pageURL])
        XCTAssertEqual(content.focusedURL, pageURL)
        XCTAssertTrue(focus.reads.isEmpty)
        XCTAssertTrue(content.searchIncomplete)
    }

    func testBoundsTraversalOfAnUnendingTree() throws {
        let window = element(nil, role: "AXWindow")
        var visited = 0
        let cyclicService = QueryWebAreaService(windowElement: window) { _ in
            visited += 1
            return [self.element(nil, role: "AXGroup")]
        }
        XCTAssertThrowsError(try cyclicService.perform(documentURL: pageURL))
        XCTAssertEqual(visited, 2048)
    }

    func testBudgetExhaustionIsDistinctFromAnEmptyTab() throws {
        let window = element(nil, role: "AXWindow")
        let sidebar = element("https://sidebar.example/")
        let target = element(pageURL.absoluteString)
        XCTAssertNil(try query([]).perform(documentURL: pageURL))
        for groupCount in [2046, 2050] {
            let padding = Array(repeating: element(nil, role: "AXGroup"), count: groupCount)
            let service = QueryWebAreaService(windowElement: window) { node in
                node === window ? [target] + padding + [sidebar] : []
            }
            XCTAssertThrowsError(try service.perform(documentURL: pageURL), "Group count \(groupCount)")
        }
    }

    private enum ReadFailure: Error {
        case unavailable
    }

    // Fixtures are ordered as encountered by the service's last-child-first DFS.
    private func query(_ webAreas: [Element]) -> QueryWebAreaService {
        let window = element(nil, role: "AXWindow")
        return QueryWebAreaService(windowElement: window) { node in
            node === window ? Array(webAreas.reversed()) : []
        }
    }

    private func element(_ address: String?, role: String = "AXWebArea") -> Element {
        Element(
            rawElement: AXUIElementCreateApplication(getpid()),
            role: role,
            url: address.flatMap { URL(string: $0) }
        )
    }
}
