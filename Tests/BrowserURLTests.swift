import ApplicationServices
import AXSwift
import XCTest
@testable import Input_Source_Pro

final class BrowserURLTests: XCTestCase {
    private let left = URL(string: "https://example.com/")!
    private let right = URL(string: "https://www.iana.org/domains/reserved")!
    private let sidebar = URL(string: "https://m.naver.com/")!
    private let whaleNewTab = URL(string: "chrome-extension://mdppnmkhoflepinhojdkmkanhhlkginn/index.html")!

    func testSafariDoesNotTreatTruncatedSearchAsNewTab() {
        let window = Element(rawElement: AXUIElementCreateSystemWide(), role: "AXWindow", url: nil)
        let group = Element(rawElement: window.rawElement, role: "AXGroup", url: nil)
        let page = Element(rawElement: window.rawElement, role: "AXWebArea", url: right)
        let children = [page] + Array(repeating: group, count: 2048)
        let query = QueryWebAreaService(windowElement: window) { $0 === window ? children : [] }

        for browser in [Browser.Safari, .SafariTechnologyPreview] {
            XCTAssertNil(browser.selectTabURL(query: query, documentURL: right), browser.displayName)
        }
    }

    func testSafariKeepsNewTabFallbackForEmptyTabAndReadFailure() {
        let window = Element(rawElement: AXUIElementCreateSystemWide(), role: "AXWindow", url: nil)
        let empty = QueryWebAreaService(windowElement: window) { _ in [] }
        let unreadable = QueryWebAreaService(windowElement: window) { _ in throw AXError.cannotComplete }

        for browser in [Browser.Safari, .SafariTechnologyPreview] {
            XCTAssertEqual(browser.selectTabURL(query: empty, documentURL: nil), .newtab, browser.displayName)
            XCTAssertEqual(browser.selectTabURL(query: unreadable, documentURL: nil), .newtab, browser.displayName)
        }
    }

