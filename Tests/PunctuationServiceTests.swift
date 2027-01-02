import AppKit
import Carbon
import Combine
import XCTest
@testable import Input_Source_Pro

@MainActor
final class PunctuationServiceTests: XCTestCase {
    func testAppAndBrowserWidePunctuationApplyBeforePageLookupEvenWithEnhancedModeOff() throws {
        let defaults = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        defer {
            for key in ["isDetectSpotlightLikeApp", "isEnableURLSwitchForSafari"] {
                defaults.set(saved?[key], forKey: key)
            }
        }
        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        preferences.permissionsVM.isAccessibilityEnabled = true
        preferences.update {
            $0.isEnhancedModeEnabled = false
            $0.isEnableURLSwitchForSafari = true
        }
        let editor = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: "test.editor", pid: 999_215)
        let browser = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_216)
        let editorRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Editor.app"), bundleId: "test.editor")
        let browserRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Safari.app"), bundleId: Browser.Safari.rawValue)
        preferences.setForceEnglishPunctuation(editorRule, true)
        preferences.setForceEnglishPunctuation(browserRule, true)

        var front = editor
        var targets: [pid_t?] = []
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: .init(
                read: { _, _ in AnyCancellable {} },
                controlAttributes: { _ in .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow") }
            ),
            readContext: { app, preferences in
                // The main thread can block here while the tap thread is already handling keys.
                XCTAssertEqual(targets.last ?? nil, browser.processIdentifier)
                return .from(app, preferencesVM: preferences)
            }
        ))
        let service = PunctuationService(preferencesVM: preferences)
        let subscription = IndicatorVM.englishPunctuationPublisher(
            app: vm.punctuationContexts,
            hasRule: { service.shouldEnable(for: $0) }
        )
        .map { $0.isOn ? $0.app.processIdentifier : nil }
        .removeDuplicates()
        .sink { targets.append($0) }
        defer { subscription.cancel() }
        XCTAssertEqual(targets, [editor.processIdentifier])

        front = browser
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: browser]
        )
        XCTAssertNil(vm.appKind?.getBrowserInfo())
        XCTAssertEqual(targets, [editor.processIdentifier, browser.processIdentifier])
        preferences.update { $0.isEnhancedModeEnabled = true }
        XCTAssertEqual(vm.appKind?.getBrowserInfo()?.url, URL.newtab)
        preferences.update { $0.isEnableURLSwitchForSafari = false }
        XCTAssertNil(vm.appKind?.getBrowserInfo())
        preferences.update { $0.isEnableURLSwitchForSafari = true }
        preferences.update { $0.isEnhancedModeEnabled = false }
        XCTAssertEqual(targets, [editor.processIdentifier, browser.processIdentifier])
    }

    func testWebsitePunctuationWaitsForTheNewTabWithoutRestartingTheTap() throws {
        for appWide in [false, true] {
            let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
            let browser = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_218)
            let document = try XCTUnwrap(URL(string: "https://example.com/document"))
            let home = try XCTUnwrap(URL(string: "https://example.com/home"))
            let site = preferences.addBrowserRule(
                type: .urlRegex, value: "/document$", sample: document.absoluteString,
                inputSourceId: "", hideIndicator: false, keyboardRestoreStrategy: nil
            )
            preferences.setBrowserRuleForceEnglishPunctuation(site, true)
            if appWide {
                let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Safari.app"), bundleId: Browser.Safari.rawValue)
                preferences.setForceEnglishPunctuation(rule, true)
            }
            let tabs = PassthroughSubject<NSRunningApplication, Never>()
            var url = document
            var duringRead: (() -> Void)?
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { browser }, focusedApplication: { nil },
                runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
                probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
                terminalPanelFocus: .init(
                    read: { _, _ in AnyCancellable {} },
                    controlAttributes: { _ in .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow") }
                ),
                readContext: { app, preferences in
                    duringRead?()
                    return .browser(app: app, info: (nil, true, url, preferences.getBrowserRule(url: url), false))
                },
                browserChanges: { _, _ in tabs.eraseToAnyPublisher() }
            ))
            let fake = makeTapSystem()
            let service = PunctuationService(preferencesVM: preferences, tapSystem: fake.system, readCJKVRSource: { "CJKV" })
            let subscription = IndicatorVM.englishPunctuationPublisher(
                app: vm.punctuationContexts,
                hasRule: { service.shouldEnable(for: $0) }
            )
            .sink { service.apply($0) }
            defer {
                subscription.cancel()
                service.disable()
            }
            let event = try makeEvent()
            XCTAssertEqual(fake.targets, [browser.processIdentifier])
            guard fake.targets.count == 1 else { continue }
            XCTAssertTrue(fake.send(.keyDown, event))
            duringRead = {
                // Refreshing the input source cannot confirm a website rule.
                service.refreshInputSource()
                XCTAssertTrue(fake.send(.keyDown, event))
            }
            // A title change can resolve to the same page. Conversions must resume.
            tabs.send(browser)
            XCTAssertTrue(fake.send(.keyDown, event))
            url = home
            tabs.send(browser)
            let pending: String? = appWide ? "," : nil
            XCTAssertEqual(fake.converted.map { $0.map(text) }, [",", pending, ",", pending])
            XCTAssertEqual(fake.targets, [browser.processIdentifier])
            XCTAssertEqual(vm.appKind?.getBrowserInfo()?.url, home)
        }
    }

    func testPunctuationFollowsThePickedAppThenTheMatchingBrowserOrTerminalRule() throws {
        let defaults = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        defer {
            for key in ["isDetectSpotlightLikeApp", "isEnableURLSwitchForSafari", "enabledTerminals", "terminalRules"] {
                defaults.set(saved?[key], forKey: key)
            }
        }

        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        let programRule = TerminalRule(program: "vim", forceEnglishPunctuation: true)
        preferences.update {
            $0.isEnhancedModeEnabled = true
            $0.isEnableURLSwitchForSafari = true
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [programRule]
        }
        let site = preferences.addBrowserRule(
            type: .domain, value: "newtab", sample: URL.newtab.absoluteString,
            inputSourceId: "", hideIndicator: false, keyboardRestoreStrategy: nil
        )
        preferences.setBrowserRuleForceEnglishPunctuation(site, true)
        let appRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Ghostty.app"), bundleId: Terminal.ghostty.rawValue)
        let browser = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_211)
        let terminal = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_212)
        var front = browser
        var otherPage: URL?
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: TerminalProgram(key: "vim"), pane: nil) },
            terminalPanelFocus: .init(
                read: { _, _ in AnyCancellable {} },
                controlAttributes: { _ in .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow") }
            ),
            readContext: { app, preferences in
                guard app === browser else { return .from(app, preferencesVM: preferences) }
                // A real permission refresh can run while the terminal probe is
                // pending. Supply the fake browser's page independently of AX.
                guard preferences.isBrowserAndEnabled(app) else { return .normal(app: app, info: (nil, false)) }
                let page = otherPage ?? URL.newtab
                return .browser(app: app, info: (nil, false, page, preferences.getBrowserRule(url: page), false))
            },
            browserChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        let service = PunctuationService(preferencesVM: preferences)
        var targets: [pid_t?] = []
        let subscription = IndicatorVM.englishPunctuationPublisher(
            app: vm.punctuationContexts,
            hasRule: { service.shouldEnable(for: $0) }
        )
        .map { $0.isOn ? $0.app.processIdentifier : nil }
        .removeDuplicates()
        .sink { targets.append($0) }
        defer { subscription.cancel() }

        func activate(_ app: ApplicationVMTerminalTests.FakeApp) {
            front = app
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app]
            )
        }

        XCTAssertEqual(targets, [browser.processIdentifier])
        activate(terminal)
        // Before the probe returns on main, the browser rule must not apply to the terminal.
        XCTAssertTrue(vm.appKind?.getApp() === browser)
        XCTAssertEqual(targets, [browser.processIdentifier, nil])
        preferences.setForceEnglishPunctuation(appRule, true)
        preferences.setDisabled(appRule, true)
        XCTAssertEqual(targets, [browser.processIdentifier, nil, terminal.processIdentifier, nil])

        let resolved = expectation(description: "The terminal program rule becomes active")
        let probe = vm.$appKind.first { $0?.getTerminalInfo()?.rule == programRule }.sink { _ in resolved.fulfill() }
        defer { probe.cancel() }
        wait(for: [resolved], timeout: 2)
        XCTAssertEqual(targets, [browser.processIdentifier, nil, terminal.processIdentifier, nil, terminal.processIdentifier])
        targets.removeAll()
        preferences.deleteTerminalRules(ids: [programRule.id])
        activate(browser)
        XCTAssertEqual(targets, [nil, browser.processIdentifier])

        // Safari stays in front, so restoring its rule cannot rely on a new activation.
        targets.removeAll()
        preferences.update { $0.isEnhancedModeEnabled = false }
        preferences.setBrowserRuleFriendlyName(site, "Renamed")
        preferences.update { $0.isEnhancedModeEnabled = true }
        XCTAssertEqual(targets, [nil, browser.processIdentifier])

        targets.removeAll()
        preferences.update { $0.isEnableURLSwitchForSafari = false }
        preferences.update { $0.isEnableURLSwitchForSafari = true }
        XCTAssertEqual(targets, [nil, browser.processIdentifier])

        // Re-enabling Enhanced Mode must not briefly apply the previous site rule.
        targets.removeAll()
        preferences.update { $0.isEnhancedModeEnabled = false }
        preferences.update { $0.isEnableURLSwitchForSafari = false }
        preferences.update { $0.isEnhancedModeEnabled = true }
        XCTAssertEqual(targets, [nil])
        preferences.update { $0.isEnableURLSwitchForSafari = true }
        XCTAssertEqual(targets, [nil, browser.processIdentifier])

        // Return before the terminal probe finishes, while appKind still names Safari.
        targets.removeAll()
        activate(terminal)
        preferences.update { $0.isEnableURLSwitchForSafari = false }
        XCTAssertTrue(vm.appKind?.getBrowserInfo()?.rule === site)
        activate(browser)
        XCTAssertEqual(targets, [nil])
        preferences.update { $0.isEnableURLSwitchForSafari = true }
        preferences.setBrowserRuleDisabled(site, true)
        XCTAssertEqual(targets, [nil, browser.processIdentifier, nil])

        // A rule can start matching the same page while a different app is pending.
        activate(terminal)
        preferences.setBrowserRuleDisabled(site, false)
        activate(browser)
        XCTAssertTrue(vm.appKind?.getBrowserInfo()?.rule === site)

        // Safari stays enabled but changes pages before the pending probe completes.
        var pages: [URL?] = []
        let pageSubscription = vm.punctuationContexts
            .filter { $0.app === browser }
            .sink { pages.append($0.context?.getBrowserInfo()?.url) }
        defer { pageSubscription.cancel() }
        targets.removeAll()
        activate(terminal)
        otherPage = try XCTUnwrap(URL(string: "https://example.com/"))
        activate(browser)
        XCTAssertEqual(pages, [URL.newtab, nil, otherPage])
        activate(browser)
        XCTAssertEqual(pages, [URL.newtab, nil, otherPage], "A repeated activation keeps the resolved page")
        XCTAssertEqual(targets, [nil])
    }

    func testConfirmedTerminalProgramControlsPunctuationDuringTheFocusReadWithEnhancedModeOff() throws {
        let defaults = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        defer {
            for key in ["isDetectSpotlightLikeApp", "enabledTerminals", "terminalRules"] {
                defaults.set(saved?[key], forKey: key)
            }
        }
        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        preferences.update {
            $0.isEnhancedModeEnabled = false
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", forceEnglishPunctuation: true)]
        }
        let app = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_220)
        let fake = makeTapSystem()
        let service = PunctuationService(preferencesVM: preferences, tapSystem: fake.system, readCJKVRSource: { "CJKV" })
        let comma = try makeEvent()
        var firstProbe = true
        var conversions: [String?] = []
        var converting = false
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                // The activation probe finds Vim. The settled probe finds a shell in a different split.
                defer { firstProbe = false }
                return firstProbe
                    ? TerminalReading(program: TerminalProgram(key: "vim", pane: "A"), pane: "A")
                    : TerminalReading(program: nil, pane: "B")
            },
            terminalPanelFocus: .init(
                read: { _, _ in AnyCancellable {} },
                controlAttributes: { _ in .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow") }
            ),
            readContext: { app, preferences in
                // A key can arrive while the main actor is blocked reading AX focus.
                if converting {
                    XCTAssertTrue(fake.send(.keyDown, comma))
                    conversions.append((fake.converted.last ?? nil).map(self.text))
                } else {
                    conversions.append(nil)
                }
                return .from(app, preferencesVM: preferences)
            }
        ))
        let subscription = IndicatorVM.englishPunctuationPublisher(
            app: vm.punctuationContexts,
            hasRule: { service.shouldEnable(for: $0) }
        )
        .sink { decision in
            service.apply(decision)
            converting = decision.isOn
        }
        defer {
            subscription.cancel()
            service.disable()
        }
        ApplicationVMTerminalTests.waitUntil("The settled probe reads the shell") { conversions.count >= 2 }
        XCTAssertEqual(conversions, [",", nil])
        XCTAssertNil(vm.appKind?.getTerminalInfo())
    }

    func testReturningToATerminalWaitsForItsOwnProbeEvenWhenVimIsUnchanged() throws {
        let defaults = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        defer {
            for key in ["enabledTerminals", "terminalRules"] {
                defaults.set(saved?[key], forKey: key)
            }
        }

        let preferences = try ApplicationVMTerminalTests.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue, Terminal.terminalApp.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", forceEnglishPunctuation: true)]
        }
        let first = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_213)
        let second = ApplicationVMTerminalTests.FakeApp(bundleIdentifier: Terminal.terminalApp.rawValue, pid: 999_214)
        var front = first
        let probing = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        defer { resume.signal() }
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { terminal, _ in
                if terminal == .terminalApp {
                    probing.signal()
                    _ = resume.wait(timeout: .now() + 5)
                }
                return TerminalReading(program: TerminalProgram(key: "vim"), pane: nil)
            },
            terminalPanelFocus: .init(
                read: { _, _ in AnyCancellable {} },
                controlAttributes: { _ in .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow") }
            )
        ))
        let service = PunctuationService(preferencesVM: preferences)
        var targets: [pid_t?] = []
        let subscription = vm.punctuationContexts
            .map { service.shouldEnable(for: $0) ? $0.app.processIdentifier : nil }
            .removeDuplicates()
            .sink { targets.append($0) }
        defer { subscription.cancel() }

        func activate(_ app: ApplicationVMTerminalTests.FakeApp) {
            front = app
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app]
            )
        }

        ApplicationVMTerminalTests.waitUntil("Ghostty is running Vim") { preferences.terminalPrograms[.ghostty] != nil }
        XCTAssertEqual(targets, [nil, first.processIdentifier])
        var updates: [TerminalRule?] = []
        let indicator = vm.$appKind.dropFirst().sink { updates.append($0?.getTerminalInfo()?.rule) }
        defer { indicator.cancel() }

        func returnToVim(whilePending edit: () -> Void) {
            targets.removeAll()
            activate(second)
            XCTAssertEqual(probing.wait(timeout: .now() + 2), .success)
            edit()
            activate(first)

            // Both probes use the same serial queue. The last published Vim belongs to the prior activation.
            XCTAssertNil(preferences.terminalPrograms[.ghostty])
            XCTAssertEqual(vm.appKind?.getTerminalInfo()?.program.key, "vim")
            XCTAssertEqual(targets, [nil])

            resume.signal()
            ApplicationVMTerminalTests.waitUntil("Ghostty confirms the same program") { preferences.terminalPrograms[.ghostty] != nil }
            XCTAssertEqual(targets, [nil, first.processIdentifier])
        }

        var edited = try XCTUnwrap(preferences.terminalRules.first)
        edited.functionKeyMode = .functionKeys
        returnToVim { preferences.saveTerminalRule(edited) }
        XCTAssertEqual(vm.appKind?.getTerminalInfo()?.rule, edited)
        XCTAssertEqual(updates, [edited])

        returnToVim {}
        XCTAssertEqual(updates, [edited], "Reconfirming an unchanged rule must not trigger the indicator again")

        returnToVim { preferences.notifyRuntimeRulesChanged(.browser) }
        XCTAssertEqual(updates, [edited], "Editing websites does not affect a terminal")

        returnToVim {
            let app = preferences.addAppCustomization(URL(fileURLWithPath: "/Ghostty.app"), bundleId: Terminal.ghostty.rawValue)
            preferences.setHideIndicator(app, true)
        }
        XCTAssertEqual(updates, [edited, edited], "App rule edits refresh the returning program once")
    }

    func testBusyMainThreadDoesNotDelayPunctuation() throws {
        let fake = makeTapSystem()
        let service = try makeService(fake) { true }
        service.enable(for: 42)
        defer { service.disable() }

        // `send` blocks this, the main, thread until the key has been handled.
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()), "The key waited for the main thread")
        XCTAssertEqual(fake.handledOnMainThread, [false])
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [","])
    }

    func testTapFollowsTheRuledProcessAndRejectsInvalidTargets() throws {
        let fake = makeTapSystem()
        let service = try makeService(fake) { true }
        let exits = expectTapThreadExits(2, for: fake)

        service.enable(for: 42)
        service.enable(for: 42)
        XCTAssertEqual(fake.targets, [42])
        service.enable(for: 77)
        XCTAssertEqual(fake.targets, [42, 77])
        service.enable(for: 0)

        wait(for: [exits], timeout: 5)
        XCTAssertEqual(fake.targets, [42, 77])
        XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
    }

    func testSourceHeartbeatRenewsConversionAndMissedRefreshesLetKeysThrough() throws {
        let fake = makeTapSystem()
        let service = try makeService(fake) { true }
        service.enable(for: 42)
        defer { service.disable() }

        fake.advanceTime(by: 0.25)
        service.refreshInputSource()
        fake.advanceTime(by: 0.4)
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))

        // The main thread has missed two heartbeats since the last source read.
        fake.advanceTime(by: 0.1)
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [",", nil, ","])
    }

    func testKeyFromAnotherLayoutPassesThroughBeforeTheNotificationEvenWithAFreshSample() throws {
        let fake = makeTapSystem()
        var system = fake.system
        let code = UInt16(kVK_ANSI_Semicolon)
        var layout = "Russian"
        var snapshots = 0
        system.readKeys = {
            snapshots += 1
            return [code: layout == "Russian" ? ("ж", "Ж") : ("；", "：")]
        }
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: system,
            readCJKVRSource: { layout }
        )
        service.enable(for: 42)
        defer { service.disable() }

        func type(_ text: String, _ flags: CGEventFlags = []) throws {
            let key = try makeEvent(kVK_ANSI_Semicolon, flags: flags)
            let units = Array(text.utf16)
            key.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            XCTAssertTrue(fake.send(.keyDown, key))
        }

        service.refreshInputSource()
        XCTAssertEqual(snapshots, 1, "The heartbeat should reuse the same layout")
        fake.advanceTime(by: 0.1)
        try type("ж")
        try type("Ж", .maskShift)
        try type("Ж", .maskAlphaShift)
        // Switching manually to German changes the event before the TIS notification arrives.
        try type("ö")
        try type("Ö", .maskShift)
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [";", ":", ";", nil, nil])
        layout = "Chinese"
        service.refreshInputSource()
        XCTAssertEqual(snapshots, 2)
        try type("；")
        try type("：", .maskShift)
        try type("ö")
        XCTAssertEqual(fake.converted.suffix(3).map { $0.map(text) }, [";", ":", nil])
    }

    func testLayoutChangeWhileTranslatingKeysDiscardsTheInconsistentMap() throws {
        let fake = makeTapSystem()
        var system = fake.system
        var source: String? = "Russian"
        var builds = 0
        system.readKeys = {
            builds += 1
            if builds == 1 {
                source = nil // The German layout took effect before its notification.
                return [UInt16(kVK_ANSI_Semicolon): ("ö", "Ö")]
            }
            return [UInt16(kVK_ANSI_Semicolon): ("ж", "Ж")]
        }
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: system, readCJKVRSource: { source }
        )
        service.enable(for: 42)
        defer { service.disable() }

        let key = try makeEvent(kVK_ANSI_Semicolon)
        key.keyboardSetUnicodeString(stringLength: 1, unicodeString: Array("ö".utf16))
        XCTAssertTrue(fake.send(.keyDown, key))
        source = "Russian"
        service.refreshInputSource()
        key.keyboardSetUnicodeString(stringLength: 1, unicodeString: Array("ж".utf16))
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(builds, 2)
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, ";"])
    }

    func testManualLayoutSwitchDuringAStallCannotUseAnOldPunctuationSample() throws {
        let fake = makeTapSystem()
        var actualIsCJKVR = true
        var reads = 0
        let service = try makeService(fake) {
            reads += 1
            return actualIsCJKVR
        }
        service.enable(for: 42)
        defer { service.disable() }

        // macOS switched to German while the main thread was waiting for AX.
        // Its notification is still queued. The first key must retain its ö.
        actualIsCJKVR = false
        fake.advanceTime(by: 0.7)
        let key = try makeEvent(kVK_ANSI_Semicolon)
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil])
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        actualIsCJKVR = true
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, nil, ";"])
    }

    func testLayoutSampleAgesWhileTheMainThreadReadsIt() throws {
        let fake = makeTapSystem()
        var slowRead = true
        let service = try makeService(fake) {
            // A switch can happen after TIS captured the layout, before it returns.
            if slowRead { fake.advanceTime(by: 0.7) }
            return true
        }
        service.enable(for: 42)
        defer { service.disable() }

        let key = try makeEvent(kVK_ANSI_Semicolon)
        XCTAssertTrue(fake.send(.keyDown, key))
        slowRead = false
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        slowRead = true
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, ";", nil])
    }

    func testAutomaticSamplesDoNotConsumeAQueuedActivationDeadline() throws {
        let fake = makeTapSystem()
        var busy = false
        var reads = 0
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            layoutChangeInProgress: { busy },
            readCJKVRSource: {
                reads += 1
                if busy { fake.advanceTime(by: 0.35) }
                return "CJKV"
            }
        )
        let source = InputSource.getCurrentInputSource().tisInputSource
        service.enable(for: 42)
        defer { service.disable() }
        XCTAssertEqual(reads, 2)

        // The next activation starts before the previous completion is sent.
        let deadline = fake.system.now() + 0.3
        InputSourceSwitcher.selectInputSource(source, reason: "queued") { _ in
            busy = true
            return noErr
        }
        XCTAssertLessThan(fake.system.now(), deadline)
        XCTAssertEqual(reads, 2)

        // The 1 s heartbeat and a delayed system notification take this path.
        service.refreshInputSource()
        XCTAssertLessThan(fake.system.now(), deadline)
        XCTAssertEqual(reads, 2)
        busy = false
        InputSourceSwitcher.selectInputSource(source, reason: "finished") { _ in noErr }
        XCTAssertEqual(reads, 4)
    }

    func testPunctuationDoesNotReadTheTemporaryKeyboardWhileAControlShortcutIsPending() throws {
        let fake = makeTapSystem()
        let source = InputSource.getCurrentInputSource().tisInputSource
        var reads = 0
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            readCJKVRSource: {
                reads += 1
                fake.advanceTime(by: 0.35)
                return nil
            }
        )
        service.enable(for: 42)
        defer { service.disable() }
        reads = 0
        let result = InputSourceSwitcher.beginShortcutBounce(
            target: source, temporary: source, select: { _, _ in noErr }, isStillFocused: { true }
        )
        guard case let .pending(id) = result else { return XCTFail("Expected a pending return") }
        // The layout timer and system notifications both call this method.
        service.refreshInputSource()
        XCTAssertEqual(reads, 0)
        InputSourceSwitcher.cancelShortcutBounce(id)
        XCTAssertEqual(reads, 1)
    }

    func testFinishShortcutEventsChecksFocusBeforeFinishing() {
        var completions = 0
        for focused in [false, true] {
            let source = InputSource.getCurrentInputSource()
            let selectionID = InputSourceSwitcher.temporarySelection.begin(target: source, temporary: source)
            defer { InputSourceSwitcher.temporarySelection.finish(selectionID) }

            InputSourceSwitcher.finishShortcutEvents(
                isStillFocused: { focused },
                finish: { stillFocused in
                    XCTAssertEqual(stillFocused, focused)
                    if !stillFocused {
                        InputSourceSwitcher.temporarySelection.finish(selectionID)
                    }
                    completions += 1
                }
            )
            XCTAssertEqual(InputSourceSwitcher.temporarySelection.owns(selectionID), focused)
        }
        XCTAssertEqual(completions, 2)
    }

    func testPostedReturnRefreshesPunctuationBeforeTheFallbackTimer() throws {
        let fake = makeTapSystem()
        let temporary = InputSource.getCurrentInputSource()
        let target = ApplicationVMTerminalTests.OtherInputSource(tisInputSource: temporary.tisInputSource)
        var reads = 0
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            readCJKVRSource: {
                reads += 1
                return nil
            }
        )
        service.enable(for: 42)
        defer { service.disable() }
        let id = InputSourceSwitcher.temporarySelection.begin(target: target, temporary: temporary)
        defer { InputSourceSwitcher.temporarySelection.finish(id) }
        reads = 0
        _ = InputSourceSwitcher.temporarySelection.sourceForReconciliation(target)
        service.refreshInputSource()
        XCTAssertEqual(reads, 0, "The first selection is still part of the bounce")
        InputSourceSwitcher.temporarySelection.beginReturn(id, postingShortcut: true)
        _ = InputSourceSwitcher.temporarySelection.sourceForReconciliation(temporary)
        service.refreshInputSource()
        XCTAssertEqual(reads, 0)
        _ = InputSourceSwitcher.temporarySelection.sourceForReconciliation(target)
        service.refreshInputSource()
        XCTAssertEqual(reads, 1)
    }

    func testReplacingAShortcutDefersTheLayoutReadUntilTheDecision() throws {
        let fake = makeTapSystem()
        let source = InputSource.getCurrentInputSource()
        var reads = 0
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            readCJKVRSource: {
                reads += 1
                fake.advanceTime(by: 0.35)
                return nil
            }
        )
        service.enable(for: 42)
        defer { service.disable() }
        for accept in [false, true] {
            let id = InputSourceSwitcher.temporarySelection.begin(target: source, temporary: source)
            reads = 0
            let accepted = InputSourceSwitcher.replacePendingSelection(origin: .shortcut) {
                service.refreshInputSource()
                if accept {
                    InputSourceSwitcher.selectInputSource(source.tisInputSource, reason: "test", select: { _ in noErr })
                } else {
                    let result = InputSourceSwitcher.beginShortcutBounce(
                        target: source.tisInputSource, temporary: source.tisInputSource,
                        select: { _, _ in -1 }, current: { source }
                    )
                    XCTAssertEqual(result, .rejected)
                }
                XCTAssertEqual(reads, 0, "A read here can delay the first return past its deadline")
                return accept
            }
            XCTAssertEqual(accepted, accept)
            XCTAssertEqual(reads, accept ? 1 : 0)
            if !accept { InputSourceSwitcher.cancelShortcutBounce(id) }
            XCTAssertEqual(reads, 1)
        }
    }

    func testShortcutChecksFocusAndFinishesBothSelectionsBeforeReadingTheLayout() throws {
        let source = InputSource.getCurrentInputSource().tisInputSource
        for lostFocus in [false, true] {
            let fake = makeTapSystem()
            var focused = true
            var selections = 0
            var reads: [Int] = []
            let service = PunctuationService(
                preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
                tapSystem: fake.system, layoutChangeInProgress: { false },
                readCJKVRSource: {
                    if selections > 0 {
                        reads.append(selections)
                        fake.advanceTime(by: 0.35)
                        focused = false
                    }
                    return nil
                }
            )
            service.enable(for: 42)
            defer { service.disable() }
            let result = InputSourceSwitcher.beginShortcutBounce(
                target: source, temporary: source,
                select: { _, _ in
                    selections += 1
                    if lostFocus { focused = false }
                    // Refuse the temporary keyboard so no return is scheduled.
                    return selections == 1 ? noErr : -1
                },
                isStillFocused: { focused }
            )
            XCTAssertEqual(result, .selected)
            XCTAssertEqual(selections, lostFocus ? 1 : 2)
            XCTAssertEqual(reads, [selections])
        }
    }

    func testSyntheticShortcutFinishesBeforeThePunctuationLayoutRead() throws {
        let fake = makeTapSystem()
        let sample = InputSource.getCurrentInputSource()
        let manual = ApplicationVMTerminalTests.OtherInputSource(tisInputSource: sample.tisInputSource)
        var actual = sample
        var finishing = false
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system, layoutChangeInProgress: { false },
            readCJKVRSource: {
                if finishing {
                    // TIS can block while the user selects another keyboard.
                    fake.advanceTime(by: 0.35)
                    actual = manual
                }
                return nil
            }
        )
        service.enable(for: 42)
        defer { service.disable() }
        finishing = true
        var finished = false
        InputSourceSwitcher.finishSyntheticShortcut(actual) { current in
            XCTAssertEqual(current, actual, "Decide whether to retry before refreshing punctuation")
            finished = true
        }
        XCTAssertTrue(finished)
        XCTAssertEqual(actual, manual, "Refresh after finishing, even when no retry was needed")
    }

    func testLateDeliveryRefreshesPunctuationAfterTheLastQueuedSelection() throws {
        for hasReplacement in [false, true] {
            let fake = makeTapSystem()
            var queue = InputSourceSwitcher.PrivateSelectionQueue<String>()
            let request = PrivateInputSourceSelector.Request(pid: 42, data: Data(), deadline: 1)
            queue.begin(request, target: "Chinese", current: "US", origin: .shortcut)
            var source = "US"
            var reads = [String]()
            let service = PunctuationService(
                preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
                tapSystem: fake.system, layoutChangeInProgress: { queue.isBusy },
                readCJKVRSource: {
                    reads.append(source)
                    return source == "Chinese" ? source : nil
                }
            )
            service.enable(for: 42)
            defer { service.disable() }

            let wait = queue.finish(
                request, current: source, result: .failure(.transport(kCFMessagePortReceiveTimeout)),
                waitForDelivery: {}, fallback: { _ in XCTFail("Late delivery is still possible") }
            )
            InputSourceSwitcher.performSelectionAndRefreshLayout(wait)
            source = "Chinese"
            // A notification observes the selection before the queue's deadline.
            XCTAssertFalse(queue.isUnexpectedSource(source))
            service.refreshInputSource()
            XCTAssertTrue(reads.isEmpty)
            if hasReplacement {
                queue.enqueue(target: "German", current: source) { source = "German" }
            }

            let next = queue.release(request, current: source)
            if !hasReplacement { XCTAssertNil(next) }
            InputSourceSwitcher.performSelectionAndRefreshLayout(next)
            XCTAssertFalse(queue.isBusy)
            XCTAssertEqual(reads.first, hasReplacement ? "German" : "Chinese")
            XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
            XCTAssertEqual(fake.converted.map { $0.map(text) }, [hasReplacement ? nil : ","])
        }
    }

    func testTapStartingDuringDirectActivationWaitsForTheCompletedLayout() throws {
        let fake = makeTapSystem()
        var busy = true
        var reads = 0
        let service = PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            layoutChangeInProgress: { busy },
            readCJKVRSource: {
                reads += 1
                return "CJKV"
            }
        )
        let source = InputSource.getCurrentInputSource().tisInputSource
        service.enable(for: 42)
        defer { service.disable() }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        XCTAssertEqual(reads, 0)

        busy = false
        InputSourceSwitcher.selectInputSource(source, reason: "finished") { _ in noErr }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, nil, ","])
    }

    func testSwitchInvalidatesTheLayoutBeforeSelectionAndTheNextRead() throws {
        let fake = makeTapSystem()
        let key = try makeEvent(kVK_ANSI_Semicolon)
        var german = false
        let service = try makeService(fake) {
            if german {
                fake.advanceTime(by: 0.1)
                XCTAssertTrue(fake.send(.keyDown, key))
            }
            return !german
        }
        service.enable(for: 42)
        defer { service.disable() }
        XCTAssertTrue(fake.send(.keyDown, key))
        let source = InputSource.getCurrentInputSource().tisInputSource
        InputSourceSwitcher.selectInputSource(source, reason: "slow selection") { _ in
            german = true
            XCTAssertTrue(fake.send(.keyDown, key))
            return noErr
        }
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [";", nil, nil, nil])
    }

    func testNotificationDuringTheInitialLayoutReadLetsTheFirstGermanKeyThrough() throws {
        let fake = makeTapSystem()
        let key = try makeEvent(kVK_ANSI_Semicolon)
        let vm = InputSourceVM(preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM())
        var reads = 0
        let service = try makeService(fake) {
            reads += 1
            if reads == 1 {
                // TIS captured a CJKV layout, but the user switched to German before it returned.
                XCTAssertEqual(fake.targets, [42])
                vm.systemInputSourceChanged()
            }
            return true
        }
        service.enable(for: 42)
        defer { service.disable() }

        // This physical key types ö in German. No poll has run yet.
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil])

        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, ";"])
    }

    func testNotificationDuringAReadCannotRestoreThePreviousLayout() throws {
        let fake = makeTapSystem()
        let key = try makeEvent(kVK_ANSI_Semicolon)
        let vm = InputSourceVM(preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM())
        var changed = false
        let service = try makeService(fake) {
            if changed {
                // An ordinary poll can still use a fresh sample until a change arrives.
                XCTAssertTrue(fake.send(.keyDown, key))
                vm.systemInputSourceChanged()
                XCTAssertTrue(fake.send(.keyDown, key))
            }
            return true
        }
        service.enable(for: 42)
        defer { service.disable() }
        changed = true
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        changed = false
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, key))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [";", nil, nil, ";"])
    }

    func testSelectionRefreshesActualLayoutBeforeSystemNotification() throws {
        let fake = makeTapSystem()
        var actualIsCJKVR = true
        var reads = 0
        let service = try makeService(fake) {
            reads += 1
            return actualIsCJKVR
        }
        let source = InputSource.getCurrentInputSource().tisInputSource
        service.enable(for: 42)
        defer { service.disable() }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_Semicolon)))

        // Simulate a switch to German. The same physical key must now type ö.
        InputSourceSwitcher.selectInputSource(source, reason: "test") { _ in
            actualIsCJKVR = false
            return noErr
        }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_Semicolon)))

        // The same requested source can result in a different actual layout.
        InputSourceSwitcher.selectInputSource(source, reason: "test") { _ in
            actualIsCJKVR = true
            return noErr
        }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_Semicolon)))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [";", nil, ";"])

        service.disable()
        let readsWhenDisabled = reads
        InputSourceSwitcher.selectInputSource(source, reason: "test") { _ in noErr }
        XCTAssertEqual(reads, readsWhenDisabled)
    }

    func testKeysFollowTheInputSourceReadOnEnableAndRefresh() throws {
        let fake = makeTapSystem()
        var isCJKVR = false
        let service = try makeService(fake) { isCJKVR }
        service.enable(for: 42)
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))

        isCJKVR = true
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        service.disable()

        isCJKVR = false
        service.enable(for: 42)
        defer { service.disable() }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, ",", nil])
    }

    func testShiftAndShortcutsKeepTheirMeaning() throws {
        let fake = makeTapSystem()
        let service = try makeService(fake) { true }
        service.enable(for: 42)
        defer { service.disable() }

        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_4, flags: .maskShift)))
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_4)))
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(flags: .maskCommand)))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, ["$", nil, nil])
    }

    func testSystemDisabledTapIsReenabled() throws {
        let fake = makeTapSystem()
        let service = try makeService(fake) { true }
        let exits = expectTapThreadExits(1, for: fake)
        service.enable(for: 42)
        XCTAssertTrue(fake.send(.tapDisabledByTimeout, try makeEvent()))
        XCTAssertTrue(fake.send(.tapDisabledByUserInput, try makeEvent()))
        XCTAssertEqual(fake.enabledCalls, [true, true, true])

        service.disable()
        wait(for: [exits], timeout: 5)
        XCTAssertEqual(fake.enabledCalls, [true, true, true, false])
    }

    func testStoppingWhileTheTapIsBeingReenabledLeavesItDisabled() throws {
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            let recovering = DispatchSemaphore(value: 0)
            let resume = DispatchSemaphore(value: 0)
            let fake = makeTapSystem {
                recovering.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
            }
            let exits = expectTapThreadExits(1, for: fake)
            let service = try makeService(fake) { true }
            service.enable(for: 42)
            XCTAssertTrue(fake.post(type, try makeEvent()))
            XCTAssertEqual(recovering.wait(timeout: .now() + 2), .success)
            service.disable()
            resume.signal()

            wait(for: [exits], timeout: 5)
            XCTAssertEqual(fake.enabledCalls, [true, true, false])
            XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
        }
    }

    func testRepeatedEnableAndDisableEndsEveryThreadAndPort() throws {
        let cycles = 20
        let fake = makeTapSystem()
        let service = try makeService(fake) { true }
        let exits = expectTapThreadExits(cycles, for: fake)

        for cycle in 1 ... cycles {
            service.enable(for: 42)
            service.enable(for: 42)
            XCTAssertEqual(fake.ports.count, cycle, "Enabling twice must not create a second tap")
            // Every other cycle stops at once, possibly before the run loop is running.
            if cycle.isMultiple(of: 2) { XCTAssertTrue(fake.send(.keyDown, try makeEvent())) }
            service.disable()
            service.disable()
        }

        wait(for: [exits], timeout: 5)
        XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
    }

    func testReleasingAnEnabledServiceEndsItsThreadAndPort() throws {
        let fake = makeTapSystem()
        let exits = expectTapThreadExits(1, for: fake)
        var service: PunctuationService? = try makeService(fake) { true }
        service?.enable(for: 42)
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))

        service = nil

        wait(for: [exits], timeout: 5)
        XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
    }

    private func makeTapSystem(beforeReenable: @escaping @Sendable () -> Void = {}) -> FakeTapSystem {
        let fake = FakeTapSystem(beforeReenable: beforeReenable)
        addTeardownBlock { @MainActor in
            try await ApplicationVMTerminalTests.waitFor("Punctuation tap threads exit") { fake.threadsFinished }
            XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
        }
        return fake
    }

    private func makeService(_ fake: FakeTapSystem, isCJKVR: @escaping @MainActor () -> Bool) throws -> PunctuationService {
        PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            readCJKVRSource: { isCJKVR() ? "CJKV" : nil }
        )
    }

    private func expectTapThreadExits(_ count: Int, for fake: FakeTapSystem) -> XCTestExpectation {
        let exits = expectation(description: "Every tap thread exited")
        exits.expectedFulfillmentCount = count
        let observer = NotificationCenter.default.addObserver(forName: .NSThreadWillExit, object: nil, queue: nil) { _ in
            if fake.ownsThread(Thread.current) { exits.fulfill() }
        }
        addTeardownBlock { NotificationCenter.default.removeObserver(observer) }
        return exits
    }

    private func text(_ event: CGEvent) -> String {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &characters)
        return String(utf16CodeUnits: characters, count: length)
    }

    private func makeEvent(_ key: Int = kVK_ANSI_Comma, flags: CGEventFlags = []) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true))
        event.flags = flags
        return event
    }
}

