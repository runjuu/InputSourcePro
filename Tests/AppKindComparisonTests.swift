import AppKit
import Combine
import XCTest
@testable import Input_Source_Pro

@MainActor
final class AppKindComparisonTests: XCTestCase {
    private let app = NSRunningApplication.current

    func testFocusedAddressBarCreatesBrowserInfoWithoutURL() {
        let browserInfo = AppKind.makeBrowserInfo(
            focusedElement: nil,
            isFocusOnInputContainer: true,
            url: nil,
            rule: nil,
            isFocusedOnAddressBar: true
        )

        XCTAssertNotNil(browserInfo)
        XCTAssertNil(browserInfo?.url)
        XCTAssertEqual(browserInfo?.isFocusedOnAddressBar, true)
    }

    func testMissingURLOutsideAddressBarDoesNotCreateBrowserInfo() {
        let browserInfo = AppKind.makeBrowserInfo(
            focusedElement: nil,
            isFocusOnInputContainer: true,
            url: nil,
            rule: nil,
            isFocusedOnAddressBar: false
        )

        XCTAssertNil(browserInfo)
    }

    func testFocusedAddressBarPreservesObservedPageURL() {
        let url = URL(string: "https://example.com/page")!
        let browserInfo = AppKind.makeBrowserInfo(
            focusedElement: nil,
            isFocusOnInputContainer: true,
            url: url,
            rule: nil,
            isFocusedOnAddressBar: true
        )

        XCTAssertEqual(browserInfo?.url, url)
    }

    func testAddressBarTextMutationDoesNotChangeContext() {
        let previous = browser(url: URL(string: "https://example.com")!, addressBarFocused: true)
        let current = browser(url: URL(string: "https://search.invalid/n")!, addressBarFocused: true)

        XCTAssertTrue(current.isSameAppOrWebsite(with: previous, detectAddressBar: true))
    }

    func testEnteringAddressBarChangesContextWhenDetectionIsEnabled() {
        let url = URL(string: "https://example.com")!
        let previous = browser(url: url, addressBarFocused: false)
        let current = browser(url: url, addressBarFocused: true)

        XCTAssertFalse(current.isSameAppOrWebsite(with: previous, detectAddressBar: true))
    }

    func testLeavingAddressBarChangesContextWhenDetectionIsEnabled() {
        let url = URL(string: "https://example.com")!
        let previous = browser(url: url, addressBarFocused: true)
        let current = browser(url: url, addressBarFocused: false)

        XCTAssertFalse(current.isSameAppOrWebsite(with: previous, detectAddressBar: true))
    }

    func testNavigationChangesContextOutsideAddressBar() {
        let previous = browser(url: URL(string: "https://example.com")!, addressBarFocused: false)
        let current = browser(url: URL(string: "https://example.com/next")!, addressBarFocused: false)

        XCTAssertFalse(current.isSameAppOrWebsite(with: previous, detectAddressBar: true))
    }

    func testNormalAndBrowserWithUnknownURLAreDifferentContexts() {
        let normal = AppKind.normal(
            app: app,
            info: (focusedElement: nil, isFocusOnInputContainer: true)
        )
        let unknownBrowser = browser(url: nil, addressBarFocused: true)

        XCTAssertFalse(unknownBrowser.isSameAppOrWebsite(with: normal, detectAddressBar: true))
        XCTAssertFalse(normal.isSameAppOrWebsite(with: unknownBrowser, detectAddressBar: true))
    }

    func testNewTabURLDoesNotCreateWebsiteId() {
        let newTab = browser(url: .newtab, addressBarFocused: false)

        XCTAssertNil(newTab.getId())
    }

    func testAppsDiffRemovesBundleOnlyAfterLastInstanceExits() {
        let first = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.app", pid: 999_001)
        let second = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.app", pid: 999_002)
        let other = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.other", pid: 999_003)
        let running = AppsDiff.empty.diff([first, second, other])

        let oneRemaining = running.diff([first])
        XCTAssertEqual(oneRemaining.removedBundleIds, ["example.other"])
        XCTAssertEqual(oneRemaining.diff([]).removedBundleIds, ["example.app"])
    }

    func testAppsDiffKeepsAccessoryAppUntilItExits() throws {
        let app = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.app", pid: 999_001)
        let running = CurrentValueSubject<[NSRunningApplication], Never>([app])
        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        var environment = ApplicationVM.Environment.live(preferences)
        environment.frontmostApplication = { nil }
        environment.focusedApplication = { nil }
        environment.runningApplications = running.eraseToAnyPublisher()
        let vm = ApplicationVM(preferencesVM: preferences, environment: environment)

        app.policy = .accessory
        running.send([app])
        XCTAssertTrue(vm.appsDiff.removedBundleIds.isEmpty)

        running.send([])
        XCTAssertEqual(vm.appsDiff.removedBundleIds, ["example.app"])
    }