    func testWhaleUsesFocusedSplitPaneInsteadOfLeftWindowDocument() {
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [right, left],
            focusedWebAreaURL: right,
            addressBarValue: "example.com"
        ), right)
    }

    func testWhaleUsesAddressBarWhenFocusLeavesSplitPane() {
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [right, left],
            focusedWebAreaURL: nil,
            addressBarValue: "iana.org/domains/reserved"
        ), right)
    }

    func testWhaleDoesNotGuessActivePaneAfterPartialSearch() {
        let httpPage = URL(string: "http://example.com/")!
        for (document, pane, address) in [
            (left, left, right.absoluteString),
            (httpPage, httpPage, left.absoluteString),
            (nil, left, nil),
            (nil, whaleNewTab, ""),
        ] {
            XCTAssertNil(Browser.Whale.selectWhaleTabURL(
                documentURL: document,
                webAreaURLs: [pane],
                focusedWebAreaURL: nil,
                addressBarValue: address,
                searchIncomplete: true
            ))
        }
    }

    func testWhaleAcceptsFocusOrExactAddressAfterPartialSearch() {
        for (focus, address) in [(right, left.absoluteString), (nil, right.absoluteString)] {
            XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
                documentURL: left,
                webAreaURLs: [right, left],
                focusedWebAreaURL: focus,
                addressBarValue: address,
                searchIncomplete: true
            ), right)
        }
    }

    func testWhaleIgnoresSidebarFocus() {
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [right, left],
            focusedWebAreaURL: sidebar,
            addressBarValue: "example.com"
        ), left)
    }

    func testWhaleDoesNotUseUncommittedAddressAsPageURL() {
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [right, left],
            focusedWebAreaURL: nil,
            addressBarValue: "https://unvisited.example/path"
        ), left)
    }

    func testWhaleRecognizesNewTabInRightSplitPane() {
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [whaleNewTab, left],
            focusedWebAreaURL: nil,
            addressBarValue: ""
        ), .newtab)
    }

    func testWhaleRecognizesFocusedNewTabExtension() {
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [whaleNewTab, left],
            focusedWebAreaURL: whaleNewTab,
            addressBarValue: ""
        ), .newtab)
    }

    func testAllThreeBrowsersRecognizeCanonicalNewTabDocument() {
        for browser in [Browser.Comet, .Aside, .Whale] {
            XCTAssertEqual(browser.normalizedTabURL(URL(string: "chrome://newtab/")!), .newtab)
        }
    }

    func testChromeRecognizesBothNewTabWebAreaURLs() {
        for address in ["chrome://newtab/", "chrome://new-tab-page/"] {
            XCTAssertEqual(Browser.Chrome.normalizedTabURL(URL(string: address)!), .newtab)
        }
    }

    func testWhalePreservesRegularExtensionPages() {
        let settings = URL(string: "chrome-extension://mdppnmkhoflepinhojdkmkanhhlkginn/settings.html")!
        XCTAssertEqual(Browser.Whale.normalizedTabURL(settings), settings)
    }

    func testWhalePrefersExactURLWhenPanesDifferOnlyByScheme() {
        let httpPage = URL(string: "http://example.com/")!
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [left, httpPage],
            focusedWebAreaURL: nil,
            addressBarValue: "http://example.com/"
        ), httpPage)
    }

    func testWhalePreservesEncodedDelimitersWhenMatchingAddressBar() {
        let paths = [("/a%2Fb", "/a/b"), ("/a%3Fb", "/a?b"), ("/?q=a%26b", "/?q=a&b")]
        for (encodedPath, literalPath) in paths {
            let encodedURL = URL(string: "https://example.com\(encodedPath)")!
            let literalURL = URL(string: "https://example.com\(literalPath)")!
            for (documentURL, activeURL, address) in [
                (encodedURL, literalURL, "example.com\(literalPath)"),
                (literalURL, encodedURL, "example.com\(encodedPath)"),
            ] {
                XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
                    documentURL: documentURL,
                    webAreaURLs: [encodedURL, literalURL],
                    focusedWebAreaURL: nil,
                    addressBarValue: address
                ), activeURL, address)
            }
        }
    }

    func testWhaleMatchesUnicodeAddressBarWithEncodedPageURL() {
        for path in ["/%ED%95%9C%EA%B8%80", "/%ed%95%9c%ea%b8%80"] {
            let koreanPage = URL(string: "https://example.com\(path)")!
            XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
                documentURL: left,
                webAreaURLs: [left, koreanPage],
                focusedWebAreaURL: nil,
                addressBarValue: "example.com/한글"
            ), koreanPage)
        }
    }

    func testWhaleMatchesUnreservedEscapesInAddressBar() {
        let encodedPage = URL(string: "https://example.com/%41%7e%2D%2E%5f%30")!
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [left, encodedPage],
            focusedWebAreaURL: nil,
            addressBarValue: "example.com/A~-._0"
        ), encodedPage)
    }

    func testWhaleMatchesElidedAddressContainingURLInQuery() {
        let searchPage = URL(string: "https://search.example/search?q=https://example.org")!
        XCTAssertEqual(Browser.Whale.selectWhaleTabURL(
            documentURL: left,
            webAreaURLs: [left, searchPage],
            focusedWebAreaURL: nil,
            addressBarValue: "search.example/search?q=https://example.org"
        ), searchPage)
    }

    func testNormalizedTabURLUsesPrefixMatchForNewTabPages() {
        XCTAssertEqual(
            Browser.Firefox.normalizedTabURL(URL(string: "about:newtab")!),
            .newtab
        )
        XCTAssertEqual(
            Browser.Chrome.normalizedTabURL(URL(string: "chrome://newtab/")!),
            .newtab
        )

        let queryURL = URL(string: "https://github.com/search?q=about:newtab")!
        XCTAssertEqual(Browser.Firefox.normalizedTabURL(queryURL), queryURL)
        let chromeQueryURL = URL(string: "https://example.com/?next=chrome://newtab/")!
        XCTAssertEqual(Browser.Chrome.normalizedTabURL(chromeQueryURL), chromeQueryURL)
    }

    private final class MockFocusedElement: UIElement {
        var values: [String: AnyObject] = [:]

        override func attribute<T>(_ attribute: String) throws -> T? {
            values[attribute] as? T
        }
    }

    private func mockElement(
        classes: [String],
        description: String? = nil,
        title: String? = nil
    ) -> MockFocusedElement {
        let element = MockFocusedElement(AXUIElementCreateApplication(getpid()))
        element.values["AXDOMClassList"] = classes as NSArray
        if let description {
            element.values[Attribute.description.rawValue] = description as NSString
        }
        if let title {
            element.values[Attribute.title.rawValue] = title as NSString
        }
        return element
    }

    func testEgoLiteMetadataAndAddressFocusLookup() {
        XCTAssertEqual(Browser(rawValue: "com.citrolabs.ego.lite"), .EgoLite)
        XCTAssertEqual(Browser.EgoLite.displayName, "ego lite")

        let watcher = BrowserThatCanWatchBrowserAddressFocus.createBy(bundleIdentifier: "com.citrolabs.ego.lite")
        XCTAssertEqual(watcher, .EgoLite)
        XCTAssertEqual(watcher?.browser, .EgoLite)
    }

    func testEgoLiteAddressBarFocusMatchesEgoAndStandardOmniboxClasses() {
        let zhOmnibox = mockElement(classes: ["EgoOmniboxViewViews"], description: "地址和搜索栏")
        let enOmnibox = mockElement(classes: ["EgoOmniboxViewViews"], description: "Address and search bar")
        let titleFallback = mockElement(classes: ["EgoOmniboxViewViews"], title: "Address and search bar")
        let standardOmnibox = mockElement(classes: ["OmniboxViewViews"], description: "Address and search bar")
        let unrelatedDescription = mockElement(classes: ["EgoOmniboxViewViews"], description: "Search")
        let unrelatedClass = mockElement(classes: ["OtherField"], description: "Address and search bar")

        XCTAssertTrue(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: zhOmnibox))
        XCTAssertTrue(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: enOmnibox))
        XCTAssertTrue(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: titleFallback))
        XCTAssertTrue(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: standardOmnibox))

        XCTAssertFalse(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: nil))
        XCTAssertFalse(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: unrelatedDescription))
        XCTAssertFalse(BrowserThatCanWatchBrowserAddressFocus.EgoLite.isFocusOnBrowserAddress(focusedElement: unrelatedClass))

        for browser in [BrowserThatCanWatchBrowserAddressFocus.Chrome, .Whale, .Helium] {
            XCTAssertFalse(
                browser.isFocusOnBrowserAddress(focusedElement: enOmnibox),
                "\(browser) should not accept EgoOmniboxViewViews"
            )
        }
    }

    func testEgoLiteNormalizedTabURLHandlesEgoAndChromeNewTabs() {
        for address in [
            "ego://newtab/",
            "ego://newtab",
            "ego://new-tab-page/",
            "ego://new-tab-page",
            "EGO://NewTab/",
            "chrome://newtab/",
            "chrome://new-tab-page/",
        ] {
            XCTAssertEqual(
                Browser.EgoLite.normalizedTabURL(URL(string: address)!),
                .newtab,
                address
            )
        }

        for address in [
            "ego://crashes",
            "ego://settings/",
            "ego://newtab-footer/",
            "https://example.com/?next=ego://newtab/",
        ] {
            let url = URL(string: address)!
            XCTAssertEqual(Browser.EgoLite.normalizedTabURL(url), url, address)
        }

        let egoNewTab = URL(string: "ego://newtab/")!
        XCTAssertEqual(Browser.Chrome.normalizedTabURL(egoNewTab), egoNewTab)
    }

    func testEgoLitePreferencePersistsAndRoundTripsThroughBackup() throws {
        let key = "isEnableURLSwitchForEgoLite"
        let defaults = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier
            .flatMap { defaults.persistentDomain(forName: $0)?[key] }
        defer {
            if let saved { defaults.set(saved, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }

        defaults.removeObject(forKey: key)
        var preferences = Preferences()
        XCTAssertFalse(preferences.isEnableURLSwitchForEgoLite)
        preferences.isEnableURLSwitchForEgoLite = true
        XCTAssertTrue(Preferences().isEnableURLSwitchForEgoLite)

        func egoLiteBackup() throws -> SettingsBackupPreferences {
            var settings = SettingsBackupPreferences()
            settings.isEnableURLSwitchForEgoLite = SettingsBackupPreferences(preferences).isEnableURLSwitchForEgoLite
            let data = try JSONEncoder().encode(settings)
            return try JSONDecoder().decode(SettingsBackupPreferences.self, from: data)
        }

        let backup = try egoLiteBackup()
        preferences.isEnableURLSwitchForEgoLite = false
        backup.apply(to: &preferences)
        XCTAssertTrue(preferences.isEnableURLSwitchForEgoLite)

        let olderBackup = try JSONDecoder().decode(SettingsBackupPreferences.self, from: Data("{}".utf8))
        olderBackup.apply(to: &preferences)
        XCTAssertTrue(preferences.isEnableURLSwitchForEgoLite)

        preferences.isEnableURLSwitchForEgoLite = false
        let disabledBackup = try egoLiteBackup()
        preferences.isEnableURLSwitchForEgoLite = true
        disabledBackup.apply(to: &preferences)
        XCTAssertFalse(preferences.isEnableURLSwitchForEgoLite)
    }
}