/// Stands in for the window server: a plain mach port wakes the tap's run loop, which then
/// runs the tap callback the way a real event tap would. No event tap is created.
private final class FakeTapSystem: @unchecked Sendable {
    private let lock = NSLock()
    private let handled = DispatchSemaphore(value: 0)
    private let beforeReenable: @Sendable () -> Void
    private var time: TimeInterval = 0
    private var tapThreads: [Thread] = []
    private var callback: CGEventTapCallBack?
    private var refcon: UnsafeMutableRawPointer?
    private var pending: (type: CGEventType, event: CGEvent)?
    private var state = (ports: [CFMachPort](), targets: [pid_t](), enabled: [Bool](), onMain: [Bool](), converted: [CGEvent?]())

    init(beforeReenable: @escaping @Sendable () -> Void = {}) {
        self.beforeReenable = beforeReenable
    }

    func advanceTime(by interval: TimeInterval) {
        lock.withLock { time += interval }
    }

    func ownsThread(_ thread: Thread) -> Bool {
        lock.withLock { tapThreads.contains { $0 === thread } }
    }

    var threadsFinished: Bool { lock.withLock { tapThreads }.allSatisfy(\.isFinished) }
    var ports: [CFMachPort] { lock.withLock { state.ports } }
    var targets: [pid_t] { lock.withLock { state.targets } }
    var enabledCalls: [Bool] { lock.withLock { state.enabled } }
    var handledOnMainThread: [Bool] { lock.withLock { state.onMain } }
    /// The replacement for each handled event, nil when it passed through unchanged.
    var converted: [CGEvent?] { lock.withLock { state.converted } }