    func testAppKeyboardCacheEvictsNormalAndScopedEntriesOnBundleExit() {
        let cache = AppKeyboardCache()
        let currentSource = InputSource.getCurrentInputSource()
        let normal = AppKind.normal(
            app: app,
            info: (focusedElement: nil, isFocusOnInputContainer: true)
        )
        let scoped = browser(url: URL(string: "https://example.com")!, addressBarFocused: false)

        cache.save(normal, keyboard: currentSource)
        cache.save(scoped, keyboard: currentSource)
        XCTAssertNotNil(cache.retrieve(normal))
        XCTAssertNotNil(cache.retrieve(scoped))

        cache.remove(byBundleId: app.bundleIdentifier!)
        XCTAssertNil(cache.retrieve(normal))
        XCTAssertNil(cache.retrieve(scoped))
    }

    func testTurningOffGlobalRestoreKeepsAppsAndWebsitesThatRestoreOnTheirOwn() throws {
        let preferencesVM = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let context = preferencesVM.container.viewContext
        let wasRestoring = preferencesVM.preferences.isRestorePreviouslyUsedInputSource
        defer { preferencesVM.update { $0.isRestorePreviouslyUsedInputSource = wasRestoring } }
        preferencesVM.update { $0.isRestorePreviouslyUsedInputSource = true }

        let restoringApp = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.restoring", pid: 999_801)
        preferencesVM.setDoRestoreKeyboard(
            preferencesVM.addAppCustomization(URL(fileURLWithPath: "/"), bundleId: "example.restoring"),
            true
        )
        let plainApp = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "example.plain", pid: 999_802)
        let rule = BrowserRule(context: context)
        rule.type = .domain
        rule.value = "example.com"
        rule.keyboardRestoreStrategyRaw = KeyboardRestoreStrategy.RestorePreviouslyUsedOne.rawValue
        try context.save()

        let url = URL(string: "https://example.com")!
        let restoringKind = AppKind.normal(app: restoringApp, info: (nil, true))
        let restoringSite = AppKind.browser(app: plainApp, info: (nil, true, url, rule, false))
        let plainKind = AppKind.normal(app: plainApp, info: (nil, true))
        let plainSite = AppKind.browser(app: plainApp, info: (nil, true, url, nil, false))
        let source = InputSource.getCurrentInputSource()
        let cache = preferencesVM.appKeyboardCache
        for kind in [restoringKind, restoringSite, plainKind, plainSite] {
            cache.save(kind, keyboard: source)
            XCTAssertNotNil(cache.retrieve(kind))
        }

        // Same trigger as IndicatorVM: $preferences emits before the property itself changes.
        let cleanup = preferencesVM.$preferences
            .filter { !$0.isRestorePreviouslyUsedInputSource }
            .sink { _ in preferencesVM.removeUnneededKeyboardCache() }
        defer { cleanup.cancel() }

        preferencesVM.update { $0.isRestorePreviouslyUsedInputSource = false }
        XCTAssertNotNil(cache.retrieve(restoringKind))
        XCTAssertNotNil(cache.retrieve(restoringSite))
        XCTAssertNil(cache.retrieve(plainKind))
        XCTAssertNil(cache.retrieve(plainSite))

        // Any later settings change emits again.
        preferencesVM.update { _ in }
        XCTAssertNotNil(cache.retrieve(restoringKind))
        XCTAssertNotNil(cache.retrieve(restoringSite))

        // Remembered websites can outlive their rule.
        preferencesVM.deleteBrowserRule(rule)
        preferencesVM.update { _ in }
        XCTAssertNotNil(cache.retrieve(restoringKind))
    }

    func testNSImageIsGrayScaleHandlesNon32BitAndPaddedBitmaps() {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let width = 3
        let height = 2
        let bytesPerRow = 12
        var rgbData = [UInt8](repeating: 128, count: height * bytesPerRow)
        let provider = CGDataProvider(data: Data(rgbData) as CFData)!
        let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        let grayImage = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        XCTAssertTrue(grayImage.isGrayScale())

        rgbData[3] = 255
        let colorProvider = CGDataProvider(data: Data(rgbData) as CFData)!
        let colorCGImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: colorProvider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        let colorImage = NSImage(cgImage: colorCGImage, size: NSSize(width: width, height: height))
        XCTAssertFalse(colorImage.isGrayScale())
    }

    func testUserDefaultFallsBackToDefaultOnTypeMismatch() {
        let suiteName = "AppKindComparisonTests.UserDefault.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("not-a-bool", forKey: "flag")
        @UserDefault("flag", userDefaults: defaults)
        var flag = true

        XCTAssertTrue(flag)
    }

    private func browser(url: URL?, addressBarFocused: Bool) -> AppKind {
        return .browser(
            app: app,
            info: (
                focusedElement: nil,
                isFocusOnInputContainer: true,
                url: url,
                rule: nil,
                isFocusedOnAddressBar: addressBarFocused
            )
        )
    }
}