    var system: PunctuationTap.System {
        .init(create: { [self] pid, _, callback, refcon in
            var context = CFMachPortContext()
            context.info = Unmanaged.passUnretained(self).toOpaque()
            let port = CFMachPortCreate(nil, { _, _, _, info in
                Unmanaged<FakeTapSystem>.fromOpaque(info!).takeUnretainedValue().handle()
            }, &context, nil)!
            lock.withLock {
                self.callback = callback
                self.refcon = refcon
                state.ports.append(port)
                state.targets.append(pid)
            }
            return port
        }, setEnabled: { [self] _, enabled in
            if enabled {
                if ownsThread(Thread.current) {
                    beforeReenable()
                } else {
                    lock.withLock { tapThreads.append(Thread.current) }
                }
            }
            lock.withLock { state.enabled.append(enabled) }
        }, now: { [self] in lock.withLock { time } }, readKeys: { [:] })
    }

    /// Blocks the calling thread. False when the event was not handled in time.
    func send(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard post(type, event) else { return false }
        return handled.wait(timeout: .now() + 2) == .success
    }

    func post(_ type: CGEventType, _ event: CGEvent) -> Bool {
        lock.withLock { pending = (type, event) }
        var message = mach_msg_header_t()
        message.msgh_bits = mach_msg_bits_t(MACH_MSG_TYPE_MAKE_SEND)
        message.msgh_size = mach_msg_size_t(MemoryLayout<mach_msg_header_t>.size)
        message.msgh_remote_port = CFMachPortGetPort(ports.last)
        return mach_msg_send(&message) == KERN_SUCCESS
    }

    private func handle() {
        let (pending, callback, refcon) = lock.withLock { (self.pending, self.callback, self.refcon) }
        guard let pending, let callback else { return }
        let result = callback(OpaquePointer(bitPattern: 1)!, pending.type, pending.event, refcon)
        let isOriginal = result?.toOpaque() == Unmanaged.passUnretained(pending.event).toOpaque()
        let replacement = isOriginal ? nil : result?.takeRetainedValue()
        lock.withLock {
            state.onMain.append(Thread.isMainThread)
            state.converted.append(replacement)
        }
        handled.signal()
    }
}
