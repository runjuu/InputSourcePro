import AXSwift
import Combine
import CoreData
import KeyboardShortcuts
import SwiftUI
import XCTest
@testable import Input_Source_Pro

@MainActor
final class ApplicationVMTerminalTests: XCTestCase {
    func testRestorationRetargetsAppActivatedWhileAXStillFocusedTheTemporaryWindow() throws {
        let editor = FakeApp(bundleIdentifier: "test.editor", pid: 999_205)
        let notes = FakeApp(bundleIdentifier: "test.notes", pid: 999_206)
        let window = FakeApp(bundleIdentifier: "example.isp", pid: getpid())
        var front = editor
        var focused = editor
        var temporary = false
        let ticks = PassthroughSubject<Void, Never>()
        let restored = PassthroughSubject<Void, Never>()
        let vm = ApplicationVM(preferencesVM: try Self.inMemoryPreferencesVM(), environment: .init(
            frontmostApplication: { front },
            focusedApplication: { focused },
            runningApplications: Just([editor, notes]).eraseToAnyPublisher(),
            isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow,
            temporaryInputWindowInProgress: { temporary },
            isTemporaryInputWindowActivation: { $0 === window },
            temporaryInputWindowRestored: restored.eraseToAnyPublisher(),
            activationRechecks: { ticks.eraseToAnyPublisher() }
        ))
        var targets: [pid_t] = []
        let subscription = vm.punctuationContexts
            .map { $0.app.processIdentifier }
            .removeDuplicates()
            .sink { targets.append($0) }
        defer { subscription.cancel() }

        temporary = true
        front = notes
        focused = window
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: notes]
        )
        ticks.send(())
        XCTAssertEqual(targets, [editor.processIdentifier])

        // Notes already activated, so only the handback announces the change.
        temporary = false
        focused = notes
        restored.send(())
        XCTAssertEqual(targets, [editor.processIdentifier, notes.processIdentifier])
        XCTAssertTrue(vm.appKind?.getApp() === notes)
    }

    func testActivationRechecksWhenWorkspaceStillNamesThePreviousAppOnTheFirstTick() throws {
        let editor = FakeApp(bundleIdentifier: "test.editor", pid: 999_208)
        let notes = FakeApp(bundleIdentifier: "test.notes", pid: 999_209)
        var front = editor
        var frontReads = 0
        var focusReads = 0
        let ticks = PassthroughSubject<Void, Never>()
        let vm = ApplicationVM(preferencesVM: try Self.inMemoryPreferencesVM(), environment: .init(
            frontmostApplication: {
                frontReads += 1
                return front
            },
            focusedApplication: {
                focusReads += 1
                return front
            },
            runningApplications: Empty().eraseToAnyPublisher(),
            isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow,
            activationRechecks: { ticks.eraseToAnyPublisher() }
        ))
        var targets: [pid_t] = []
        let subscription = vm.punctuationContexts
            .map { $0.app.processIdentifier }
            .removeDuplicates()
            .sink { targets.append($0) }
        defer { subscription.cancel() }

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: notes]
        )
        let initialFocusReads = focusReads
        let initialFrontReads = frontReads
        ticks.send(())
        XCTAssertEqual(targets, [editor.processIdentifier])
        XCTAssertEqual(focusReads, initialFocusReads)

        front = notes
        ticks.send(())
        XCTAssertEqual(targets, [editor.processIdentifier, notes.processIdentifier])
        XCTAssertEqual(frontReads - initialFrontReads, 2, "Use the same Workspace sample to pick the app")
        XCTAssertEqual(focusReads - initialFocusReads, 1)
        for _ in 0 ..< 8 { ticks.send(()) }
        XCTAssertEqual(frontReads - initialFrontReads, 4, "Even skipped checks count toward the limit")
        XCTAssertEqual(focusReads - initialFocusReads, 1, "Once settled, no further AX reads are needed")
    }

    func testActivationRechecksLaggingAXFocusWithoutAnotherWindowEvent() throws {
        let editor = FakeApp(bundleIdentifier: "test.editor", pid: 999_203)
        let notes = FakeApp(bundleIdentifier: "test.notes", pid: 999_204)
        var front = editor
        var focused = editor
        var temporaryWindow = false
        var focusReads = 0
        var ticks = PassthroughSubject<Void, Never>()
        let preferences = try Self.inMemoryPreferencesVM()
        let editorRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Editor.app"), bundleId: "test.editor")
        let notesRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Notes.app"), bundleId: "test.notes")
        preferences.setForceEnglishPunctuation(editorRule, true)
        preferences.setForceEnglishPunctuation(notesRule, true)
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front },
            focusedApplication: {
                focusReads += 1
                return focused
            },
            runningApplications: Just([editor, notes]).eraseToAnyPublisher(),
            isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow,
            temporaryInputWindowInProgress: { temporaryWindow },
            activationRechecks: { ticks.eraseToAnyPublisher() }
        ))
        let punctuation = PunctuationService(preferencesVM: preferences)
        var targets: [pid_t?] = []
        let subscription = vm.punctuationContexts
            .map { punctuation.shouldEnable(for: $0) ? $0.app.processIdentifier : nil }
            .removeDuplicates()
            .sink { targets.append($0) }
        defer { subscription.cancel() }
        func activate(_ app: FakeApp) {
            front = app
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app]
            )
        }

        activate(notes)
        XCTAssertEqual(targets, [editor.processIdentifier])
        focused = notes
        ticks.send(())
        XCTAssertEqual(targets, [editor.processIdentifier, notes.processIdentifier])
        let settledReads = focusReads
        ticks.send(())
        XCTAssertEqual(focusReads, settledReads)

        focused = editor
        activate(editor)
        let matchedReads = focusReads
        ticks.send(())
        XCTAssertEqual(focusReads, matchedReads, "A matched activation needs no further AX reads")

        // AX still names the editor at 40, 80 and 120 ms, then catches up without an event.
        activate(notes)
        for _ in 0 ..< 3 { ticks.send(()) }
        XCTAssertEqual(targets.last ?? nil, editor.processIdentifier)
        focused = notes
        ticks.send(())
        XCTAssertEqual(targets.last ?? nil, notes.processIdentifier, "The tap must follow the new process even with the same rule")

        focused = editor
        activate(editor)
        activate(notes)
        let mismatchedReads = focusReads
        for _ in 0 ..< 10 { ticks.send(()) }
        XCTAssertEqual(focusReads - mismatchedReads, 4, "A lasting disagreement must stop after one late read")
        XCTAssertEqual(targets.last ?? nil, editor.processIdentifier)

        // A new activation cancels even the last outstanding check.
        activate(notes)
        for _ in 0 ..< 3 { ticks.send(()) }
        let previousTicks = ticks
        ticks = PassthroughSubject<Void, Never>()
        activate(notes)
        let currentReads = focusReads
        previousTicks.send(())
        XCTAssertEqual(focusReads, currentReads)

        for _ in 0 ..< 3 { ticks.send(()) }
        preferences.terminalPanel = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_207)
        ticks.send(())
        XCTAssertTrue(vm.appKind?.getApp() === editor, "The panel watcher handles a newly focused panel")
        preferences.terminalPanel = nil

        activate(notes)
        for _ in 0 ..< 3 { ticks.send(()) }
        temporaryWindow = true
        focused = notes
        ticks.send(())
        XCTAssertTrue(vm.appKind?.getApp() === editor, "A retry must respect a temporary input window")
    }

    func testAppRulesFollowFocusAndEditsWhileTerminalProbeIsPending() throws {
        let editor = FakeApp(bundleIdentifier: "test.editor", pid: 999_201)
        let terminal = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_202)
        let preferences = try Self.inMemoryPreferencesVM()
        let editorRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Editor.app"), bundleId: "test.editor")
        let terminalRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Ghostty.app"), bundleId: Terminal.ghostty.rawValue)
        preferences.setForceEnglishPunctuation(editorRule, true)
        preferences.setForceEnglishPunctuation(terminalRule, true)

        var front = editor
        let probing = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front },
            focusedApplication: { nil },
            runningApplications: Just([editor, terminal]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in
                probing.signal()
                _ = release.wait(timeout: .now() + 5)
                return TerminalReading(program: nil, pane: nil)
            },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        let punctuation = PunctuationService(preferencesVM: preferences)
        var targets: [pid_t?] = []
        let subscription = vm.punctuationContexts
            .map { punctuation.shouldEnable(for: $0) ? $0.app.processIdentifier : nil }
            .removeDuplicates()
            .sink { targets.append($0) }
        defer { subscription.cancel() }
        XCTAssertEqual(targets, [editor.processIdentifier])

        front = terminal
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: terminal]
        )
        XCTAssertEqual(probing.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(vm.appKind?.getApp() === editor)
        XCTAssertEqual(targets, [editor.processIdentifier, terminal.processIdentifier])

        preferences.setForceEnglishPunctuation(terminalRule, false)
        preferences.setForceEnglishPunctuation(terminalRule, true)
        XCTAssertEqual(targets, [editor.processIdentifier, terminal.processIdentifier, nil, terminal.processIdentifier])
    }

    func testEarlyShortcutWaitsForPaneIdentityAfterGracePeriod() throws {
        enum Timing { case beforeGrace, afterGrace, afterMove, afterTitle, betweenTitles }
        for (newPane, timing) in [
            ("first", Timing.beforeGrace), ("second", .beforeGrace), ("second", .afterGrace),
            ("second", .afterMove), ("second", .afterTitle),
            ("first", .betweenTitles), ("second", .betweenTitles)
        ] {
            let editor = FakeApp(bundleIdentifier: "test.editor", pid: 999_207)
            let terminal = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_208)
            let preferences = try Self.inMemoryPreferencesVM()
            var front = editor
            let probing = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
            var initial = true
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { front }, focusedApplication: { nil },
                runningApplications: Just([editor, terminal]).eraseToAnyPublisher(),
                isTerminalEnabled: { $0 == .iterm },
                probedProgram: { _, _ in
                    if initial {
                        initial = false
                        probing.signal()
                        _ = release.wait(timeout: .now() + 5)
                        return TerminalReading(program: nil, pane: "first")
                    }
                    if timing == .afterMove {
                        probing.signal()
                        _ = release.wait(timeout: .now() + 5)
                    }
                    return TerminalReading(program: nil, pane: newPane)
                },
                terminalPanelFocus: Self.standardTerminalWindow,
                terminalChanges: { _, _ in changes.eraseToAnyPublisher() }
            ))
            var updates = 0
            let subscription = vm.$appKind.dropFirst().sink { _ in updates += 1 }
            defer { subscription.cancel() }
            front = terminal
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: terminal]
            )
            XCTAssertEqual(probing.wait(timeout: .now() + 2), .success)
            let before = vm.shortcutContextRevision
            if timing == .beforeGrace { vm.noteEarlyShortcut(in: terminal) }
            Self.waitUntil("the grace timer publishes the terminal") { updates == 1 }
            XCTAssertTrue(vm.isResolvingTerminal(terminal))
            XCTAssertTrue(vm.isPublishedContext(try XCTUnwrap(vm.appKind)))
            if timing == .afterGrace { vm.noteEarlyShortcut(in: terminal) }
            if timing == .afterTitle || timing == .betweenTitles {
                // A title change may be the only signal of a pane switch.
                changes.send((terminal, .titleChanged))
                vm.noteEarlyShortcut(in: terminal)
                if timing == .betweenTitles {
                    // The first title was animated. A second signal can
                    // move focus after the press while the old read runs.
                    changes.send((terminal, .titleChanged))
                }
            }
            release.signal()
            if timing == .afterMove {
                Self.waitUntil("the replacement probe has started") { probing.wait(timeout: .now()) == .success }
                vm.noteEarlyShortcut(in: terminal)
                release.signal()
            }
            Self.waitUntil("the definitive pane is published") { updates >= 2 }
            XCTAssertFalse(vm.isResolvingTerminal(terminal))
            XCTAssertEqual(vm.shortcutContextRevision == before, timing == .afterTitle || timing == .afterMove || newPane == "first")
        }
    }

    func testHerdrWithoutAFocusReportFinishesDiscoveryAtTheGracePeriod() throws {
        try checkHerdrDiscovery(watching: false)
    }

    func testHerdrWaitsForALiveFocusReporterButCanFinishIfItStaysSilent() throws {
        try checkHerdrDiscovery(watching: true, reports: true)
        try checkHerdrDiscovery(watching: true, reports: false)
    }

    func testInitialHerdrContextStillPublishesItsPendingShortcut() throws {
        try checkHerdrDiscovery(watching: true, alreadyFrontmost: true)
    }

    private func checkHerdrDiscovery(watching: Bool, reports: Bool = false, alreadyFrontmost: Bool = false) throws {
        let terminal = FakeApp(bundleIdentifier: Terminal.herdr.rawValue, pid: 999_209)
        let preferences = try Self.inMemoryPreferencesVM()
        let editor = FakeApp(bundleIdentifier: "test.editor", pid: 999_210)
        var front = alreadyFrontmost ? terminal : editor
        var watcher = TerminalWatcher.Environment.live()
        var started = false
        var report: ((HerdrDesktop.Focus?) -> Void)?
        let deadline = PassthroughSubject<Date, Never>()
        watcher.delay = { _ in deadline.eraseToAnyPublisher() }
        watcher.herdrView = { _, send in
            started = true
            report = send
            return watching ? AnyCancellable {} : nil
        }
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front }, focusedApplication: { nil },
            runningApplications: Just([editor, terminal]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .herdr },
            probedProgram: { _, _ in
                XCTFail("Herdr needs a focus report before probing")
                return TerminalReading(program: nil, pane: nil)
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalWatcher: watcher
        ))
        var updates = 0
        let changes = vm.$appKind.dropFirst().sink { _ in updates += 1 }
        defer { changes.cancel() }
        front = terminal
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: terminal]
        )
        XCTAssertTrue(started)
        XCTAssertTrue(vm.isResolvingTerminal(terminal))
        vm.noteEarlyShortcut(in: terminal)
        Self.waitUntil("Herdr is published without a pane") {
            vm.appKind?.getApp() == terminal && vm.isPublishedContext(.normal(app: terminal, info: (nil, true)))
        }
        XCTAssertEqual(updates, 1)
        if alreadyFrontmost { return }
        if watching {
            guard vm.isResolvingTerminal(terminal) else { return XCTFail("A live reporter can still answer") }
            if reports {
                report?(.init(pane: "first", terminal: nil))
            } else {
                deadline.send(Date())
            }
            Self.waitUntil("the first report or its deadline settles the shortcut") { updates >= 2 }
        }
        XCTAssertFalse(vm.isResolvingTerminal(terminal))
    }

    func testPanelShortcutRepublishesAnEqualShellAtTheGracePeriod() throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let terminal = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_228)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.ghostty.rawValue] }
        let panel = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        var show: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        var blocked = false
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { terminal }, focusedApplication: { nil },
            runningApplications: Just([terminal]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                if lock.withLock({ blocked }) { _ = release.wait(timeout: .now() + 5) }
                return TerminalReading(program: nil, pane: nil)
            },
            terminalPanelFocus: .init(
                read: { _, reply in
                    show = reply
                    return AnyCancellable {}
                },
                controlAttributes: { _ in panel }
            )
        ))
        Self.waitUntil("The window has a shell") { !vm.isResolvingTerminal(terminal) && show != nil }
        let previous = try XCTUnwrap(vm.appKind)
        XCTAssertTrue(vm.isPublishedContext(previous))
        var updates = 0
        let subscription = vm.$appKind.dropFirst().sink { _ in updates += 1 }
        defer { subscription.cancel() }
        lock.withLock { blocked = true }
        let openPanel = try XCTUnwrap(show)
        openPanel(panel)
        XCTAssertFalse(vm.isPublishedContext(previous))
        vm.noteEarlyShortcut(in: terminal)
        Self.waitUntil("The grace timer confirms the same generic shell") { vm.isPublishedContext(previous) }
        XCTAssertTrue(vm.isResolvingTerminal(terminal))
        XCTAssertEqual(updates, 1, "The shortcut must know it may now remember the generic terminal")
        lock.withLock { blocked = false }
    }

    func testPanelChangesUseAppPunctuationUntilTheSameTerminalIsProbed() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_221)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", forceEnglishPunctuation: true)]
        }
        let appRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Ghostty.app"), bundleId: Terminal.ghostty.rawValue)
        let service = PunctuationService(preferencesVM: preferences)
        let panel = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        var program: TerminalProgram? = TerminalProgram(key: "vim")
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { ghostty }, focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: lock.withLock { program }, pane: nil) },
            terminalPanelFocus: .init(
                read: { _, reply in
                    answer = reply
                    return AnyCancellable {}
                },
                controlAttributes: { _ in panel }
            )
        ))
        var enabled: [Bool] = []
        let subscription = vm.punctuationContexts
            .map { service.shouldEnable(for: $0) }
            .removeDuplicates()
            .sink { enabled.append($0) }
        defer { subscription.cancel() }

        Self.waitUntil("Vim is active in the window") { vm.appKind?.getTerminalInfo() != nil && answer != nil }
        var keyboardUpdates = 0
        let keyboard = vm.$appKind.dropFirst().sink { _ in keyboardUpdates += 1 }
        defer { keyboard.cancel() }
        let showPanel = try XCTUnwrap(answer)
        answer = nil
        let window = try XCTUnwrap(vm.appKind)
        XCTAssertTrue(vm.isPublishedContext(window))
        showPanel(panel)
        XCTAssertTrue(vm.isResolvingTerminal(ghostty))
        XCTAssertFalse(vm.isPublishedContext(window))
        XCTAssertNil(preferences.terminalPrograms[.ghostty])
        XCTAssertEqual(vm.appKind?.getTerminalInfo()?.program.key, "vim")
        XCTAssertEqual(enabled, [false, true, false])

        Self.waitUntil("The panel confirms the same Vim rule") { preferences.terminalPrograms[.ghostty] != nil }
        XCTAssertEqual(enabled, [false, true, false, true])
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: ghostty]
        )
        let hidePanel = try XCTUnwrap(answer)
        lock.withLock { program = nil }
        hidePanel(.init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow"))
        XCTAssertEqual(vm.appKind?.getTerminalInfo()?.program.key, "vim")
        XCTAssertEqual(keyboardUpdates, 0)
        XCTAssertEqual(enabled.last, false)
        preferences.setForceEnglishPunctuation(appRule, true)
        XCTAssertEqual(enabled.last, true)
        Self.waitUntil("The window now has a shell") { vm.appKind?.getTerminalInfo() == nil }
        XCTAssertFalse(vm.isResolvingTerminal(ghostty))
        XCTAssertEqual(keyboardUpdates, 1)
        XCTAssertEqual(enabled.last, true)
    }

    func testPanelChangesLeaveTheSelectedISPWindowAlone() throws {
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_222)
        let window = FakeApp(bundleIdentifier: "example.isp", pid: getpid())
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let apps = CurrentValueSubject<[NSRunningApplication], Never>([window, ghostty])
        let vm = ApplicationVM(preferencesVM: try Self.inMemoryPreferencesVM(), environment: .init(
            frontmostApplication: { window }, focusedApplication: { nil },
            runningApplications: apps.eraseToAnyPublisher(), isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: .init(read: { _, reply in
                answer = reply
                return AnyCancellable {}
            })
        ))
        var targets: [pid_t] = []
        let subscription = vm.punctuationContexts.sink { targets.append($0.app.processIdentifier) }
        defer { subscription.cancel() }
        Self.waitUntil("The panel watcher is ready") { answer != nil }
        answer?(.init(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow"))
        XCTAssertTrue(vm.preferencesVM.terminalPanel === ghostty)
        apps.send([window])
        XCTAssertNil(vm.preferencesVM.terminalPanel)
        XCTAssertEqual(targets, [window.processIdentifier])
    }

    func testFlippingTheFrontTerminalsSwitchRebuildsItsSubscription() {
        var isEnabled = false
        let evaluations = PassthroughSubject<Void, Never>()
        var subscribed: [String] = []
        var cancelled: [String] = []

        let subscription = ApplicationVM.frontmostSubscriptions(
            applications: evaluations.prepend(()).map { "ghostty" }.eraseToAnyPublisher(),
            watchedTerminal: { _ in isEnabled ? Terminal.ghostty : nil },
            subscribe: { app, terminal -> AnyPublisher<Void, Never> in
                let label = "\(app):\(terminal?.rawValue ?? "-")"
                subscribed.append(label)
                return Empty(completeImmediately: false)
                    .handleEvents(receiveCancel: { cancelled.append(label) })
                    .eraseToAnyPublisher()
            }
        )
        .sink { _ in }
        defer { subscription.cancel() }
        let plain = "ghostty:-"
        let watched = "ghostty:\(Terminal.ghostty.rawValue)"
        XCTAssertEqual(subscribed, [plain])

        evaluations.send(())
        XCTAssertEqual(subscribed, [plain], "Same app, same switch: kept")

        isEnabled = true
        evaluations.send(())
        XCTAssertEqual(subscribed, [plain, watched])
        XCTAssertEqual(cancelled, [plain])

        evaluations.send(())
        XCTAssertEqual(subscribed.count, 2)

        isEnabled = false
        evaluations.send(())
        XCTAssertEqual(subscribed, [plain, watched, plain])
        XCTAssertEqual(cancelled, [plain, watched], "Switched off: its watch stops")
    }

    /// Each new focused pane of the terminal in front shows the indicator once,
    /// through the same path as a newly focused field; the same pane read
    /// again and a read without a pane don't.
    func testANewPaneOfTheFrontTerminalShowsTheIndicatorOnce() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_003)
        final class State: @unchecked Sendable {
            let lock = NSLock()
            var reading = TerminalReading(program: TerminalProgram(key: "claude", pane: "A"), pane: "A")
            var isEnabled = true
            var probes = 0
            var delivered = 0
        }
        let state = State()
        let environment = ApplicationVM.Environment(
            frontmostApplication: { ghostty },
            focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(),
            isTerminalEnabled: { terminal in state.lock.withLock { terminal == .ghostty && state.isEnabled } },
            probedProgram: { _, _ in
                state.lock.withLock {
                    state.probes += 1
                    return state.reading
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow
        )
        let preferencesVM = try Self.inMemoryPreferencesVM()
        preferencesVM.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = []
        }
        let applicationVM = ApplicationVM(preferencesVM: preferencesVM, environment: environment)
        var shows = 0
        var feedback = IndicatorVM.ActivationFeedback()
        let current = IndicatorVM.State(
            appKind: applicationVM.appKind, inputSource: InputSource.getCurrentInputSource(), inputSourceChangeReason: .system
        )
        let subscription = applicationVM.resolvedTerminalFocus.sink { focus in
            if feedback.resolve(focus, state: current, onFocus: true, focusedPID: ghostty.processIdentifier) != nil {
                shows += 1
            }
        }
        defer { subscription.cancel() }

        let other = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_004)
        let unrelated = applicationVM.terminalPaneFocusChanges(for: other)
            .sink { XCTFail("A different process must not lose its tracked position") }
        defer { unrelated.cancel() }

        // Each read is waited on. Flipping Ghostty's switch off and on rebuilds its watch, which probes at once.
        func read(_ key: String?, pane: String?) {
            let program = key.map { TerminalProgram(key: $0, pane: pane) }
            let (probes, delivered) = state.lock.withLock { (state.probes, state.delivered) }
            for isEnabled in [false, true] {
                state.lock.withLock {
                    state.reading = TerminalReading(program: program, pane: pane)
                    state.isEnabled = isEnabled
                }
                preferencesVM.runtimeRuleChangeNotifier.notify()
            }
            // The watch forgets the program when it is rebuilt, so a shell is not read just because
            // none is stored: wait for the probe, then for a hop queued behind its delivery.
            Self.waitUntil("the rebuilt watch probes") { state.lock.withLock { state.probes > probes } }
            TerminalProcess.queue.async {
                DispatchQueue.main.async { state.lock.withLock { state.delivered += 1 } }
            }
            Self.waitUntil("the probe's reading is delivered") { state.lock.withLock { state.delivered > delivered } }
            Self.waitUntil("\(key ?? "shell") in \(pane ?? "no pane") is read") {
                preferencesVM.terminalPrograms[.ghostty] == program
            }
        }

        Self.waitUntil("the first probe reads pane A") { preferencesVM.terminalPrograms[.ghostty]?.pane == "A" }
        XCTAssertEqual(shows, 1)

        read("vim", pane: "A")
        XCTAssertEqual(shows, 1, "Another program in the same pane is not a new pane")

        read("vim", pane: "B")
        XCTAssertEqual(shows, 2)

        read(nil, pane: nil)
        read("vim", pane: "B")
        XCTAssertEqual(shows, 2, "A read without a pane neither shows nor forgets the pane")

        read(nil, pane: "C")
        read(nil, pane: "D")
        XCTAssertEqual(shows, 4, "Two shell prompts are distinct fields even with identical rules")
    }

    func testSameProcessShellPanelShowsItsPaneAfterTheLookupResolves() throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_222)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.ghostty.rawValue] }
        let panel = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        var pane = "window"
        var windowReads = 0
        var panelReads = 0
        var validations = 0
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { ghostty }, focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    if pane == "window" { windowReads += 1 } else { panelReads += 1 }
                    return TerminalReading(program: nil, pane: pane)
                }
            },
            terminalPanelFocus: .init(
                read: { _, reply in
                    answer = reply
                    return AnyCancellable {}
                },
                controlAttributes: { _ in
                    lock.withLock {
                        validations += 1
                        return validations <= 2 ? nil : panel
                    }
                }
            ),
            terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        Self.waitUntil("The main window's initial and settled reads have run") {
            !vm.isResolvingTerminal(ghostty) && answer != nil && lock.withLock { windowReads >= 2 }
        }
        let state = IndicatorVM.State(
            appKind: vm.appKind, inputSource: InputSource.getCurrentInputSource(), inputSourceChangeReason: .system
        )
        var feedback = IndicatorVM.ActivationFeedback()
        let hints = vm.resolvedTerminalFocus.compactMap {
            feedback.resolve($0, state: state, onFocus: true, focusedPID: ghostty.processIdentifier)
        }
        var shows = 0
        var cancellations = 0
        var placements = 0
        let delayed = PassthroughSubject<Void, Never>()
        let subscription = IndicatorWindowController.scheduledActivations(
            hints.eraseToAnyPublisher(), invalidations: vm.terminalFocusInvalidated.eraseToAnyPublisher()
        )
        .map { event -> AnyPublisher<Void, Never> in
            guard !event.isJustHide else { return Empty().eraseToAnyPublisher() }
            XCTAssertFalse(vm.isResolvingTerminal(ghostty))
            shows += 1
            return delayed.handleEvents(receiveCancel: { cancellations += 1 }).eraseToAnyPublisher()
        }
        .switchToLatest()
        .sink { placements += 1 }
        defer { subscription.cancel() }

        lock.withLock { pane = "panel" }
        let showPanel = try XCTUnwrap(answer)
        answer = nil
        showPanel(panel)
        Self.waitUntil("AX could not confirm the panel twice") { lock.withLock { validations == 2 } }
        XCTAssertTrue(vm.isResolvingTerminal(ghostty))
        XCTAssertEqual(shows, 0)
        Self.waitUntil("The next regular poll still sees the same panel") { answer != nil }
        let samePanel = try XCTUnwrap(answer)
        answer = nil
        samePanel(panel)
        Self.waitUntil("The stable panel is re-probed without another focus notification") { shows == 1 }
        XCTAssertEqual(lock.withLock { panelReads }, 3)
        XCTAssertEqual(lock.withLock { validations }, 3)

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: ghostty]
        )
        let dismiss = try XCTUnwrap(answer)
        lock.withLock { pane = "window" }
        dismiss(.init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow"))
        XCTAssertTrue(vm.isResolvingTerminal(ghostty))
        XCTAssertEqual(cancellations, 1)
        delayed.send(())
        XCTAssertEqual(placements, 0, "The old panel's AX reply cannot place a hint on the window")
        Self.waitUntil("The window gets its own placement after handback") { shows == 2 }
        delayed.send(())
        XCTAssertEqual(placements, 1)
    }

    func testUnansweredPanelStopsRetryingWhenTheWindowTakesFocus() throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_227)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.ghostty.rawValue] }
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        var probes = 0
        var checks = 0
        var pane = "A"
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    return TerminalReading(program: nil, pane: pane)
                }
            },
            terminalPanelFocus: .init(
                read: { _, reply in
                    answer = reply
                    return AnyCancellable {}
                },
                controlAttributes: { _ in
                    lock.withLock { checks += 1 }
                    return nil
                }
            ),
            terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        Self.waitUntil("Both window probes have run") {
            answer != nil && !vm.isResolvingTerminal(app) && lock.withLock { probes >= 2 }
        }
        let show = try XCTUnwrap(answer)
        answer = nil
        show(.init(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow"))
        Self.waitUntil("The panel remains unresolved across retries") {
            answer != nil && lock.withLock { checks >= 2 }
        }
        XCTAssertTrue(vm.isResolvingTerminal(app))
        let dismiss = try XCTUnwrap(answer)
        lock.withLock { pane = "B" }
        dismiss(.init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow"))
        XCTAssertTrue(vm.isResolvingTerminal(app))
        var feedback = IndicatorVM.ActivationFeedback()
        feedback.supersedePendingHints(with: .capsLockChanges(true), in: vm)
        let state = IndicatorVM.State(
            appKind: vm.appKind, inputSource: InputSource.getCurrentInputSource(), inputSourceChangeReason: .system
        )
        let hints = vm.resolvedTerminalFocus.sink { focus in
            let hint = feedback.resolve(focus, state: state, onFocus: true, focusedPID: app.processIdentifier)
            XCTAssertNil(hint, "Handback must not overwrite the newer Caps Lock badge")
        }
        defer { hints.cancel() }
        Self.waitUntil("The window has its own validated reading") { !vm.isResolvingTerminal(app) }
        let settled = lock.withLock { probes }
        RunLoop.main.run(until: Date().addingTimeInterval(ApplicationVM.terminalLookupRetryDelay * 4))
        XCTAssertEqual(lock.withLock { probes }, settled, "An old retry must not probe the underlying window")
    }

    func testSlowTerminalProbeHoldsTheGenericHintUntilTheProgramIsKnown() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        enum Feedback { case none, appSwitch, keyboard, badge, badgeThenKeyboard }
        let cases: [(String?, Feedback)] = [
            (nil, .none), ("less", .none), ("vim", .none),
            ("less", .appSwitch), ("vim", .appSwitch), ("less", .keyboard), ("vim", .keyboard),
            (nil, .badge), ("less", .badge), ("vim", .badge),
            (nil, .badgeThenKeyboard), ("less", .badgeThenKeyboard), ("vim", .badgeThenKeyboard)
        ]
        for (program, intervening) in cases {
            let hidden = program == "vim"
            let onAppSwitch = intervening == .appSwitch
            let onSourceChange = intervening == .keyboard || intervening == .badgeThenKeyboard
            let onFocus = !onAppSwitch && intervening != .keyboard
            let badge = intervening == .badge || intervening == .badgeThenKeyboard
            let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_223)
            let editor = FakeApp(bundleIdentifier: "example.editor", pid: 999_224)
            let preferences = try Self.inMemoryPreferencesVM()
            preferences.update {
                $0.enabledTerminals = [Terminal.ghostty.rawValue]
                $0.terminalRules = [
                    TerminalRule(program: "vim", hideIndicator: true),
                    TerminalRule(program: "less", functionKeyModeRaw: FKeyMode.functionKeys.rawValue),
                ]
            }
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            var first = true
            var front = editor
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { front }, focusedApplication: { nil },
                runningApplications: Just([ghostty, editor]).eraseToAnyPublisher(),
                isTerminalEnabled: preferences.isTerminalEnabled,
                probedProgram: { _, _ in
                    if first {
                        first = false
                        _ = release.wait(timeout: .now() + 5)
                    }
                    return TerminalReading(program: program.map { TerminalProgram(key: $0, pane: "A") }, pane: "A")
                },
                terminalPanelFocus: Self.standardTerminalWindow
            ))
            let source = InputSource.getCurrentInputSource()
            let other = OtherInputSource(tisInputSource: source.tisInputSource)
            var state = IndicatorVM.State(appKind: vm.appKind, inputSource: source, inputSourceChangeReason: .system)
            var feedback = IndicatorVM.ActivationFeedback()
            var shows = 0
            var hides = 0
            var shownKeyboard: InputSource?
            let activations = vm.$appKind.dropFirst().sink { context in
                let previous = state
                if onAppSwitch, previous.appKind?.getApp() === editor {
                    // The generic terminal rule already selected the program's final keyboard.
                    state = .init(appKind: context, inputSource: other, inputSourceChangeReason: .appSpecified(.specified(other)))
                } else {
                    state = .init(appKind: context, inputSource: previous.inputSource, inputSourceChangeReason: .noChanges)
                }
                let event = IndicatorVM.activationEvent(
                    previous: previous, current: state, onAppSwitch: onAppSwitch, onInputFocus: onFocus,
                    onInputSourceChange: onSourceChange, hideWhenSwitchAppWithForceKeyboard: false
                )
                guard let routed = feedback.route(
                    event, previous: previous, current: state, resolving: vm.isResolvingTerminal(ghostty),
                    supersededFieldApp: vm.supersededTerminalFieldApp, functionKeys: preferences.functionKeyMode,
                    onSourceChange: onSourceChange, onFocus: onFocus, needsContext: { _ in false }, hidden: preferences.isHideIndicator
                ) else { return }
                if routed.isJustHide { hides += 1 }
                if case let .inputSourceChanges(keyboard, .system) = routed { shownKeyboard = keyboard }
                let targets = IndicatorWindowController.ActivationTargets(
                    event: routed, state: state, published: context, hidden: preferences.isHideIndicator, observe: { _ in onFocus }
                )
                guard targets.initial != nil else { return }
                if onAppSwitch {
                    guard case .appChanges(_, _, true) = routed else { return XCTFail("Missing app-switch keyboard change") }
                }
                if IndicatorWindowController.activationMode(event: routed, focusedField: targets.focus != nil) != .hide {
                    shows += 1
                }
            }
            let resolved = vm.resolvedTerminalFocus.sink { focus in
                guard let event = feedback.resolve(
                    focus, state: state, onFocus: onFocus, focusedPID: ghostty.processIdentifier
                ) else { return }
                if case let .inputSourceChanges(keyboard, .system) = event { shownKeyboard = keyboard }
                shows += 1
            }
            defer {
                activations.cancel()
                resolved.cancel()
            }
            front = ghostty
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: ghostty]
            )
            Self.waitUntil("The grace timer publishes the generic app") { vm.appKind?.getApp() === ghostty }
            XCTAssertTrue(vm.isResolvingTerminal(ghostty))
            XCTAssertEqual(shows, 0)
            if badge {
                feedback.supersedePendingHints(with: .functionKeyModeChanges(.functionKeys), in: vm)
            }
            if onSourceChange {
                let previous = state
                state = .init(appKind: vm.appKind, inputSource: other, inputSourceChangeReason: .system)
                let routed = feedback.route(
                    .inputSourceChanges(other, .system), previous: previous, current: state, resolving: true,
                    onSourceChange: true, onFocus: onFocus, needsContext: { _ in false }, hidden: preferences.isHideIndicator
                )
                XCTAssertEqual(routed?.isJustHide, true)
            }
            hides = 0
            release.signal()
            Self.waitUntil("The probe applies the program's rules") { !vm.isResolvingTerminal(ghostty) }
            XCTAssertEqual(preferences.isHideIndicator(try XCTUnwrap(vm.appKind)), hidden)
            XCTAssertEqual(vm.appKind?.getTerminalInfo()?.program.key, program)
            XCTAssertEqual(
                shows, hidden || intervening == .badge ? 0 : 1, "program=\(program ?? "shell") feedback=\(intervening)"
            )
            if badge { XCTAssertEqual(hides, hidden ? 1 : 0, "Only an exclusion dismisses this badge") }
            XCTAssertEqual(shownKeyboard, onSourceChange && !hidden ? other : nil)
        }
    }

    func testRexRemoteSessionChangesShowOnceAndRespectLocalExclusions() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let app = FakeApp(bundleIdentifier: Terminal.rex.rawValue, pid: 999_233)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.rex.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", hideIndicator: true)]
        }
        func remote(_ host: String) -> TerminalReading {
            TerminalProcess.queue.sync {
                var asksForID = true
                return TerminalProbe.rexReading(pid: app.processIdentifier, role: .textArea, description: "Terminal", ask: { _ in
                    defer { asksForID = false }
                    return asksForID ? .init(string: "\(host)/session:1") : .init(boolean: true)
                }) { _ in
                    XCTFail("A remote session cannot use the local CLI")
                    return nil
                }
            }
        }
        let shell = TerminalReading(program: nil, pane: "A", tty: "A")
        let lock = NSLock()
        var reading = shell
        var stale: TerminalReading?
        let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
        let delivered = DispatchSemaphore(value: 0)
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                // Queue behind delivery so even an unchanged shell can be checked.
                TerminalProcess.queue.async { DispatchQueue.main.async { delivered.signal() } }
                return lock.withLock {
                    defer { stale = nil }
                    return stale ?? reading
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in changes.eraseToAnyPublisher() }
        ))
        func waitForProbes() {
            for phase in ["initial", "settled"] {
                Self.waitUntil("The \(phase) probe is delivered") { delivered.wait(timeout: .now()) == .success }
            }
        }
        waitForProbes()
        let initial = vm.updateFocus(for: try XCTUnwrap(vm.appKind))
        var feedback = IndicatorVM.ActivationFeedback()
        var invalidations = 0
        let panes = vm.terminalPaneFocusChanges(for: app).sink { invalidations += 1 }
        var hints = 0
        let subscription = vm.resolvedTerminalFocus.sink { focus in
            XCTAssertTrue(focus.paneChanged)
            hints += 1
        }
        defer {
            panes.cancel()
            subscription.cancel()
        }
        func focus(
            _ next: TerminalReading, badge: Bool = false, staleFirst: Bool = false, expectedHints: Int, line: UInt = #line
        ) {
            lock.withLock {
                stale = staleFirst ? reading : nil
                reading = next
            }
            XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: false, returning: false), line: line)
            changes.send((app, .focusedUIElementChanged))
            if badge {
                feedback.supersedePendingHints(with: .functionKeyModeChanges(.functionKeys), in: vm)
            }
            waitForProbes()
            XCTAssertEqual(hints, expectedHints, line: line)
            XCTAssertNil(vm.supersededTerminalFieldApp, line: line)
        }
        focus(TerminalReading(program: nil, pane: nil), expectedHints: 0)
        focus(shell, expectedHints: 0)
        focus(remote("first"), expectedHints: 1)
        XCTAssertNil(preferences.terminalTTYs[.rex])
        XCTAssertNil(vm.appKind?.getTerminalInfo())
        XCTAssertNotEqual(vm.updateFocus(for: try XCTUnwrap(vm.appKind)), initial)
        focus(remote("second"), expectedHints: 2)
        focus(remote("third"), badge: true, expectedHints: 2)
        focus(remote("fourth"), badge: true, staleFirst: true, expectedHints: 2)
        XCTAssertEqual(invalidations, 4, "The new pane still invalidates the old caret behind the badge")
        focus(shell, expectedHints: 3)
        XCTAssertEqual(vm.updateFocus(for: try XCTUnwrap(vm.appKind)), initial)
        focus(remote("first"), expectedHints: 4)
        focus(TerminalReading(program: TerminalProgram(key: "vim", pane: "B"), pane: "B"), expectedHints: 4)
        XCTAssertTrue(preferences.isHideIndicator(try XCTUnwrap(vm.appKind)))
    }

    func testFindAndRexPaletteShowOnEntryAndReturnOnlyAfterProgramRules() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        typealias Field = IndicatorWindowController.FocusedField<Int>
        for (terminal, hasPane) in [(Terminal.ghostty, true), (.rex, true), (.rex, false)] {
            let app = FakeApp(bundleIdentifier: terminal.rawValue, pid: 999_226)
            let preferences = try Self.inMemoryPreferencesVM()
            preferences.update {
                $0.enabledTerminals = [terminal.rawValue]
                $0.terminalRules = [TerminalRule(program: "vim", hideIndicator: true)]
            }
            let lock = NSLock()
            // Rex without Automation never identifies the shell's pane.
            let shell = TerminalReading(program: nil, pane: hasPane ? "A" : nil)
            var reading = shell
            var stale: TerminalReading?
            var probes = 0
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { nil },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
                probedProgram: { _, _ in
                    lock.withLock {
                        probes += 1
                        defer { stale = nil }
                        return stale ?? reading
                    }
                },
                terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
            ))
            Self.waitUntil("The shell's initial and settled probes have run") {
                !vm.isResolvingTerminal(app) && lock.withLock { probes >= 2 }
            }
            let state = IndicatorVM.State(
                appKind: vm.appKind, inputSource: InputSource.getCurrentInputSource(), inputSourceChangeReason: .system
            )
            var feedback = IndicatorVM.ActivationFeedback()
            var shows = 0
            let hints = vm.resolvedTerminalFocus.sink { focus in
                XCTAssertFalse(focus.paneChanged)
                if feedback.resolve(focus, state: state, onFocus: true, focusedPID: app.processIdentifier) != nil {
                    shows += 1
                }
            }
            let changes = PassthroughSubject<Field, Never>()
            let watch = IndicatorWindowController.focusedInputChanges(
                apps: Just(Optional<NSRunningApplication>(app)).eraseToAnyPublisher(),
                watch: { _ in changes.eraseToAnyPublisher() }, shouldShow: vm.shouldShowFieldImmediately
            ).sink { XCTFail("A raw AX event cannot show the previous program's keyboard") }
            defer {
                hints.cancel()
                watch.cancel()
            }
            let secondary = IndicatorWindowController.isSecondaryTerminalField(
                terminal: terminal, role: terminal == .rex ? .textArea : .textField,
                subrole: terminal == .rex ? nil : .searchField,
                description: terminal == .rex ? "Command Palette Search" : nil
            )
            XCTAssertTrue(secondary)
            XCTAssertFalse(IndicatorWindowController.isSecondaryTerminalField(
                terminal: terminal, role: .textArea, subrole: nil, description: "Terminal"
            ))
            let field = Field(element: 2, isInput: true, secondary: secondary, attached: false)
            let pane = Field(element: 1, isInput: true, secondary: false, attached: false)
            changes.send(.init(element: 1, isInput: true, secondary: false, attached: true))
            func enterField() {
                if terminal == .rex, hasPane {
                    lock.withLock { reading = TerminalReading(program: nil, pane: nil, paneControlUnavailable: true) }
                }
                changes.send(field)
                changes.send(field)
            }
            enterField()
            Self.waitUntil("Entering the secondary input shows once") { shows == 1 }
            let beforeReturn = lock.withLock {
                reading = shell
                return probes
            }
            changes.send(pane)
            Self.waitUntil("Returning to the same pane shows once") { shows == 2 }
            if !hasPane {
                XCTAssertEqual(lock.withLock { probes }, beforeReturn + 2, "Rex falls back to AX after both queries fail")
            }
            enterField()
            Self.waitUntil("The field can be entered again") { shows == 3 }
            lock.withLock {
                // Clicking B from Find in A can still return A on the first read.
                if terminal == .ghostty { stale = shell }
                reading = TerminalReading(program: TerminalProgram(key: "vim", pane: "B"), pane: "B")
            }
            changes.send(pane)
            Self.waitUntil("The return to a different pane applies its exclusion") { vm.appKind.map(preferences.isHideIndicator) == true }
            XCTAssertEqual(shows, 3)
        }
    }

    func testTransientQuickTerminalMissDoesNotPublishAnUnruledShellOverVim() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_240)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", hideIndicator: true)]
        }
        let panel = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        var opening = false
        var missed = false
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    if opening && !missed {
                        missed = true
                        return TerminalReading(program: nil, pane: nil)
                    }
                    let tty = opening ? "panel" : "window"
                    return TerminalReading(program: TerminalProgram(key: "vim", pane: tty, tty: tty), pane: tty, tty: tty)
                }
            },
            terminalPanelFocus: .init(
                read: { _, reply in answer = reply; return AnyCancellable {} },
                controlAttributes: { _ in panel }
            )
        ))
        defer { TerminalProcess.queue.sync { Terminal.ghostty.setPanelFocused(false) } }
        Self.waitUntil("Vim owns the window") { vm.appKind?.getTerminalInfo()?.program.pane == "window" && answer != nil }
        let contexts = vm.$appKind.compactMap { $0 }.sink { context in
            XCTAssertTrue(preferences.isHideIndicator(context), "A transient miss must not publish the generic app")
        }
        defer { contexts.cancel() }
        lock.withLock { opening = true }
        try XCTUnwrap(answer)(panel)
        Self.waitUntil("Vim owns the panel") { vm.appKind?.getTerminalInfo()?.program.pane == "panel" }
        XCTAssertTrue(lock.withLock { missed })
    }

    func testGhosttyOrdinaryWindowsKeepFieldHintsWithoutAPaneReading() throws {
        try checkGhosttyPanelLookup(denied: true)
        try checkGhosttyPanelLookup(denied: false)
    }

    private func checkGhosttyPanelLookup(denied: Bool) throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_239)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.ghostty.rawValue] }
        let panel = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
        let lock = NSLock()
        var reading = TerminalReading(program: nil, pane: nil, automationDenied: denied)
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in lock.withLock { reading } },
            terminalPanelFocus: .init(
                read: { _, reply in answer = reply; return AnyCancellable {} },
                controlAttributes: { _ in panel }
            ),
            terminalChanges: { _, _ in changes.eraseToAnyPublisher() }
        ))
        defer { TerminalProcess.queue.sync { Terminal.ghostty.setPanelFocused(false) } }
        Self.waitUntil("The terminal cannot identify a pane") { answer != nil && !vm.isResolvingTerminal(app) }
        typealias Field = IndicatorWindowController.FocusedField<Int>
        let fields = PassthroughSubject<Field, Never>()
        var hints = 0
        let watch = IndicatorWindowController.focusedInputChanges(
            apps: Just(Optional<NSRunningApplication>(app)).eraseToAnyPublisher(),
            watch: { _ in fields.eraseToAnyPublisher() }, shouldShow: vm.shouldShowFieldImmediately
        ).sink { hints += 1 }
        let resolved = vm.resolvedTerminalFocus.sink { focus in
            if focus.fieldChanged || focus.paneChanged { hints += 1 }
        }
        defer { watch.cancel(); resolved.cancel() }
        fields.send(.init(element: 1, isInput: true, secondary: false, attached: true, inTerminalPanel: false))
        fields.send(.init(element: 2, isInput: true, secondary: false, attached: false, inTerminalPanel: false))
        XCTAssertEqual(hints, 1)
        fields.send(.init(element: 3, isInput: true, secondary: false, attached: false, inTerminalPanel: true))
        XCTAssertEqual(hints, 1, "Wait for panel confirmation")
        try XCTUnwrap(answer)(panel)
        Self.waitUntil("Panel lookup finished") { preferences.terminalPanel == app && !vm.isResolvingTerminal(app) }
        if !denied {
            XCTAssertEqual(hints, 1, "An unanswered probe cannot confirm a visible program")
            lock.withLock { reading = TerminalReading(program: nil, pane: "B", tty: "B") }
            changes.send((app, .focusedUIElementChanged))
            Self.waitUntil("The settled pane supplies the only panel hint") { preferences.terminalTTYs[.ghostty] == "B" }
            XCTAssertEqual(hints, 2)
            return
        }
        XCTAssertEqual(hints, 2, "Opening the panel shows once without Automation")

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: app]
        )
        try XCTUnwrap(answer)(.init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow"))
        Self.waitUntil("Window lookup finished") { preferences.terminalPanel == nil && !vm.isResolvingTerminal(app) }
        fields.send(.init(element: 2, isInput: true, secondary: false, attached: false, inTerminalPanel: false))
        XCTAssertEqual(hints, 3, "Dismissal and the late window field produce a single hint")
    }

    func testSplitGhosttyPanelKeepsFieldHintsAfterAKnownPane() throws {
        for order in PanelFieldOrder.allCases {
            try checkSplitPanelFieldHints(order)
        }
    }

    private enum PanelFieldOrder: CaseIterable { case beforeDetection, slowDetection, fromFind, duringLookup, afterLookup }

    private func checkSplitPanelFieldHints(_ order: PanelFieldOrder) throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_234)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.ghostty.rawValue] }
        let panel = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        let shell = TerminalReading(program: nil, pane: "A", tty: "A")
        let split = TerminalReading(program: nil, pane: nil, paneControlUnavailable: true)
        var reading = shell
        var probes = 0
        let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    return reading
                }
            },
            terminalPanelFocus: .init(
                read: { _, reply in answer = reply; return AnyCancellable {} },
                controlAttributes: { _ in panel }
            ),
            terminalChanges: { _, _ in changes.eraseToAnyPublisher() }
        ))
        defer { TerminalProcess.queue.sync { Terminal.ghostty.setPanelFocused(false) } }
        Self.waitUntil("The window has identified pane A") {
            answer != nil && preferences.terminalTTYs[.ghostty] == "A" && lock.withLock { probes >= 2 }
        }
        typealias Field = IndicatorWindowController.FocusedField<Int>
        let fields = PassthroughSubject<Field, Never>()
        var hints = 0
        let watch = IndicatorWindowController.focusedInputChanges(
            apps: Just(Optional<NSRunningApplication>(app)).eraseToAnyPublisher(),
            watch: { _ in fields.eraseToAnyPublisher() }, shouldShow: vm.shouldShowFieldImmediately
        ).sink { hints += 1 }
        let resolved = vm.resolvedTerminalFocus.sink { focus in
            XCTAssertFalse(focus.paneChanged, "The split must not erase the last identified pane")
            if focus.fieldChanged { hints += 1 }
        }
        defer { watch.cancel(); resolved.cancel() }
        fields.send(.init(element: 1, isInput: true, secondary: false, attached: true, inTerminalPanel: false))
        if order == .afterLookup {
            // The normal pane's own late field event belongs to its window.
            fields.send(.init(element: 7, isInput: true, secondary: false, attached: false, inTerminalPanel: false))
        }
        let splitField = Field(element: 4, isInput: true, secondary: false, attached: false, inTerminalPanel: true)
        if order == .fromFind {
            fields.send(.init(element: 5, isInput: true, secondary: true, attached: false, inTerminalPanel: false))
            Self.waitUntil("Window Find shows once") { hints == 1 }
            hints = 0
        }
        if order == .beforeDetection || order == .slowDetection || order == .fromFind { fields.send(splitField) }
        if order == .slowDetection {
            changes.send((app, .focusedUIElementChanged))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        lock.withLock { reading = split }
        let openPanel = try XCTUnwrap(answer)
        openPanel(panel)
        XCTAssertTrue(vm.isResolvingTerminal(app))
        if order == .duringLookup { fields.send(splitField) }
        Self.waitUntil("The split panel has no focused tty") {
            preferences.terminalPanel == app && !vm.isResolvingTerminal(app) && preferences.terminalTTYs[.ghostty] == nil
        }

        if order == .afterLookup {
            fields.send(splitField)
            // A late cross-window event must not schedule another hint.
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(hints, 1, "Opening the split panel should show once (\(order))")
        hints = 0
        let other = Field(element: 2, isInput: true, secondary: false, attached: false, inTerminalPanel: true)
        fields.send(other)
        fields.send(other)
        changes.send((app, .focusedUIElementChanged))
        Self.waitUntil("Moving between splits shows one field hint") { hints == 1 }
        fields.send(.init(element: 3, isInput: true, secondary: true, attached: false, inTerminalPanel: true))
        Self.waitUntil("Find shows once") { hints == 2 }
        let beforeReturn = lock.withLock { probes }
        fields.send(other)
        Self.waitUntil("Returning from Find settles before showing") {
            hints == 3 && lock.withLock { probes >= beforeReturn + 2 }
        }
        if order == .fromFind {
            fields.send(.init(element: 6, isInput: true, secondary: true, attached: false, inTerminalPanel: true))
            Self.waitUntil("Panel Find shows once") { hints == 4 }
            hints = 3
        }
        lock.withLock { reading = shell }
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: app]
        )
        let dismiss = try XCTUnwrap(answer)
        dismiss(.init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow"))
        XCTAssertTrue(vm.isResolvingTerminal(app))
        let windowField = Field(element: 1, isInput: true, secondary: false, attached: false, inTerminalPanel: false)
        if order != .fromFind { fields.send(windowField) }
        // The terminal's own observer receives the same AX notification.
        changes.send((app, .focusedUIElementChanged))
        Self.waitUntil("The original pane can be identified again") { preferences.terminalTTYs[.ghostty] == "A" }
        if order == .fromFind {
            fields.send(windowField)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(hints, 4, "Returning to the original window should show once (\(order))")
    }

    func testRexPaletteReturnAfterLosingAutomationWaitsForSettledFocus() throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let app = FakeApp(bundleIdentifier: Terminal.rex.rawValue, pid: 999_235)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.rex.rawValue] }
        let lock = NSLock()
        var reading = TerminalReading(program: nil, pane: "A", tty: "A")
        var probes = 0
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    return reading
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        Self.waitUntil("Rex initially has Automation access") {
            preferences.terminalTTYs[.rex] == "A" && lock.withLock { probes >= 2 }
        }
        var hints: [Int] = []
        let fields = vm.resolvedTerminalFocus.sink { focus in
            XCTAssertFalse(focus.paneChanged)
            if focus.fieldChanged { hints.append(lock.withLock { probes }) }
        }
        defer { fields.cancel() }
        lock.withLock { reading = TerminalReading(program: nil, pane: nil, paneControlUnavailable: true) }
        XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: true, returning: false))
        Self.waitUntil("The palette gets its own field hint") { hints.count == 1 }
        let beforeReturn = lock.withLock {
            reading = TerminalReading(program: nil, pane: nil)
            return probes
        }
        XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: false, returning: true))
        Self.waitUntil("The shell still gets a hint without Automation") { hints.count == 2 }
        XCTAssertEqual(hints.last, beforeReturn + 2, "One unanswered probe may still precede an excluded pane")
    }

    func testNewerFunctionKeyBadgeSupersedesAnUnfinishedFindHint() throws {
        restoreDefaultsAfterTest(["enabledTerminals"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_229)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update { $0.enabledTerminals = [Terminal.ghostty.rawValue] }
        let lock = NSLock()
        var tty = "shell"
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: nil, pane: "A", tty: lock.withLock { tty }) },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        Self.waitUntil("The shell is active") { !vm.isResolvingTerminal(app) }
        let state = IndicatorVM.State(
            appKind: vm.appKind, inputSource: InputSource.getCurrentInputSource(), inputSourceChangeReason: .system
        )
        var feedback = IndicatorVM.ActivationFeedback()
        var hints = 0
        let fields = vm.resolvedTerminalFocus.sink { focus in
            if feedback.resolve(focus, state: state, onFocus: true, focusedPID: app.processIdentifier) != nil {
                hints += 1
            }
        }
        defer { fields.cancel() }

        lock.withLock { tty = "find" }
        XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: true, returning: false))
        feedback.supersedePendingHints(with: .functionKeyModeChanges(.functionKeys), in: vm)
        Self.waitUntil("The Find probe still applies its result") { preferences.terminalTTYs[.ghostty] == "find" }
        XCTAssertEqual(hints, 0, "The old Find hint must not overwrite the badge")
        XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: false, returning: true))
        Self.waitUntil("The next field change still shows") { hints == 1 }
    }

    func testSettledFindAndPaletteProbesApplyPaneRulesAndRespectNewerBadges() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        enum Badge { case beforeProbe, duringProbe, none }
        for (terminal, hidden, badge) in [
            (Terminal.ghostty, true, Badge.beforeProbe), (.ghostty, false, .duringProbe),
            (.rex, true, .none), (.rex, false, .none), (.rex, false, .duringProbe)
        ] {
            let app = FakeApp(bundleIdentifier: terminal.rawValue, pid: 999_230)
            let preferences = try Self.inMemoryPreferencesVM()
            preferences.update {
                $0.enabledTerminals = [terminal.rawValue]
                $0.terminalRules = [TerminalRule(program: "vim", hideIndicator: true)]
            }
            let lock = NSLock()
            var probes = 0
            // Rex starts in its palette, so there is no previous pane to identify.
            var reading = terminal == .ghostty
                ? TerminalReading(program: nil, pane: "A", tty: "A")
                : TerminalReading(program: nil, pane: nil, paneControlUnavailable: true)
            var stale: TerminalReading?
            let probing = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { nil },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
                probedProgram: { _, _ in
                    let result = lock.withLock {
                        probes += 1
                        defer { stale = nil }
                        return stale ?? reading
                    }
                    if badge == .duringProbe, result.pane == "B" {
                        probing.signal()
                        _ = release.wait(timeout: .now() + 5)
                    }
                    return result
                },
                terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
            ))
            Self.waitUntil("Both activation probes have run") {
                !vm.isResolvingTerminal(app) && lock.withLock { probes >= 2 }
            }
            var feedback = IndicatorVM.ActivationFeedback()
            var hints: [Bool] = []
            let fields = vm.resolvedTerminalFocus.sink { hints.append($0.paneChanged) }
            defer { fields.cancel() }
            if terminal == .ghostty {
                XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: true, returning: false))
                Self.waitUntil("Find shows in shell A") { hints == [false] }
                hints.removeAll()
            }
            lock.withLock {
                // Ghostty still names A. Rex doesn't answer its first query.
                stale = terminal == .ghostty ? reading : TerminalReading(program: nil, pane: nil)
                let program = hidden ? TerminalProgram(key: "vim", pane: "B") : nil
                reading = TerminalReading(program: program, pane: "B", tty: "B")
            }
            XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: false, returning: true))
            if badge == .duringProbe {
                Self.waitUntil("The settled shell B probe is in flight") { probing.wait(timeout: .now()) == .success }
            }
            if badge != .none {
                feedback.supersedePendingHints(with: .functionKeyModeChanges(.functionKeys), in: vm)
            }
            release.signal()
            Self.waitUntil("The settled probe applies pane B") { preferences.terminalTTYs[terminal] == "B" }
            XCTAssertEqual(preferences.isHideIndicator(try XCTUnwrap(vm.appKind)), hidden)
            XCTAssertEqual(hints, hidden || badge != .none ? [] : [true], "\(terminal) badge=\(badge)")
        }
    }

    func testSettledProgramChangePreservesANewerBadgeOnlyForTheSameVisibleKeyboard() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_231)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [
                TerminalRule(program: "vim", forceEnglishPunctuation: true, functionKeyModeRaw: FKeyMode.functionKeys.rawValue),
                TerminalRule(program: "less", functionKeyModeRaw: FKeyMode.mediaKeys.rawValue),
                TerminalRule(program: "nano", hideIndicator: true),
            ]
        }
        let lock = NSLock()
        var probes = 0
        var reading = TerminalReading(program: TerminalProgram(key: "vim", pane: "A"), pane: "A")
        var stale: TerminalReading?
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    defer { stale = nil }
                    return stale ?? reading
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        Self.waitUntil("Both activation probes have run") {
            vm.appKind?.getTerminalInfo()?.program.pane == "A" && lock.withLock { probes >= 2 }
        }
        let source = InputSource.getCurrentInputSource()
        let other = OtherInputSource(tisInputSource: source.tisInputSource)
        var state = IndicatorVM.State(appKind: vm.appKind, inputSource: source, inputSourceChangeReason: .system)
        var feedback = IndicatorVM.ActivationFeedback()
        var events: [IndicatorVM.ActivateEvent] = []
        // Ruled panes publish appKind even if the keyboard and program name are unchanged.
        let changes = vm.$appKind.dropFirst().sink { context in
            let previous = state
            let keyboard = context?.getTerminalInfo()?.program.pane == "B" ? source : other
            state = .init(
                appKind: context, inputSource: keyboard,
                inputSourceChangeReason: keyboard == previous.inputSource ? .noChanges : .system
            )
            let event = IndicatorVM.activationEvent(
                previous: previous, current: state, onAppSwitch: false, onInputFocus: true,
                onInputSourceChange: true, hideWhenSwitchAppWithForceKeyboard: context?.getTerminalInfo()?.program.pane == "F"
            )
            if let routed = feedback.route(
                event, previous: previous, current: state, resolving: vm.isResolvingTerminal(app),
                supersededFieldApp: vm.supersededTerminalFieldApp, functionKeys: preferences.functionKeyMode,
                onSourceChange: true, onFocus: true,
                needsContext: { _ in false }, hidden: preferences.isHideIndicator
            ) { events.append(routed) }
        }
        defer { changes.cancel() }
        func returnFromFind(to pane: String, program: String, badge: Bool = true) {
            events.removeAll()
            lock.withLock {
                stale = reading
                reading = TerminalReading(program: TerminalProgram(key: program, pane: pane), pane: pane)
            }
            XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: false, returning: true))
            if badge {
                let event: IndicatorVM.ActivateEvent = pane == "F" ? .showCurrentInputSource : .functionKeyModeChanges(.functionKeys)
                feedback.supersedePendingHints(with: event, in: vm)
            }
            Self.waitUntil("The destination program is published") { vm.appKind?.getTerminalInfo()?.program.pane == pane }
        }
        returnFromFind(to: "B", program: "vim")
        XCTAssertTrue(events.isEmpty, "A late focus hint must not replace the badge")
        returnFromFind(to: "C", program: "vim")
        guard case let .inputSourceChanges(keyboard, _)? = events.first else { return XCTFail("Missing keyboard change") }
        XCTAssertEqual(keyboard, other)
        returnFromFind(to: "D", program: "vim", badge: false)
        XCTAssertEqual(events.first?.isAppChangesWithUnchangedInputSource, true)
        returnFromFind(to: "F", program: "less")
        XCTAssertTrue(events.isEmpty, "Hiding automatic hints must not cancel Display Current Input Source")
        returnFromFind(to: "G", program: "less")
        XCTAssertEqual(events.first?.isJustHide, true, "The program changes the function keys back to media keys")
        returnFromFind(to: "E", program: "nano")
        XCTAssertEqual(events.first?.isJustHide, true, "An excluded destination must dismiss the badge")
    }

    func testMissingFirstGhosttyReadAfterFindStillChecksTheDestinationExclusion() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_232)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", hideIndicator: true)]
        }
        let lock = NSLock()
        var probes = 0
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    switch probes {
                    case 1, 2: return TerminalReading(program: TerminalProgram(key: "less", pane: "A"), pane: "A")
                    case 3: return TerminalReading(program: nil, pane: nil)
                    default: return TerminalReading(program: TerminalProgram(key: "vim", pane: "B"), pane: "B")
                    }
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }
        ))
        Self.waitUntil("The unruled program is active") {
            preferences.terminalPrograms[.ghostty]?.key == "less" && lock.withLock { probes >= 2 }
        }
        let hints = vm.resolvedTerminalFocus.sink { _ in XCTFail("A missing pane cannot confirm a visible field") }
        defer { hints.cancel() }
        XCTAssertFalse(vm.shouldShowFieldImmediately(in: app, secondary: false, returning: true))
        Self.waitUntil("The settled read finds the excluded program") { vm.appKind.map(preferences.isHideIndicator) == true }
    }

    func testOrdinaryPaneChangeInvalidatesTheCaretBeforeCheckingTheNewExclusion() throws {
        restoreDefaultsAfterTest(["enabledTerminals", "terminalRules"])
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_225)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = [TerminalRule(program: "vim", hideIndicator: true)]
        }
        let lock = NSLock()
        var pane = "A"
        let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { ghostty }, focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                let focused = lock.withLock { pane }
                return TerminalReading(program: focused == "B" ? TerminalProgram(key: "vim", pane: "B") : nil, pane: focused)
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in changes.eraseToAnyPublisher() }
        ))
        Self.waitUntil("The first shell is active") { !vm.isResolvingTerminal(ghostty) }
        var invalidations = 0
        let raw = vm.terminalPaneFocusChanges(for: ghostty).sink {
            XCTAssertNil(preferences.terminalPrograms[.ghostty])
            invalidations += 1
        }
        let hints = vm.resolvedTerminalFocus.sink { _ in XCTFail("The previous shell must not show for hidden Vim") }
        defer {
            raw.cancel()
            hints.cancel()
        }
        lock.withLock { pane = "B" }
        changes.send((ghostty, .focusedUIElementChanged))
        Self.waitUntil("Vim's exclusion is active") { vm.appKind.map(preferences.isHideIndicator) == true }
        XCTAssertEqual(invalidations, 1)
    }

    func testSwitchingTerminalProcessesCannotSendPaneFocusToThePreviousProcess() async throws {
        let first = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_204)
        let second = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_205)
        var front = first
        let preferences = try Self.inMemoryPreferencesVM()
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front },
            focusedApplication: { nil },
            runningApplications: Just([first, second]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, pid in
                let pane = String(pid)
                return TerminalReading(program: TerminalProgram(key: "vim", pane: pane), pane: pane)
            },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        try await Self.waitFor("first pane") {
            preferences.terminalPrograms[.ghostty]?.pane == String(first.processIdentifier)
        }
        let previous = vm.terminalPaneFocusChanges(for: first)
            .sink { XCTFail("The previous process must not receive the new process's pane") }
        defer { previous.cancel() }

        front = second
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: second]
        )
        try await Self.waitFor("second process and pane") {
            vm.appKind?.getApp() === second
                && preferences.terminalPrograms[.ghostty]?.pane == String(second.processIdentifier)
        }
    }

    // MARK: Herdr lookups

    /// What a lookup's reads saw, from `TerminalProcess.queue`.
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]

        func count(_ pane: String) -> Int { lock.withLock { counts[pane] ?? 0 } }

        /// Counts a read of `pane`; nil (Herdr's CLI failed) for its first `failures` reads.
        func read(_ pane: String, failures: Int = 0) -> TerminalReading? {
            let count = lock.withLock {
                counts[pane, default: 0] += 1
                return counts[pane]!
            }
            return count > failures ? TerminalReading(program: TerminalProgram(key: "claude", pane: pane), pane: pane) : nil
        }
    }

    /// `hc get` failed once, the pane unchanged: read again.
    func testAHerdrLookupThatReadsNothingIsTriedAgain() {
        let reads = Reads()
        var received: [String?] = []
        var finished = false
        let subscription = ApplicationVM.retriedLookup(delay: { Just(()).eraseToAnyPublisher() }) { _ in reads.read("tA", failures: 1) }
            .sink(receiveCompletion: { _ in finished = true }, receiveValue: { received.append($0.pane) })
        defer { subscription.cancel() }
        Self.waitUntil("the second read") { finished }
        XCTAssertEqual(received, ["tA"])
        XCTAssertEqual(reads.count("tA"), 2)

        finished = false
        var lastTries: [Bool] = [] // written on `TerminalProcess.queue`, read once the lookup finished
        let never = ApplicationVM.retriedLookup(delay: { Just(()).eraseToAnyPublisher() }) {
            lastTries.append($0)
            return reads.read("tB", failures: .max)
        }
            .sink(receiveCompletion: { _ in finished = true }, receiveValue: { _ in XCTFail("Nothing to read") })
        defer { never.cancel() }
        Self.waitUntil("the last try") { finished }
        XCTAssertEqual(reads.count("tB"), ApplicationVM.terminalLookupAttempts)
        XCTAssertEqual(lastTries, [false, false, true], "The read is told which try is its last")
    }

    /// A newer pane arriving while an older one waits to retry wins, and the older one reads no more.
    func testANewerHerdrPaneEndsTheOlderOnesRetries() {
        let reads = Reads()
        let lookups = PassthroughSubject<AnyPublisher<TerminalReading, Never>, Never>()
        var received: [String?] = []
        let subscription = lookups.switchToLatest().sink { received.append($0.pane) }
        defer { subscription.cancel() }

        let retry = PassthroughSubject<Void, Never>()
        var isWaiting = false
        lookups.send(ApplicationVM.retriedLookup(delay: {
            isWaiting = true
            return retry.eraseToAnyPublisher()
        }) { _ in reads.read("tA", failures: 1) })
        Self.waitUntil("tA waits to retry") { isWaiting }

        lookups.send(ApplicationVM.retriedLookup { _ in reads.read("tB") })
        Self.waitUntil("tB is read") { received == ["tB"] }
        retry.send(())
        TerminalProcess.queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(received, ["tB"])
        XCTAssertEqual(reads.count("tA"), 1, "No retry after the newer pane")
    }

    /// The CLIs of a pane already left never run: its read, still queued, is skipped.
    func testASupersededHerdrLookupSkipsItsQueuedRead() {
        let reads = Reads()
        let release = DispatchSemaphore(value: 0)
        TerminalProcess.queue.async { release.wait() }

        let stale = ApplicationVM.retriedLookup { _ in reads.read("tA") }.sink { _ in XCTFail("Cancelled") }
        stale.cancel()
        release.signal()
        TerminalProcess.queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(reads.count("tA"), 0)
    }

    static func waitUntil(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out: \(what)", file: file, line: line) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    static func waitFor(_ what: String, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out: \(what)", file: file, line: line) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Stores Terminal Rules' preferences for one test: `terminal`'s switch on and a rule per
    /// program. They live in the test host's own defaults, so call the result to put back
    /// what was there.
    static func setTerminalPreferences(_ preferencesVM: PreferencesVM, enabled terminal: Terminal, rules programs: [String]) -> () -> Void {
        let defaults = UserDefaults.standard
        let keys = ["terminalRules", "enabledTerminals"]
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        preferencesVM.update {
            // A rule needs an installed keyboard to apply.
            let keyboard = InputSource.getCurrentInputSource().persistentIdentifier
            $0.terminalRules = programs.map { TerminalRule(program: $0, inputSourceId: keyboard) }
            $0.enabledTerminals = [terminal.rawValue]
        }
        return {
            for key in keys {
                if let value = saved[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
    }

    func testSilentRestartComparesUnruledWebsitesByHost() throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let app = FakeApp(bundleIdentifier: "example.browser", pid: 999_141)
        let keyboard = InputSource.getCurrentInputSource()
        let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/Browser.app"), bundleId: "example.browser")
        preferences.setForceKeyboard(rule, keyboard.persistentIdentifier)
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) }, terminalPanelFocus: Self.standardTerminalWindow
        ))
        func page(_ url: String, addressBar: Bool = false) -> AppKind {
            .browser(app: app, info: (nil, true, URL(string: url), nil, addressBar))
        }
        let first = "https://first.example/private?query=hidden"
        let second = "https://second.example/private"
        let focus = vm.updateFocus(for: page(first))
        XCTAssertFalse(focus.context.contains("first.example"))
        XCTAssertFalse(focus.context.contains("private"))
        XCTAssertEqual(vm.updateFocus(for: page(first, addressBar: true)), vm.updateFocus(for: page(second, addressBar: true)))
        let site = preferences.addBrowserRule(
            type: .domain, value: "first.example", sample: first, inputSourceId: keyboard.persistentIdentifier,
            hideIndicator: false, keyboardRestoreStrategy: nil
        )
        let address = AppKind.browser(app: app, info: (nil, true, URL(string: first), site, true))
        XCTAssertEqual(vm.updateFocus(for: address), vm.updateFocus(for: page(second, addressBar: true)))
        vm.preserveKeyboardAfterUpdate(focus)
        XCTAssertNil(vm.keyboardRule(for: page("https://first.example/other")))
        vm.preserveKeyboardAfterUpdate(focus)
        XCTAssertEqual(vm.keyboardRule(for: page(second))?.inputSource, keyboard)
    }

    func testSilentRestartDistinguishesAnUnsupportedPaneFromAnUnansweredProbe() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.rex.rawValue, pid: 999_142)
        let keyboard = InputSource.getCurrentInputSource()
        let tty = "/dev/ttys142"
        let unanswered = TerminalReading(program: nil, pane: nil)
        let unsupported = TerminalReading(program: nil, pane: nil, paneControlUnavailable: true)
        let samePane = TerminalReading(program: nil, pane: tty, tty: tty)
        for (answer, timeoutFirst) in [(unsupported, false), (unanswered, false), (samePane, false), (samePane, true)] {
            let preferences = try Self.inMemoryPreferencesVM()
            let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/Rex.app"), bundleId: Terminal.rex.rawValue)
            preferences.setForceKeyboard(rule, keyboard.persistentIdentifier)
            let timeout = PassthroughSubject<Void, Never>()
            let lock = NSLock()
            var probes = 0
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .rex },
                probedProgram: { _, _ in
                    lock.withLock {
                        probes += 1
                        return probes == 1 ? unanswered : answer
                    }
                },
                terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
            ))
            let previous = TerminalProgram(key: "vim", pane: tty, tty: tty)
            vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, previous, nil))))
            var rules: [InputSource] = []
            let observation = vm.$appKind.compactMap { $0 }.sink { kind in
                if let status = vm.keyboardRule(for: kind) { rules.append(status.inputSource) }
            }
            defer { observation.cancel() }

            if timeoutFirst { timeout.send(()) }
            if answer.paneControlUnavailable {
                try await Self.waitFor("the unsupported pane applies its app rule immediately") { !rules.isEmpty }
                XCTAssertEqual(lock.withLock { probes }, 2)
            } else if answer.pane != nil {
                try await Self.waitFor("the retry finds the original pane") { preferences.terminalTTYs[.rex] == tty }
                XCTAssertEqual(rules, timeoutFirst ? [keyboard] : [], "The same shell must not replay a fallback")
            } else {
                try await Self.waitFor("the unanswered probe retries") { lock.withLock { probes >= 2 } }
                XCTAssertTrue(rules.isEmpty)
            }
            if !timeoutFirst { timeout.send(()) }
            XCTAssertEqual(rules, answer.pane == nil || timeoutFirst ? [keyboard] : [], "Apply the fallback only once")
        }
    }

    func testSilentRestartWaitsForTheSavedBrowserPageToResolve() throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let browser = Browser.Safari.rawValue
        let app = FakeApp(bundleIdentifier: browser, pid: 999_149)
        let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/Safari.app"), bundleId: browser)
        let keyboard = InputSource.getCurrentInputSource()
        preferences.setForceKeyboard(rule, keyboard.persistentIdentifier)
        let timeout = PassthroughSubject<Void, Never>()
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
        ))
        let generic = AppKind.normal(app: app, info: (nil, false))
        let page = AppKind.browser(app: app, info: (nil, true, URL(string: "https://first.example/"), nil, false))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: page))
        XCTAssertNil(vm.keyboardRule(for: generic))
        let fallback = AppKind.browser(app: app, info: (nil, false, Browser.Safari.fallbackTabURL, nil, false))
        XCTAssertNil(vm.keyboardRule(for: fallback), "Safari returns its new-tab URL for an unreadable AX window")
        XCTAssertNil(vm.keyboardRule(for: page))
        timeout.send(())
        XCTAssertEqual(vm.keyboardRule(for: page)?.inputSource, keyboard)
    }

    func testSilentRestartKeepsFunctionKeyToggleOnlyOnTheSavedPageAcrossTimeout() throws {
        let app = FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_160)
        let preferences = try Self.inMemoryPreferencesVM()
        let appRule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/Safari.app"), bundleId: Browser.Safari.rawValue)
        preferences.setFunctionKeyMode(appRule, .functionKeys)
        let rule = preferences.addBrowserRule(
            type: .domain, value: "saved.example", sample: "", inputSourceId: "",
            hideIndicator: false, keyboardRestoreStrategy: nil
        )
        preferences.setBrowserRuleFunctionKeyMode(rule, .functionKeys)
        let page = AppKind.browser(app: app, info: (nil, true, URL(string: "https://saved.example/"), rule, false))
        let other = AppKind.browser(app: app, info: (nil, true, URL(string: "https://other.example/"), nil, false))
        enum Answer: CaseIterable { case samePage, differentPage, ruleEdit, defaultEdit }
        for timeoutFirst in [false, true] {
            for answer in Answer.allCases {
                var current = AppKind.browser(app: app, info: (nil, false, Browser.Safari.fallbackTabURL, nil, false))
                let pages = PassthroughSubject<NSRunningApplication, Never>()
                let timeout = PassthroughSubject<Void, Never>()
                let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                    frontmostApplication: { app }, focusedApplication: { app },
                    runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
                    probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
                    terminalPanelFocus: Self.standardTerminalWindow, readContext: { _, _ in current },
                    browserChanges: { _, _ in pages.eraseToAnyPublisher() },
                    restartFocusTimeout: { timeout.eraseToAnyPublisher() }
                ))
                let saved = vm.updateFocus(for: page)
                vm.preserveKeyboardAfterUpdate(saved)
                let keyboard = vm.$appKind.compactMap { $0 }.sink { _ = vm.keyboardRule(for: $0) }
                // After the timeout the toggle already matches the stored default.
                let defaults = CurrentValueSubject<FKeyMode, Never>(timeoutFirst ? .mediaKeys : .functionKeys)
                var live = FKeyMode.functionKeys
                var applications = 0
                let keys = IndicatorVM.watchFunctionKeyMode(
                    apps: vm.functionKeyContexts, defaults: defaults.eraseToAnyPublisher(),
                    focusBeforeUpdate: saved, resolvedFocus: { vm.isResolvingUpdateFocus(for: $0) ? nil : vm.updateFocus(for: $0) },
                    continuesToggle: vm.continuesFunctionKeyToggle, preserve: {},
                    apply: { context in
                        applications += 1
                        live = preferences.functionKeyMode(for: context)
                    }
                )
                defer { keyboard.cancel(); keys.cancel() }

                if timeoutFirst { timeout.send(()) }
                defaults.send(.mediaKeys)
                live = .mediaKeys
                vm.noteFunctionKeyToggle(live)
                if !timeoutFirst { timeout.send(()) }
                XCTAssertEqual(applications, timeoutFirst ? 1 : 0, "Only a toggle made before the deadline supersedes the fallback")
                XCTAssertEqual(live, .mediaKeys)

                if answer == .defaultEdit { defaults.send(.functionKeys) }
                current = answer == .differentPage ? other : page
                if answer == .ruleEdit {
                    preferences.notifyRuntimeRulesChanged(.browser)
                } else {
                    pages.send(app)
                }
                XCTAssertEqual(live, answer == .samePage ? .mediaKeys : .functionKeys)
                preferences.notifyRuntimeRulesChanged(.browser)
                XCTAssertEqual(live, .functionKeys, "A later rule edit must apply even on the saved page")
            }
        }
    }

    func testSilentRestartSettlesFunctionKeyToggleOnceForALateShellOrProgram() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_161)
        let tty = "/dev/ttys161"
        let editor = TerminalProgram(key: "vim", pane: tty, tty: tty)
        for program in [nil, editor] {
            let preferences = try Self.inMemoryPreferencesVM()
            let restore = Self.setTerminalPreferences(preferences, enabled: .iterm, rules: ["vim"])
            defer { restore() }
            let rule = program == nil ? nil : preferences.getTerminalRule(program: editor)
            let timeout = PassthroughSubject<Void, Never>()
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
                probedProgram: { _, _ in TerminalReading(program: program, pane: tty, tty: tty) },
                terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
            ))
            vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, editor, rule))))
            var publications = 0
            let keyboard = vm.$appKind.compactMap { $0 }.sink { context in
                publications += 1
                _ = vm.keyboardRule(for: context)
            }
            timeout.send(())
            vm.noteFunctionKeyToggle(.mediaKeys)
            var continued: [Bool] = []
            let keys = vm.functionKeyContexts.dropFirst().compactMap { $0 }.sink {
                continued.append(vm.continuesFunctionKeyToggle(for: $0, defaultMode: .mediaKeys))
            }
            defer { keyboard.cancel(); keys.cancel() }
            try await Self.waitFor("the late pane") { preferences.terminalTTYs[.iterm] == tty }
            XCTAssertEqual(continued, [true])
            XCTAssertEqual(publications, program == nil ? 2 : 3, "An unchanged shell must not replay the keyboard rule")
            XCTAssertFalse(vm.continuesFunctionKeyToggle(for: try XCTUnwrap(vm.appKind), defaultMode: .mediaKeys))
        }
    }

    func testSilentRestartDoesNotReapplyRulesAfterANewerKeyboardChoice() throws {
        for reason in [SourceReconciliationCore.CacheReason.shortcut, .observation] {
            let preferences = try Self.inMemoryPreferencesVM()
            let app = FakeApp(bundleIdentifier: Terminal.rex.rawValue, pid: 999_150)
            let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/Rex.app"), bundleId: Terminal.rex.rawValue)
            let keyboard = InputSource.getCurrentInputSource()
            preferences.setForceKeyboard(rule, keyboard.persistentIdentifier)
            let timeout = PassthroughSubject<Void, Never>()
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .rex },
                probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
                terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
            ))
            let current = try XCTUnwrap(vm.appKind)
            vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: current))
            var reapplied = 0
            let observation = vm.$appKind.dropFirst().sink { _ in reapplied += 1 }
            var resolutions = 0
            let functionKeys = vm.functionKeyContexts.dropFirst().sink { _ in resolutions += 1 }
            defer { observation.cancel(); functionKeys.cancel() }
            let manual = OtherInputSource(tisInputSource: keyboard.tisInputSource)
            vm.cacheKeyboardFor(current, keyboard: manual, reason: reason)
            timeout.send(())
            XCTAssertEqual(reapplied, 0)
            XCTAssertEqual(resolutions, 1, "Function keys must still resolve when the input source was overridden")
            XCTAssertEqual(vm.keyboardRule(for: current)?.inputSource, keyboard, "A later activation should apply normally")
        }
    }

    @MainActor
    private final class RestartKeyboard {
        typealias Core = SourceReconciliationCore
        let vm: ApplicationVM
        let request: PrivateInputSourceSelector.Request
        var queue = InputSourceSwitcher.PrivateSelectionQueue<InputSource>()
        var temporary: InputSourceSwitcher.TemporarySelection<InputSource>?
        var actual: InputSource
        var selections: [InputSource] = []
        var state: Core.Snapshot<AppKind, InputSource, Void>
        var subscription: AnyCancellable?

        init(_ vm: ApplicationVM, app: NSRunningApplication, initial: InputSource) {
            self.vm = vm
            request = .init(pid: app.processIdentifier, data: Data(), deadline: ProcessInfo.processInfo.systemUptime + 10)
            actual = initial
            state = .init(appKind: vm.appKind, inputSource: initial, inputSourceChangeReason: ())
            subscription = vm.$appKind.compactMap { $0 }.sink { [weak self] in self?.send(.appChanged($0)) }
        }

        func send(_ action: Core.Action<AppKind, InputSource>) {
            state = Core.reduce(state, action, deps: .init(
                readActual: {
                    _ = self.queue.isUnexpectedSource(self.actual)
                    let current = self.queue.sourceForReconciliation(self.actual)
                    return self.temporary?.sourceForReconciliation(current) ?? current
                },
                rule: { self.vm.keyboardRule(for: $0).map { ($0.inputSource, ()) } },
                select: { source, _, origin in
                    self.selections.append(source)
                    if origin == .shortcut, self.temporary != nil {
                        _ = self.temporary?.begin(target: source, temporary: self.actual)
                    } else if origin == .shortcut {
                        self.queue.begin(self.request, target: source, current: self.actual, origin: origin)
                    }
                    return true
                },
                cache: vm.cacheKeyboardFor,
                noChanges: (), system: (), shortcut: (),
                continuesSelection: vm.continuesKeyboardChoiceAfterUpdate,
                prepareForContextChange: { self.queue.prepareForContextChange(current: self.actual) },
                sameApplication: { $0.getApp().processIdentifier == $1.getApp().processIdentifier },
                shortcutContextRevision: { self.vm.shortcutContextRevision },
                isResolvingContext: { self.vm.isResolvingTerminal($0.getApp()) },
                isPublishedContext: vm.isPublishedContext,
                noteEarlyShortcut: { self.vm.noteEarlyShortcut(in: $0.getApp()) },
                pendingShortcut: { self.temporary?.pendingShortcut ?? self.queue.pendingShortcut }
            ))
        }

        func finish(at source: InputSource) {
            actual = source
            queue.release(request, current: source)?()
            send(.inputSourceChanged(source))
        }
    }

    func testSilentRestartTimeoutKeepsASimulatedShortcut() throws {
        try checkLateBrowserPage(simulatedShortcut: true, timeoutFirst: false)
        try checkLateBrowserPage(simulatedShortcut: true, timeoutFirst: true)
    }

    func testSilentRestartTimeoutKeepsAManualChoiceOnTheSavedPage() throws {
        try checkLateBrowserPage(simulatedShortcut: false, timeoutFirst: false)
        try checkLateBrowserPage(simulatedShortcut: false, timeoutFirst: true)
    }

    private func checkLateBrowserPage(simulatedShortcut: Bool, timeoutFirst: Bool) throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId"])
        let original = try XCTUnwrap(InputSource.sources.first)
        let requested = OtherInputSource(tisInputSource: original.tisInputSource)
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.isRestorePreviouslyUsedInputSource = false
            $0.systemWideDefaultKeyboardId = original.persistentIdentifier
        }
        let app = FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_157)
        var current = AppKind.browser(app: app, info: (nil, false, Browser.Safari.fallbackTabURL, nil, false))
        let page = AppKind.browser(app: app, info: (nil, true, URL(string: "https://saved.example/"), nil, false))
        let pages = PassthroughSubject<NSRunningApplication, Never>()
        let timeout = PassthroughSubject<Void, Never>()
        weak var activeKeyboard: RestartKeyboard?
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow, readContext: { _, _ in current },
            browserChanges: { _, _ in pages.eraseToAnyPublisher() },
            privateSelection: { activeKeyboard?.queue.status ?? .init() },
            hasPendingShortcut: { activeKeyboard?.temporary?.pendingShortcut != nil },
            restartFocusTimeout: { timeout.eraseToAnyPublisher() }
        ))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: page))
        let keyboard = RestartKeyboard(vm, app: app, initial: timeoutFirst ? requested : original)
        activeKeyboard = keyboard
        if timeoutFirst {
            timeout.send(())
            XCTAssertEqual(keyboard.selections, [original], "The fallback rule should run once at the deadline")
            keyboard.actual = original
        }
        if simulatedShortcut {
            keyboard.temporary = .init()
            keyboard.send(.switchInputSourceByShortcut(requested))
            XCTAssertEqual(keyboard.temporary?.pendingShortcut?.target, requested)
        } else {
            keyboard.actual = requested
            keyboard.send(.inputSourceChanged(requested))
        }
        if !timeoutFirst { timeout.send(()) }
        XCTAssertFalse(vm.isResolvingUpdateFocus(for: current), "Function keys must resolve at the timeout")
        var expected: [InputSource] = timeoutFirst ? [original] : []
        if simulatedShortcut { expected.append(requested) }
        XCTAssertEqual(keyboard.selections, expected)
        XCTAssertEqual(keyboard.state.inputSource, requested)

        current = page
        pages.send(app)
        XCTAssertEqual(keyboard.selections, expected, "The late page must keep the new keyboard")
        XCTAssertEqual(keyboard.state.inputSource, requested)
        XCTAssertEqual(vm.keyboardRule(for: page)?.inputSource, original, "A later activation should apply normally")
    }

    func testSilentRestartStartsANewClientPathWhenThePanelIsConfirmed() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_168)
        let preferences = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferences, enabled: .ghostty, rules: ["tmux", "vim"])
        defer {
            restore()
            TerminalProcess.queue.sync { Terminal.ghostty.setPanelFocused(false) }
        }
        let window = TerminalProgram(key: "tmux", pane: "window")
        let panel = TerminalProgram(key: "tmux", pane: "panel")
        let editor = TerminalProgram(key: "vim", pane: "inner", tty: "inner")
        let floating = TerminalPanelFocus.Attributes(isFrontmost: true, focusedWindowSubrole: "AXFloatingWindow")
        let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
        var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
        let lock = NSLock()
        var current = window
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock { TerminalReading(program: current, pane: current.pane, tty: current.tty) }
            },
            terminalPanelFocus: .init(
                read: { _, reply in answer = reply; return AnyCancellable {} },
                controlAttributes: { _ in floating }
            ),
            terminalChanges: { _, _ in changes.eraseToAnyPublisher() }
        ))
        let rule = try XCTUnwrap(preferences.getTerminalRule(program: editor))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, editor, rule))))
        let initial = OtherInputSource(tisInputSource: InputSource.getCurrentInputSource().tisInputSource)
        let keyboard = RestartKeyboard(vm, app: app, initial: initial)
        try await Self.waitFor("the window client") { answer != nil && vm.appKind?.getTerminalInfo()?.program == window }
        lock.withLock { current = panel }
        try XCTUnwrap(answer)(floating)
        try await Self.waitFor("the panel client") { vm.appKind?.getTerminalInfo()?.program == panel }
        XCTAssertTrue(vm.isResolvingUpdateFocus(for: try XCTUnwrap(vm.appKind)))
        lock.withLock { current = editor }
        changes.send((app, .focusedUIElementChanged))
        try await Self.waitFor("the saved panel editor") { vm.appKind?.getTerminalInfo()?.program == editor }
        XCTAssertTrue(keyboard.selections.isEmpty)
    }

    func testSilentRestartKeepsEarlyShortcutThroughGhosttyWindowConfirmation() async throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId"])
        let requested = try XCTUnwrap(InputSource.sources.first)
        let initial = OtherInputSource(tisInputSource: requested.tisInputSource)
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_155)
        let tty = "/dev/ttys155"
        enum Result: CaseIterable { case delivered, failed, differentPane }
        for result in Result.allCases {
            let preferences = try Self.inMemoryPreferencesVM()
            preferences.update {
                $0.isRestorePreviouslyUsedInputSource = true
                $0.systemWideDefaultKeyboardId = ""
            }
            var answer: ((TerminalPanelFocus.Attributes?) -> Void)?
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .ghostty },
                probedProgram: { _, _ in TerminalReading(program: nil, pane: tty, tty: tty) },
                terminalPanelFocus: .init(read: { _, reply in answer = reply; return AnyCancellable {} })
            ))
            let previous = TerminalProgram(key: "zsh", pane: result == .differentPane ? "/dev/ttys156" : tty)
            vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, previous, nil))))
            let keyboard = RestartKeyboard(vm, app: app, initial: initial)
            XCTAssertTrue(vm.isResolvingTerminal(app))
            keyboard.send(.switchInputSourceByShortcut(requested))
            try await Self.waitFor("the pane resolves before the panel check") {
                preferences.terminalTTYs[.ghostty] == tty && answer != nil
            }
            let context = try XCTUnwrap(vm.appKind)
            XCTAssertTrue(vm.isResolvingUpdateFocus(for: context))
            XCTAssertEqual(keyboard.selections, [requested])
            answer?(.init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow"))
            XCTAssertFalse(vm.isResolvingUpdateFocus(for: context))
            XCTAssertNil(preferences.getAppCachedKeyboard(context))
            if result == .differentPane {
                XCTAssertEqual(keyboard.selections, [requested, initial])
                XCTAssertNil(keyboard.queue.pendingShortcut)
                continue
            }
            XCTAssertEqual(keyboard.selections, [requested])
            XCTAssertEqual(keyboard.queue.pendingShortcut?.target, requested)
            keyboard.finish(at: result == .delivered ? requested : initial)
            XCTAssertEqual(keyboard.state.inputSource, result == .delivered ? requested : initial)
            XCTAssertEqual(preferences.getAppCachedKeyboard(context), result == .delivered ? requested : nil)
        }
    }

    func testSilentRestartCachesOnlyConfirmedChoicesForTheOriginalPage() throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId"])
        let requested = try XCTUnwrap(InputSource.sources.first)
        let initial = OtherInputSource(tisInputSource: requested.tisInputSource)
        let app = FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_156)
        let page = AppKind.browser(app: app, info: (nil, true, URL(string: "https://first.example/"), nil, false))
        let other = AppKind.browser(app: app, info: (nil, true, URL(string: "https://other.example/"), nil, false))
        enum Choice: CaseIterable { case manual, delivered, failed, differentPage, timeout, differentPageAfterTimeout }
        for choice in Choice.allCases {
            let preferences = try Self.inMemoryPreferencesVM()
            preferences.update {
                $0.isRestorePreviouslyUsedInputSource = true
                $0.systemWideDefaultKeyboardId = ""
            }
            var current = AppKind.browser(app: app, info: (nil, false, Browser.Safari.fallbackTabURL, nil, false))
            let pages = PassthroughSubject<NSRunningApplication, Never>()
            let timeout = PassthroughSubject<Void, Never>()
            weak var activeKeyboard: RestartKeyboard?
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
                probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
                terminalPanelFocus: Self.standardTerminalWindow,
                readContext: { _, _ in current }, browserChanges: { _, _ in pages.eraseToAnyPublisher() },
                privateSelection: { activeKeyboard?.queue.status ?? .init() },
                restartFocusTimeout: { timeout.eraseToAnyPublisher() }
            ))
            vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: page))
            let keyboard = RestartKeyboard(vm, app: app, initial: initial)
            activeKeyboard = keyboard
            if choice == .manual {
                keyboard.actual = requested
                keyboard.send(.inputSourceChanged(requested))
            } else {
                keyboard.send(.switchInputSourceByShortcut(requested))
            }
            if choice == .timeout || choice == .differentPageAfterTimeout {
                timeout.send(())
                XCTAssertEqual(keyboard.queue.pendingShortcut?.target, requested)
                XCTAssertEqual(keyboard.selections, [requested])
            }
            let changedPage = choice == .differentPage || choice == .differentPageAfterTimeout
            current = changedPage ? other : page
            pages.send(app)
            if changedPage {
                XCTAssertEqual(keyboard.selections, [requested, initial])
                XCTAssertNil(preferences.getAppCachedKeyboard(page))
                continue
            }
            XCTAssertEqual(keyboard.selections, choice == .manual ? [] : [requested])
            if choice != .manual {
                XCTAssertNil(preferences.getAppCachedKeyboard(page), "Wait for the shortcut to be confirmed")
                keyboard.finish(at: choice == .failed ? initial : requested)
            }
            XCTAssertEqual(vm.keyboardRule(for: page)?.inputSource, choice == .failed ? nil : requested)
        }
    }

    func testSilentRestartTimeoutKeepsAManualChoiceOnlyInTheSavedPane() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_158)
        let original = InputSource.getCurrentInputSource()
        let manual = OtherInputSource(tisInputSource: original.tisInputSource)
        let tty = "/dev/ttys158"
        let editor = TerminalProgram(key: "vim", pane: tty, tty: tty)
        let other = "/dev/ttys159"
        for (savedTTY, timeoutFirst) in [(tty, false), (tty, true), (other, false), (other, true)] {
            let preferences = try Self.inMemoryPreferencesVM()
            let restore = Self.setTerminalPreferences(preferences, enabled: .iterm, rules: ["vim"])
            defer { restore() }
            let rule = try XCTUnwrap(preferences.getTerminalRule(program: editor))
            let timeout = PassthroughSubject<Void, Never>()
            let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
                probedProgram: { _, _ in TerminalReading(program: editor, pane: tty, tty: tty) },
                terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
            ))
            let saved = TerminalProgram(key: "vim", pane: savedTTY, tty: savedTTY)
            vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, saved, rule))))
            let keyboard = RestartKeyboard(vm, app: app, initial: original)
            if timeoutFirst { timeout.send(()) }
            keyboard.actual = manual
            keyboard.send(.inputSourceChanged(manual))
            if !timeoutFirst { timeout.send(()) }
            try await Self.waitFor("the editor to answer after the timeout") { vm.appKind?.getTerminalInfo()?.program == editor }
            XCTAssertEqual(keyboard.selections, savedTTY == tty ? [] : [original])
            XCTAssertEqual(keyboard.state.inputSource, savedTTY == tty ? manual : original)
            XCTAssertEqual(vm.keyboardRule(for: try XCTUnwrap(vm.appKind))?.inputSource, original)
        }
    }

    func testSilentRestartKeepsAPendingShortcutWhenTheOriginalShellResolves() async throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_154)
        let tty = "/dev/ttys154"
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        let pane = TerminalProgram(key: "zsh", pane: tty, tty: tty)
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, pane, nil))))
        let actual = InputSource.getCurrentInputSource()
        let requested = OtherInputSource(tisInputSource: actual.tisInputSource)
        let keyboard = RestartKeyboard(vm, app: app, initial: actual)
        keyboard.send(.switchInputSourceByShortcut(requested))
        try await Self.waitFor("the shell resolves during the shortcut") { preferences.terminalTTYs[.iterm] == tty }
        XCTAssertEqual(keyboard.selections, [requested], "Do not queue the old input source while the shortcut is in flight")
        XCTAssertEqual(keyboard.state.inputSource, requested)
        XCTAssertEqual(keyboard.queue.pendingShortcut?.target, requested)
    }

    func testSilentRestartWaitsForTheInnerMultiplexerPane() async throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_151)
        let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/iTerm.app"), bundleId: Terminal.iterm.rawValue)
        preferences.setForceKeyboard(rule, InputSource.getCurrentInputSource().persistentIdentifier)
        let tty = "/dev/ttys151"
        let client = TerminalProgram(key: "tmux", pane: "outer")
        let inner = TerminalProgram(key: "vim", pane: tty, tty: tty)
        let lock = NSLock()
        var probes = 0
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    if probes == 1 { return TerminalReading(program: client, pane: client.pane) }
                    return TerminalReading(program: inner, pane: tty, tty: tty)
                }
            }, terminalPanelFocus: Self.standardTerminalWindow
        ))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, inner, nil))))
        var rules: [InputSource] = []
        let observation = vm.$appKind.compactMap { $0 }.sink { kind in
            if let status = vm.keyboardRule(for: kind) { rules.append(status.inputSource) }
        }
        defer { observation.cancel() }
        try await Self.waitFor("the inner pane to answer") { preferences.terminalTTYs[.iterm] == tty }
        XCTAssertTrue(rules.isEmpty, "The provisional client must not switch away from the restored keyboard")
    }

    func testSilentRestartKeepsAToggleBetweenTheOuterAndInnerPane() async throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferences, enabled: .iterm, rules: ["tmux", "vim"])
        defer { restore() }
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_162)
        let client = TerminalProgram(key: "tmux", pane: "outer")
        let tty = "/dev/ttys162"
        let editor = TerminalProgram(key: "vim", pane: tty, tty: tty)
        let rule = try XCTUnwrap(preferences.getTerminalRule(program: editor))
        let timeout = PassthroughSubject<Void, Never>()
        let lock = NSLock()
        var probes = 0
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    if probes == 1 { return TerminalReading(program: client, pane: client.pane) }
                    return TerminalReading(program: editor, pane: tty, tty: tty)
                }
            }, terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
        ))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, editor, rule))))
        var toggled = false
        let keyboard = vm.$appKind.compactMap { $0 }.sink { kind in
            _ = vm.keyboardRule(for: kind)
            if kind.getTerminalInfo()?.program == client {
                vm.noteFunctionKeyToggle(.mediaKeys)
                toggled = true
            }
        }
        defer { keyboard.cancel() }
        timeout.send(())
        try await Self.waitFor("the inner editor") { preferences.terminalTTYs[.iterm] == tty }
        XCTAssertTrue(toggled)
        XCTAssertTrue(vm.continuesFunctionKeyToggle(for: try XCTUnwrap(vm.appKind), defaultMode: .mediaKeys))
    }

    func testSilentRestartDoesNotCacheAnEditorChoiceForTheShell() async throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId"])
        let preferences = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferences, enabled: .iterm, rules: ["vim"])
        defer { restore() }
        preferences.update {
            $0.isRestorePreviouslyUsedInputSource = true
            $0.systemWideDefaultKeyboardId = ""
        }
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_163)
        let tty = "/dev/ttys163"
        let editor = TerminalProgram(key: "vim", pane: tty, tty: tty)
        let rule = try XCTUnwrap(preferences.getTerminalRule(program: editor))
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: editor, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, editor, rule))))
        let shell = try XCTUnwrap(vm.appKind)
        let manual = try XCTUnwrap(InputSource.sources.first)
        let keyboard = RestartKeyboard(vm, app: app, initial: OtherInputSource(tisInputSource: manual.tisInputSource))
        keyboard.actual = manual
        keyboard.send(.inputSourceChanged(manual))
        try await Self.waitFor("the saved editor") { vm.appKind?.getTerminalInfo()?.program == editor }
        XCTAssertEqual(keyboard.state.inputSource, manual)
        XCTAssertNil(preferences.getAppCachedKeyboard(shell))
    }

    func testSilentRestartEndsWhenAnUnresolvedClientChangesTabs() async throws {
        try await checkUnresolvedClientChange(sibling: true)
        try await checkUnresolvedClientChange(sibling: false)
    }

    private func checkUnresolvedClientChange(sibling: Bool) async throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferences, enabled: .iterm, rules: ["tmux", "zellij"])
        defer { restore() }
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_164)
        let first = TerminalProgram(key: "tmux", pane: "outer1")
        let second = sibling ? TerminalProgram(key: "zellij", pane: "inner2") : TerminalProgram(key: "tmux", pane: "outer2")
        let timeout = PassthroughSubject<Void, Never>()
        let changes = PassthroughSubject<NSRunningApplication.WatchAXOutput, Never>()
        let lock = NSLock()
        var client = first
        let nested = TerminalProgram(key: "zellij", pane: "inner")
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    let path = (client.key == "zellij" ? ["outer1"] : []) + [client.pane].compactMap { $0 }
                    return TerminalReading(program: client, pane: client.pane, clientTTYs: path)
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow, terminalChanges: { _, _ in changes.eraseToAnyPublisher() },
            restartFocusTimeout: { timeout.eraseToAnyPublisher() }
        ))
        let rule = try XCTUnwrap(preferences.getTerminalRule(program: first))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, first, rule))))
        let original = InputSource.getCurrentInputSource()
        let keyboard = RestartKeyboard(vm, app: app, initial: original)
        try await Self.waitFor("the first client") { vm.appKind?.getTerminalInfo()?.program == first }
        timeout.send(())
        vm.noteFunctionKeyToggle(.mediaKeys)
        keyboard.actual = OtherInputSource(tisInputSource: original.tisInputSource)
        keyboard.send(.inputSourceChanged(keyboard.actual))
        lock.withLock { client = nested }
        changes.send((app, .focusedUIElementChanged))
        try await Self.waitFor("the nested client") { vm.appKind?.getTerminalInfo()?.program == nested }
        XCTAssertTrue(vm.continuesFunctionKeyToggle(for: try XCTUnwrap(vm.appKind), defaultMode: .mediaKeys))
        XCTAssertTrue(keyboard.selections.isEmpty)
        lock.withLock { client = second }
        changes.send((app, .focusedUIElementChanged))
        try await Self.waitFor("the second client") { vm.appKind?.getTerminalInfo()?.program == second }
        XCTAssertFalse(vm.continuesFunctionKeyToggle(for: try XCTUnwrap(vm.appKind), defaultMode: .mediaKeys))
        XCTAssertEqual(keyboard.selections, [original])
    }

    func testSilentRestartCachesTheFallbackChoiceWhenAnUnansweredTerminalLosesFocus() async throws {
        for timedOut in [true, false] {
            try await checkFallbackCache(savedEditor: false, timedOut: timedOut)
            try await checkFallbackCache(savedEditor: true, timedOut: timedOut)
        }
    }

    private func checkFallbackCache(savedEditor: Bool, timedOut: Bool) async throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId"])
        let preferences = try Self.inMemoryPreferencesVM()
        preferences.update {
            $0.isRestorePreviouslyUsedInputSource = true
            $0.systemWideDefaultKeyboardId = ""
        }
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_165)
        let other = FakeApp(bundleIdentifier: "com.example.Other", pid: 999_166)
        let timeout = PassthroughSubject<Void, Never>()
        var front = app
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { front }, focusedApplication: { front },
            runningApplications: Just([app, other]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
        ))
        let shell = try XCTUnwrap(vm.appKind)
        let editor = TerminalProgram(key: "vim", pane: "inner")
        let saved = savedEditor ? AppKind.terminal(app: app, info: (nil, true, editor, nil)) : shell
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: saved))
        let manual = try XCTUnwrap(InputSource.sources.first)
        let keyboard = RestartKeyboard(vm, app: app, initial: OtherInputSource(tisInputSource: manual.tisInputSource))
        if timedOut { timeout.send(()) }
        keyboard.actual = manual
        keyboard.send(.inputSourceChanged(manual))
        front = other
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: other]
        )
        try await Self.waitFor("switching away from iTerm") { vm.appKind?.getApp() == other }
        XCTAssertEqual(preferences.getAppCachedKeyboard(shell), savedEditor ? nil : manual)
    }

    func testSilentRestartDoesNotPublishAProvisionalShellAsTheShortcutOwner() throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_167)
        let preferences = try Self.inMemoryPreferencesVM()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { _, _ in
                _ = release.wait(timeout: .now() + 3)
                return TerminalReading(program: nil, pane: nil)
            }, terminalPanelFocus: Self.standardTerminalWindow
        ))
        let shell = try XCTUnwrap(vm.appKind)
        let editor = TerminalProgram(key: "vim", pane: "inner")
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: .terminal(app: app, info: (nil, true, editor, nil))))
        RunLoop.main.run(until: Date().addingTimeInterval(ApplicationVM.terminalProbeGrace + 0.1))
        XCTAssertTrue(vm.isResolvingTerminal(app))
        XCTAssertFalse(vm.isPublishedContext(shell))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: shell))
        XCTAssertTrue(vm.isPublishedContext(shell))
    }

    func testSilentRestartComparesTheOuterPaneWhenTheMultiplexerNeverAnswers() async throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferences, enabled: .iterm, rules: ["tmux"])
        defer { restore() }
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_152)
        let client = TerminalProgram(key: "tmux", pane: "outer")
        let timeout = PassthroughSubject<Void, Never>()
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: client, pane: client.pane) },
            terminalPanelFocus: Self.standardTerminalWindow, restartFocusTimeout: { timeout.eraseToAnyPublisher() }
        ))
        let rule = try XCTUnwrap(preferences.getTerminalRule(program: client))
        let previous = AppKind.terminal(app: app, info: (nil, true, client, rule))
        vm.preserveKeyboardAfterUpdate(vm.updateFocus(for: previous))
        var selections = 0
        let observation = vm.$appKind.compactMap { $0 }.sink { kind in
            if vm.keyboardRule(for: kind) != nil { selections += 1 }
        }
        defer { observation.cancel() }
        try await Self.waitFor("the outer client to be published") { vm.appKind?.getTerminalInfo()?.program == client }
        timeout.send(())
        XCTAssertEqual(selections, 0, "The same client was already focused before the update")
        XCTAssertNotNil(vm.keyboardRule(for: previous), "A later activation must apply the rule")
    }

    func testSilentRestartDoesNotAttachThePreviousShellToRexSearch() async throws {
        let preferences = try Self.inMemoryPreferencesVM()
        let app = FakeApp(bundleIdentifier: Terminal.rex.rawValue, pid: 999_153)
        let tty = "/dev/ttys153"
        let lock = NSLock()
        var probes = 0
        let vm = ApplicationVM(preferencesVM: preferences, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .rex },
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    if probes == 1 { return TerminalReading(program: nil, pane: tty, tty: tty) }
                    return TerminalReading(program: nil, pane: nil, paneControlUnavailable: true)
                }
            }, terminalPanelFocus: Self.standardTerminalWindow
        ))
        let search = try XCTUnwrap(preferences.focusForSilentRestart())
        try await Self.waitFor("a shell pane to be read") { preferences.terminalTTYs[.rex] == tty }
        XCTAssertNotEqual(preferences.focusForSilentRestart(), search)
        try await Self.waitFor("Rex search to replace the shell") { preferences.terminalTTYs[.rex] == nil }
        XCTAssertEqual(preferences.focusForSilentRestart(), search)
        withExtendedLifetime(vm) {}
    }

    func testSilentRestartKeepsTheKeyboardThroughOnlyTheSameTerminalLookup() async throws {
        let restore = Self.setTerminalPreferences(try Self.inMemoryPreferencesVM(), enabled: .iterm, rules: ["nvim", "vim"])
        defer { restore() }
        let keyboard = InputSource.getCurrentInputSource()
        func launch(_ pid: pid_t, _ key: String?, _ pane: String) throws -> ApplicationVM {
            let preferences = try Self.inMemoryPreferencesVM()
            let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: pid)
            let rule = preferences.addAppCustomization(URL(fileURLWithPath: "/Applications/iTerm.app"), bundleId: Terminal.iterm.rawValue)
            preferences.setForceKeyboard(rule, keyboard.persistentIdentifier)
            let program = key.map { TerminalProgram(key: $0, pane: pane, tty: pane) }
            return ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { app },
                runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: preferences.isTerminalEnabled,
                probedProgram: { _, _ in TerminalReading(program: program, pane: pane, tty: pane) },
                terminalPanelFocus: Self.standardTerminalWindow
            ))
        }

        let pid: pid_t = 999_137
        let pane = "/dev/ttys137"
        let original = try launch(pid, "nvim", pane)
        try await Self.waitFor("the original editor") { original.appKind?.getTerminalInfo() != nil }
        let focus = try XCTUnwrap(original.preferencesVM.focusForSilentRestart())
        XCTAssertFalse(focus.context.contains(pane))
        XCTAssertFalse(focus.context.contains("nvim"))

        let cases: [(String?, String, Bool)] = [
            ("nvim", pane, true), ("nvim", "/dev/ttys138", false), ("vim", pane, false), (nil, pane, false),
        ]
        for (key, tty, keep) in cases {
            let vm = try launch(pid, key, tty)
            vm.preserveKeyboardAfterUpdate(focus)
            var rules: [InputSource?] = []
            let observation = vm.$appKind.compactMap { $0 }.sink { app in
                rules.append(vm.keyboardRule(for: app)?.inputSource)
            }
            defer { observation.cancel() }
            XCTAssertEqual(rules, [nil], "The provisional app rule must leave the actual layout alone")
            if keep {
                let manual = OtherInputSource(tisInputSource: keyboard.tisInputSource)
                vm.cacheKeyboardFor(try XCTUnwrap(vm.appKind), keyboard: manual, reason: .shortcut)
            }
            try await Self.waitFor("the first pane lookup") { vm.preferencesVM.terminalTTYs[.iterm] == tty }
            XCTAssertEqual(rules, [nil, keep ? nil : keyboard])
            let current = try XCTUnwrap(vm.appKind)
            XCTAssertEqual(vm.keyboardRule(for: current)?.inputSource, keyboard, "Later rules apply normally")
        }
        let relaunched = try launch(pid + 1, "nvim", pane)
        relaunched.preserveKeyboardAfterUpdate(focus)
        let app = try XCTUnwrap(relaunched.appKind)
        XCTAssertEqual(relaunched.keyboardRule(for: app)?.inputSource, keyboard, "A new process must apply its app rule")
    }

    /// Only a program a rule matches is a context of its own: one without a rule
    /// stays the terminal's App Rule context, so running it re-applies nothing.
    func testOnlyAProgramWithARuleIsItsOwnContext() throws {
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_005)
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: ["claude"])
        defer { restore() }
        let shell = AppKind.from(ghostty, preferencesVM: preferencesVM)
        XCTAssertNil(shell.getTerminalInfo())

        preferencesVM.terminalPrograms[.ghostty] = TerminalProgram(key: "make", pane: "A")
        let make = AppKind.from(ghostty, preferencesVM: preferencesVM)
        XCTAssertNil(make.getTerminalInfo())
        XCTAssertTrue(make.isSameAppOrWebsite(with: shell, detectAddressBar: true))
        XCTAssertEqual(make.getId(), shell.getId())

        preferencesVM.terminalPrograms[.ghostty] = TerminalProgram(key: "claude", pane: "A")
        let claude = AppKind.from(ghostty, preferencesVM: preferencesVM)
        XCTAssertEqual(claude.getTerminalInfo()?.program.key, "claude")
        XCTAssertFalse(claude.isSameAppOrWebsite(with: make, detectAddressBar: true))
        XCTAssertFalse(preferencesVM.appNeedCacheKeyboard(claude))

        // A rule whose keyboard is not installed applies nothing, so its program is no context either.
        preferencesVM.saveTerminalRule(TerminalRule(program: "nvim", inputSourceId: "com.example.not-installed"))
        preferencesVM.terminalPrograms[.ghostty] = TerminalProgram(key: "nvim", pane: "A")
        XCTAssertNil(AppKind.from(ghostty, preferencesVM: preferencesVM).getTerminalInfo())
    }

    /// A program without a rule is its own context while it controls its pane with
    /// `isp:` commands, and back in the terminal's App Rule context once it releases it.
    func testAProgramWithoutARuleIsItsOwnContextWhileItControlsItsPane() async throws {
        // The process the commands are traced back to, and its tty.
        let pid: pid_t = 999_008
        let tty = "/dev/ttys999"

        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_007)
        let htop = TerminalProgram(key: "htop", pane: tty, tty: tty)
        let environment = ApplicationVM.Environment(
            frontmostApplication: { ghostty },
            focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in TerminalReading(program: htop, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { _ in (pid, tty, 0) },
            jobState: { _, _ in .foreground }
        )
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: ["claude"])
        defer { restore() }
        let applicationVM = ApplicationVM(preferencesVM: preferencesVM, environment: environment)
        let program = { applicationVM.appKind?.getTerminalInfo()?.program }

        try await Self.waitFor("htop is read in front") {
            preferencesVM.terminalPrograms[.ghostty] == htop && applicationVM.appKind?.getApp() === ghostty
        }
        XCTAssertNil(program(), "Without a rule, htop is the terminal's App Rule context")

        let beforeCommand = applicationVM.shortcutContextRevision
        let source = InputSource.getCurrentInputSource().persistentIdentifier
        await applicationVM.receiveTerminalControl(lines: "isp:\(pid):select:\(source)\n")
        try await Self.waitFor("htop's pane becomes its own context") { program() == htop }
        XCTAssertNotEqual(applicationVM.shortcutContextRevision, beforeCommand)

        await applicationVM.receiveTerminalControl(lines: "isp:\(pid):release\n")
        try await Self.waitFor("htop's pane goes back to the terminal's context") { program() == nil }
        XCTAssertTrue(applicationVM.appKind?.getApp() === ghostty)
    }

    func testControlledShellSourcesFollowPaneFocusAndAppActivation() async throws {
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_101)
        let other = FakeApp(bundleIdentifier: "example.other", pid: 999_102)
        let firstTTY = "/dev/ttys101"
        let secondTTY = "/dev/ttys102"
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: [])
        defer { restore() }
        let firstSource = InputSource.getCurrentInputSource()
        let secondSource = InputSource.sources.first { $0 != firstSource } ?? firstSource
        preferencesVM.terminalControl.select(firstSource, on: firstTTY, writer: .init(pid: 101, startTime: 0))
        preferencesVM.terminalControl.select(secondSource, on: secondTTY, writer: .init(pid: 102, startTime: 0))

        var front: NSRunningApplication = ghostty
        // The activation probe sees the first pane. The settling probe sees the
        // second one while the same terminal subscription is still installed.
        let lock = NSLock()
        var probed = false
        let vm = ApplicationVM(preferencesVM: preferencesVM, environment: .init(
            frontmostApplication: { front },
            focusedApplication: { nil },
            runningApplications: Just([ghostty, other]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in
                let tty = lock.withLock {
                    defer { probed = true }
                    return probed ? secondTTY : firstTTY
                }
                return TerminalReading(program: nil, pane: tty, tty: tty)
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, $0 == 101 ? firstTTY : secondTTY, 0) },
            jobState: { _, _ in .foreground }
        ))

        var shells: [AppKind] = []
        let subscription = vm.$appKind.compactMap { $0 }.sink { app in
            if app.controlledShellTTY != nil { shells.append(app) }
        }
        defer { subscription.cancel() }
        try await Self.waitFor("both controlled shell panes were published") { shells.count >= 2 }
        let first = try XCTUnwrap(shells.first)
        let second = try XCTUnwrap(shells.last)
        XCTAssertEqual(first.controlledShellTTY, firstTTY)
        XCTAssertEqual(second.controlledShellTTY, secondTTY)
        XCTAssertFalse(first.isSameAppOrWebsite(with: second))
        XCTAssertEqual(preferencesVM.getAppAutoSwitchKeyboard(first)?.inputSource, firstSource)
        XCTAssertEqual(preferencesVM.getAppAutoSwitchKeyboard(second)?.inputSource, secondSource)
        XCTAssertFalse(preferencesVM.appNeedCacheKeyboard(second))

        func activate(_ app: NSRunningApplication) {
            front = app
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app]
            )
        }
        activate(other)
        try await Self.waitFor("the other app is in front") { vm.appKind?.getApp() === other }
        activate(ghostty)
        try await Self.waitFor("the same shell regained focus") { vm.appKind?.controlledShellTTY == secondTTY }
        let refocused = try XCTUnwrap(vm.appKind)
        XCTAssertEqual(preferencesVM.getAppAutoSwitchKeyboard(refocused)?.inputSource, secondSource)
        // A source notification can beat publication of the receiving app.
        front = other
        vm.cacheKeyboardFor(refocused, keyboard: firstSource)
        XCTAssertEqual(preferencesVM.terminalControl.current(on: secondTTY, in: .ghostty), secondSource)
        front = ghostty
        vm.cacheKeyboardFor(refocused, keyboard: firstSource)
        try await Self.waitFor("a manual change updates the verified shell") {
            preferencesVM.terminalControl.current(on: secondTTY, in: .ghostty) == firstSource
        }
        XCTAssertNil(preferencesVM.appKeyboardCache.retrieve(refocused))

        await vm.receiveTerminalControl(lines: "isp:102:release\n")
        try await Self.waitFor("release restored the terminal's app context") { vm.appKind?.controlledShellTTY == nil }
        XCTAssertEqual(vm.appKind?.getId(), ghostty.bundleId())
        XCTAssertTrue(preferencesVM.terminalControl.isControlled(firstTTY))

        await vm.receiveTerminalControl(lines: "isp:102:select:\(secondSource.persistentIdentifier)\n")
        try await Self.waitFor("the shell took control from the terminal's app rule") { vm.appKind?.controlledShellTTY == secondTTY }
        XCTAssertEqual(preferencesVM.terminalControl.current(on: secondTTY, in: .ghostty), secondSource)
    }

    func testOnlyConfirmedManualChangesUpdateTheVerifiedPaneBeforeItsNextPush() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_119)
        let writer = TerminalProcess.Identity(pid: 119, startTime: 0)
        let tty = "/dev/ttys119"
        let live = InputSource.getCurrentInputSource()
        let original = OtherInputSource(tisInputSource: live.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        prefs.terminalControl.select(original, on: tty, writer: writer)
        let lock = NSLock()
        var focusedTTY = tty
        var unconfirmed: InputSource?
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { _, _ in lock.withLock { TerminalReading(program: nil, pane: focusedTTY, tty: focusedTTY) } },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { live }, privateSelection: { .init(unconfirmedBaseline: unconfirmed) }
        ))
        try await Self.waitFor("the original pane has focus") { vm.appKind?.controlledShellTTY == tty }
        let originalContext = try XCTUnwrap(vm.appKind)

        vm.cacheKeyboardFor(originalContext, keyboard: live)
        unconfirmed = live
        vm.cacheKeyboardFor(originalContext, keyboard: live)
        await vm.receiveTerminalControl(lines: "isp:119:pop\n")
        XCTAssertEqual(prefs.terminalControl.current(on: tty, in: .iterm), original)

        unconfirmed = nil
        lock.withLock { focusedTTY = "/dev/ttys120" }
        vm.cacheKeyboardFor(originalContext, keyboard: live)
        await vm.receiveTerminalControl(lines: "isp:119:pop\n")
        XCTAssertEqual(prefs.terminalControl.current(on: tty, in: .iterm), original)

        lock.withLock { focusedTTY = tty }
        await vm.receiveTerminalControl(lines: "isp:119:pop\n")
        vm.cacheKeyboardFor(originalContext, keyboard: live)
        await vm.receiveTerminalControl(lines: "isp:119:push:\(live.persistentIdentifier)\n")
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer, in: .iterm), live)
    }

    func testPushReadsManualChangesButIgnoresAnUnconfirmedRestore() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_120)
        let tty = "/dev/ttys120"
        let secondTTY = "/dev/ttys121"
        let writer = TerminalProcess.Identity(pid: 120, startTime: 0)
        let secondWriter = TerminalProcess.Identity(pid: 121, startTime: 0)
        let selected = InputSource.getCurrentInputSource()
        let manual = OtherInputSource(tisInputSource: selected.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        prefs.terminalControl.select(selected, on: tty, writer: writer)
        prefs.terminalControl.select(selected, on: secondTTY, writer: secondWriter)
        let lock = NSLock()
        var focusedTTY = tty
        var unconfirmed: InputSource? = manual
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in lock.withLock { TerminalReading(program: nil, pane: focusedTTY, tty: focusedTTY) } },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, $0 == writer.pid ? tty : secondTTY, 0) }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { manual }, privateSelection: { .init(unconfirmedBaseline: unconfirmed) }
        ))
        try await Self.waitFor("the writer controls the focused shell") { vm.appKind?.controlledShellTTY == tty }
        let push = "isp:120:push:\(selected.persistentIdentifier)\n"
        let appContext = AppKind.normal(app: app, info: (nil, false))
        prefs.appKeyboardCache.save(appContext, keyboard: selected)
        vm.cacheKeyboardFor(appContext, keyboard: manual)
        XCTAssertEqual(prefs.appKeyboardCache.retrieve(appContext), selected)
        await vm.receiveTerminalControl(lines: push)
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), selected)

        // The user switched sources before ISP received the TIS notification.
        // The second push also beats the system applying the first selection.
        unconfirmed = nil
        await vm.receiveTerminalControl(lines: push + push)
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), selected)
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), manual)

        // A resumed editor must first recover its source from before Ctrl-Z.
        prefs.terminalControl.select(selected, on: tty, writer: writer)
        prefs.terminalControl.check(tty) { _, _ in .background }
        await vm.receiveTerminalControl(lines: push)
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), selected)

        // A focus-gained hook arrives before ISP discovers the other split.
        lock.withLock { focusedTTY = secondTTY }
        await vm.receiveTerminalControl(lines: "isp:121:push:\(selected.persistentIdentifier)\n")
        XCTAssertEqual(prefs.terminalControl.pop(on: secondTTY, writer: secondWriter), selected)
    }

    func testLateShortcutConfirmationFollowsOnlyTheOriginalPaneWriter() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_119)
        let tty = "/dev/ttys119"
        let writer = TerminalProcess.Identity(pid: 119, startTime: 0)
        let original = InputSource.getCurrentInputSource()
        let shortcut = OtherInputSource(tisInputSource: original.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        prefs.terminalControl.select(original, on: tty, writer: writer)
        var focused = true
        var observed = original
        var unconfirmed: InputSource?
        let lock = NSLock()
        var readTTY: () -> String? = { tty }
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in
                let pane = lock.withLock { readTTY }()
                return TerminalReading(program: nil, pane: pane, tty: pane)
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { pid, _ in pid == 121 ? .background : .foreground },
            inputSourceForReconciliation: { observed },
            privateSelection: { .init(unconfirmedShortcut: unconfirmed) },
            hasKeyboardFocus: { _ in focused }
        ))
        try await Self.waitFor("the writer controls the focused shell") { vm.appKind?.controlledShellTTY == tty }
        let context = try XCTUnwrap(vm.appKind)
        enum Event: CaseIterable { case confirmed, anotherShortcut, command, replacement, otherWriterRelease, missedCommand }
        var published: [InputSource] = []
        let contexts = vm.$appKind.dropFirst().compactMap { app in
            app.flatMap { prefs.getAppAutoSwitchKeyboard($0)?.inputSource }
        }.sink { published.append($0) }
        defer { contexts.cancel() }
        for event in Event.allCases {
            prefs.terminalControl.select(original, on: tty, writer: writer)
            focused = true
            observed = shortcut
            vm.cacheKeyboardFor(context, keyboard: shortcut, reason: .shortcut)
            try await Self.waitFor("the shortcut was verified for this writer") {
                prefs.terminalControl.current(on: tty, in: .iterm) == shortcut
            }
            observed = original
            unconfirmed = shortcut
            vm.cacheKeyboardFor(context, keyboard: original)
            XCTAssertEqual(prefs.terminalControl.current(on: tty, in: .iterm), original)

            focused = false
            switch event {
            case .confirmed, .anotherShortcut:
                break
            case .command, .missedCommand:
                if event == .missedCommand {
                    focused = true
                    lock.withLock { readTTY = { nil } }
                }
                await vm.receiveTerminalControl(lines: "isp:119:select:\(original.persistentIdentifier)\n")
                lock.withLock { readTTY = { tty } }
            case .otherWriterRelease:
                await vm.receiveTerminalControl(lines: "isp:121:release\n")
            case .replacement:
                let replacement = TerminalProcess.Identity(pid: 120, startTime: 0)
                prefs.terminalControl.select(original, on: tty, writer: replacement)
            }
            observed = shortcut
            unconfirmed = nil
            published.removeAll()
            vm.cacheKeyboardFor(context, keyboard: shortcut, reason: event == .anotherShortcut ? .shortcut : .observation)
            if event == .missedCommand {
                try await Self.waitFor("the pane rechecks its command") { !published.isEmpty }
                XCTAssertEqual(published.first, original)
            }
            let shouldConfirm = event == .confirmed || event == .otherWriterRelease
            XCTAssertEqual(prefs.terminalControl.current(on: tty, in: .iterm), shouldConfirm ? shortcut : original, "\(event)")
        }

        focused = true
        prefs.terminalControl.select(original, on: tty, writer: writer)
        vm.cacheKeyboardFor(context, keyboard: shortcut, reason: .shortcut)
        observed = original
        unconfirmed = shortcut
        vm.cacheKeyboardFor(context, keyboard: original)
        observed = shortcut
        unconfirmed = nil
        try await Self.waitFor("the shortcut arrived during pane verification") {
            prefs.terminalControl.current(on: tty, in: .iterm) == shortcut
        }

        prefs.terminalControl.select(original, on: tty, writer: writer)
        let started = expectation(description: "the pane lookup is in flight")
        let resume = DispatchSemaphore(value: 0)
        lock.withLock {
            readTTY = {
                started.fulfill()
                _ = resume.wait(timeout: .now() + 5)
                return tty
            }
        }
        vm.cacheKeyboardFor(context, keyboard: shortcut, reason: .shortcut)
        await fulfillment(of: [started], timeout: 5)
        observed = original
        unconfirmed = shortcut
        vm.cacheKeyboardFor(context, keyboard: original)
        observed = shortcut
        unconfirmed = nil
        vm.cacheKeyboardFor(context, keyboard: shortcut)
        lock.withLock { readTTY = { "/dev/ttys120" } }
        resume.signal()
        try await Self.waitFor("the first verified pane sees the confirmed shortcut") {
            prefs.terminalControl.current(on: tty, in: .iterm) == shortcut
        }
    }

    func testPopReassertsTheLiveSourceWhileAnEarlierActivationCanStillArrive() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_120)
        let tty = "/dev/ttys120"
        let writer = TerminalProcess.Identity(pid: 120, startTime: 0)
        let live = InputSource.getCurrentInputSource()
        let delayed = OtherInputSource(tisInputSource: live.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        prefs.terminalControl.select(live, on: tty, writer: writer)
        var queue = InputSourceSwitcher.PrivateSelectionQueue<InputSource>()
        var actual = live
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: nil, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { queue.sourceForReconciliation(actual) },
            privateSelection: { queue.status }
        ))
        try await Self.waitFor("the writer controls the focused shell") { vm.appKind?.controlledShellTTY == tty }
        var requests = [InputSource]()
        let subscription = vm.terminalSwitches.sink { requests.append($0) }
        defer { subscription.cancel() }
        for origin in [InputSourceSelectionOrigin.automatic, .shortcut] {
            requests.removeAll()
            prefs.terminalControl.push(delayed, on: tty, writer: writer, live: nil)
            let request = PrivateInputSourceSelector.Request(pid: app.processIdentifier, data: Data(), deadline: 0.3)
            queue.begin(request, target: delayed, current: live, origin: origin)
            let wait = queue.finish(
                request, current: live, result: .failure(.transport(kCFMessagePortReceiveTimeout)),
                waitForDelivery: {}, fallback: { _ in XCTFail("Unexpected fallback") }
            )
            wait?()
            await vm.receiveTerminalControl(lines: "isp:120:pop\n")
            XCTAssertEqual(requests, [live])

            _ = queue.release(request, current: live)
            await vm.receiveTerminalControl(lines: "isp:120:select:\(live.persistentIdentifier)\n")
            XCTAssertEqual(requests, [live])
        }

        let context = try XCTUnwrap(vm.appKind)
        actual = delayed
        _ = queue.isUnexpectedSource(actual)
        vm.cacheKeyboardFor(context, keyboard: actual)
        try await Self.waitFor("the pane remembers a manual change after the deadline") {
            prefs.terminalControl.current(on: tty, in: .iterm) == delayed
        }

        let request = PrivateInputSourceSelector.Request(pid: app.processIdentifier, data: Data(), deadline: 0.3)
        queue.begin(request, target: live, current: actual, origin: .shortcut)
        await vm.receiveTerminalControl(lines: "isp:120:select:\(live.persistentIdentifier)\n")
        let wait = queue.finish(
            request, current: actual, result: .failure(.transport(kCFMessagePortReceiveTimeout)),
            waitForDelivery: {}, fallback: { _ in XCTFail("Unexpected fallback") }
        )
        wait?()
        vm.cacheKeyboardFor(context, keyboard: actual)
        let push = "isp:120:push:\(live.persistentIdentifier)\n"
        await vm.receiveTerminalControl(lines: push + "isp:120:pop\n")
        XCTAssertEqual(prefs.terminalControl.current(on: tty, in: .iterm), live)
        _ = queue.release(request, current: actual)
        await vm.receiveTerminalControl(lines: push)
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer, in: .iterm), live)
    }

    func testUnderlyingTerminalCannotSwitchAfterAnotherAppsPanelTakesKeyboardFocus() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_120)
        let overlay = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_121)
        let writer = TerminalProcess.Identity(pid: 120, startTime: 0)
        let tty = "/dev/ttys120"
        let target = InputSource.getCurrentInputSource()
        let overlaySource = OtherInputSource(tisInputSource: target.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        var keyboardPID = app.processIdentifier
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app, overlay]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: nil, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { overlaySource }, hasKeyboardFocus: { $0 == keyboardPID }
        ))
        try await Self.waitFor("the regular window has been read") { prefs.focusedTerminalTTY(.iterm) == tty }
        var switched = false
        let switches = vm.terminalSwitches.sink { _ in switched = true }
        defer { switches.cancel() }
        // NSWorkspace still reports iTerm2 and the panel watcher has not fired.
        keyboardPID = overlay.processIdentifier
        await vm.receiveTerminalControl(lines: "isp:120:push:\(target.persistentIdentifier)\n")
        XCTAssertTrue(prefs.terminalControl.isControlled(tty, in: .iterm))
        XCTAssertNil(prefs.terminalControl.pop(on: tty, writer: writer, in: .iterm))
        XCTAssertNil(vm.appKind?.controlledShellTTY)
        XCTAssertFalse(switched)
    }

    func testPendingCommandReappliesWhenKeyboardFocusReturnsAndThePaneCanBeVerified() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_122)
        let tty = "/dev/ttys122"
        let writer = TerminalProcess.Identity(pid: 122, startTime: 0)
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let target = InputSource.getCurrentInputSource()
        let original = OtherInputSource(tisInputSource: target.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: ["nvim"])
        defer { restore() }
        prefs.terminalControl.select(original, on: tty, writer: writer)
        var hasFocus = true
        var focusChecks = 0
        let lock = NSLock()
        var probes = 0
        var handbackProbes: Int?
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    if let previous = handbackProbes {
                        handbackProbes = previous + 1
                        if previous == 1 { return TerminalReading(program: nil, pane: nil) }
                    }
                    return TerminalReading(program: program, pane: tty, tty: tty)
                }
            },
            terminalPanelFocus: .init(
                read: { _, _ in AnyCancellable {} },
                controlAttributes: { _ in
                    lock.withLock {
                        handbackProbes == 1 ? nil : .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow")
                    }
                },
                ghosttyHasOnlyWindowSurfaces: { _ in false }
            ),
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground },
            inputSourceForReconciliation: { original }, hasKeyboardFocus: { _ in
                focusChecks += 1
                return hasFocus
            }
        ))
        try await Self.waitFor("the controlled editor's activation probes") {
            vm.appKind?.getTerminalInfo()?.program == program && lock.withLock { probes >= 2 }
        }
        var published: [InputSource] = []
        let contexts = vm.$appKind.dropFirst().compactMap { app in
            app.flatMap { prefs.getAppAutoSwitchKeyboard($0)?.inputSource }
        }.sink { published.append($0) }
        defer { contexts.cancel() }

        hasFocus = false
        let probesBeforeHandback = lock.withLock { probes }
        await vm.receiveTerminalControl(lines: "isp:122:select:\(target.persistentIdentifier)\n")
        let checksAfterCommand = focusChecks
        try await Self.waitFor("a pending command waits for keyboard focus") { focusChecks > checksAfterCommand }
        XCTAssertEqual(prefs.terminalControl.current(on: tty, in: .ghostty), target)
        XCTAssertTrue(published.isEmpty)
        XCTAssertEqual(lock.withLock { probes }, probesBeforeHandback)

        // No activation or AX notification follows. The first check cannot
        // verify the panel, and the next one cannot identify a pane.
        lock.withLock { handbackProbes = 0 }
        hasFocus = true
        try await Self.waitFor("the editor reapplies its source after the panel closes") { published == [target] }
        XCTAssertEqual(lock.withLock { handbackProbes }, 3)
    }

    func testUnansweredCommandProbeKeepsAnotherPanesControlledKeyboard() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_123)
        let focusedTTY = "/dev/ttys123"
        let otherTTY = "/dev/ttys124"
        let writer = TerminalProcess.Identity(pid: 123, startTime: 0)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        prefs.terminalControl.select(InputSource.getCurrentInputSource(), on: focusedTTY, writer: writer)
        let lock = NSLock()
        var probes = 0
        var failNextProbe = false
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    if failNextProbe {
                        failNextProbe = false
                        return TerminalReading(program: nil, pane: nil)
                    }
                    return TerminalReading(program: nil, pane: focusedTTY, tty: focusedTTY)
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, $0 == writer.pid ? focusedTTY : otherTTY, 0) }, jobState: { _, _ in .foreground }
        ))
        try await Self.waitFor("the controlled shell's activation probes") {
            vm.appKind?.controlledShellTTY == focusedTTY && lock.withLock { probes >= 2 }
        }

        var publications = 0
        let contexts = vm.$appKind.dropFirst().sink { _ in publications += 1 }
        defer { contexts.cancel() }
        lock.withLock { failNextProbe = true }
        await vm.receiveTerminalControl(lines: "isp:124:pop\n")
        XCTAssertFalse(lock.withLock { failNextProbe })
        XCTAssertEqual(publications, 0, "An unanswered lookup must not apply the App Rule to the focused shell")
        XCTAssertEqual(prefs.focusedTerminalTTY(.iterm), focusedTTY)
    }

    func testWatcherRefreshReadsTheNewPaneWhenActivationIsStillQueued() throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_125)
        let other = FakeApp(bundleIdentifier: "example.other", pid: 999_126)
        let prefs = try Self.inMemoryPreferencesVM()
        let previous = "/dev/isp-previous-tty"
        let current = "/dev/isp-current-tty"
        var frontmost = app
        var tty = previous
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { frontmost }, focusedApplication: { nil },
            runningApplications: Just([app, other]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { terminal, pid in
                var reading = terminal.focusedProgram(onTTY: tty, pid: pid)
                if tty == previous {
                    reading.trail.ttys = [.init(pid: pid, foregroundPgid: pid)]
                }
                return reading
            },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        defer {
            vm.cancelBag.cancel()
            TerminalProcess.queue.sync { _ = Terminal.iterm.focusedProgram(onTTY: nil, pid: app.processIdentifier) }
        }
        Self.waitUntil("iTerm reads the previous pane") { prefs.terminalTTYs[.iterm] == previous }
        frontmost = other
        prefs.runtimeRuleChangeNotifier.notify()

        TerminalProcess.queue.sync { tty = current }
        let release = DispatchSemaphore(value: 0)
        TerminalProcess.queue.async { release.wait() }
        frontmost = app
        prefs.runtimeRuleChangeNotifier.notify()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        release.signal()

        Self.waitUntil("iTerm publishes the pane after activation") { prefs.terminalTTYs[.iterm] != nil }
        XCTAssertEqual(prefs.terminalTTYs[.iterm], current)
    }

    func testOnlyTheCurrentPaneIsProbedWhenItsPredecessorIsStillQueued() {
        let reads = Reads()
        let panes = PassthroughSubject<String, Never>()
        var received: [String?] = []
        let subscription = panes
            .map { pane in TerminalProcess.onQueue { reads.read(pane) } }
            .switchToLatest()
            .sink { received.append($0?.pane) }
        defer { subscription.cancel() }

        let release = DispatchSemaphore(value: 0)
        TerminalProcess.queue.async { release.wait() }
        panes.send("A")
        panes.send("B")
        release.signal()
        Self.waitUntil("the current pane arrives") { received == ["B"] }
        XCTAssertEqual(reads.count("A"), 0)
        XCTAssertEqual(reads.count("B"), 1)
    }

    func testCancellingOneQueuedProbeKeepsTheNextSubscriptionActive() {
        let reads = Reads()
        let release = DispatchSemaphore(value: 0)
        TerminalProcess.queue.async { release.wait() }
        let probe = TerminalProcess.onQueue { reads.read("A") }
        let cancelled = probe.sink { _ in XCTFail("Cancelled probe published a pane") }
        cancelled.cancel()

        var received: String?
        let active = probe.sink { received = $0?.pane }
        defer { active.cancel() }
        release.signal()
        Self.waitUntil("the active probe receives its pane") { received == "A" }
        XCTAssertEqual(reads.count("A"), 1)
    }

    func testFastCommandProbesKeepTheFocusedProgramAndTTY() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_113)
        let tty = "/dev/ttys113"
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: [])
        defer { restore() }
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: program, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        try await Self.waitFor("iTerm reads the program") { prefs.focusedTerminalTTY(.iterm) == tty }

        for index in 1 ... 128 {
            let reading = await vm.verifiedTerminalReading(for: app)
            guard reading?.program == program, reading?.pane == tty, reading?.tty == tty, reading?.trail == TerminalTrail() else {
                return XCTFail("Lost the focused program or its pane on read \(index), delivered \(reading != nil)")
            }
        }
    }

    func testCommandsOnlyControlTerminalsEnabledWhenTheyArrived() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_113)
        let tty = "/dev/ttys113"
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: [])
        defer { restore() }
        prefs.setTerminal(.ghostty, enabled: false)
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in TerminalReading(program: program, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground }
        ))
        let source = InputSource.getCurrentInputSource()
        let select = "isp:113:select:\(source.persistentIdentifier)\n"
        await vm.receiveTerminalControl(lines: select)
        XCTAssertFalse(prefs.terminalControl.isControlled(tty))

        // The same tmux pane can subsequently be displayed by either terminal.
        prefs.setTerminal(.ghostty, enabled: true)
        XCTAssertFalse(prefs.terminalControl.isControlled(tty, in: .ghostty))
        await vm.receiveTerminalControl(lines: select)
        XCTAssertTrue(prefs.terminalControl.isControlled(tty, in: .ghostty))
        await vm.receiveTerminalControl(lines: "isp:113:push:\(source.persistentIdentifier)\n")

        prefs.setTerminal(.iterm, enabled: true)
        try await Self.waitFor("iTerm reads the shared pane") { prefs.focusedTerminalTTY(.iterm) == tty }
        XCTAssertNil(vm.appKind?.getTerminalInfo())
        XCTAssertFalse(prefs.terminalControl.isControlled(tty, in: .iterm))
        var switches = 0
        let subscription = vm.terminalSwitches.sink { _ in switches += 1 }
        defer { subscription.cancel() }
        await vm.receiveTerminalControl(lines: "isp:113:pop\n")
        XCTAssertEqual(switches, 0, "The earlier push belongs to Ghostty")
        XCTAssertFalse(prefs.terminalControl.isControlled(tty, in: .iterm))
        // Even though the writer did not change, its first new command creates
        // a program context in the newly enabled terminal.
        await vm.receiveTerminalControl(lines: select)
        XCTAssertEqual(vm.appKind?.getTerminalInfo()?.program, program)
        XCTAssertTrue(prefs.terminalControl.isControlled(tty, in: .iterm))

        prefs.setTerminal(.iterm, enabled: false)
        await vm.receiveTerminalControl(lines: select)
        prefs.setTerminal(.iterm, enabled: true)
        try await Self.waitFor("re-enabled iTerm reads the shared pane") { prefs.focusedTerminalTTY(.iterm) == tty }
        XCTAssertNil(vm.appKind?.getTerminalInfo())
        XCTAssertFalse(prefs.terminalControl.isControlled(tty, in: .iterm))
        XCTAssertTrue(prefs.terminalControl.isControlled(tty, in: .ghostty))

        prefs.setTerminal(.iterm, enabled: false)
        prefs.setTerminal(.ghostty, enabled: false)
        XCTAssertFalse(prefs.terminalControl.isControlled(tty))
    }

    /// A job in the background (`bg`, `&`) can't take the pane from whoever is at the prompt.
    func testACommandFromABackgroundJobIsIgnored() async throws {
        let pid: pid_t = 999_012
        let tty = "/dev/ttys997"
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_011)
        let environment = ApplicationVM.Environment(
            frontmostApplication: { ghostty },
            focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: tty, tty: tty) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { _ in (pid, tty, 0) },
            jobState: { _, _ in .background }
        )
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: [])
        defer { restore() }
        let applicationVM = ApplicationVM(preferencesVM: preferencesVM, environment: environment)

        let source = InputSource.getCurrentInputSource().persistentIdentifier
        await applicationVM.receiveTerminalControl(lines: "isp:\(pid):select:\(source)\nisp:\(pid):push:\(source)\n")

        XCTAssertFalse(preferencesVM.terminalControl.isControlled(tty))
        XCTAssertNil(preferencesVM.terminalControl.current(on: tty, in: .ghostty))
    }

    func testBackgroundWriterCanReleaseItsOwnSavedStack() async throws {
        let app = FakeApp(bundleIdentifier: "example.other", pid: 999_110)
        let tty = "/dev/ttys110"
        let writer: pid_t = 110
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: [])
        defer { restore() }
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .background }
        ))
        prefs.terminalControl.select(InputSource.getCurrentInputSource(), on: tty, writer: .init(pid: writer, startTime: 0))
        prefs.terminalControl.check(tty) { _, _ in .background }
        await vm.receiveTerminalControl(lines: "isp:\(writer):release\n")
        prefs.terminalControl.check(tty) { _, _ in .foreground }
        XCTAssertFalse(prefs.terminalControl.isControlled(tty))
    }

    /// A program that died before its pane was read again leaves the next one nothing to `pop`.
    func testADeadProgramsStackIsNotInherited() async throws {
        let (dead, alive): (pid_t, pid_t) = (999_014, 999_015)
        let tty = "/dev/ttys996"
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_013)
        final class State: @unchecked Sendable {
            let lock = NSLock()
            var isAlive = true
        }
        let state = State()
        let environment = ApplicationVM.Environment(
            frontmostApplication: { ghostty },
            focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) },
            jobState: { pid, _ in pid == alive || state.lock.withLock { state.isAlive } ? .foreground : .gone }
        )
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: [])
        defer { restore() }
        let applicationVM = ApplicationVM(preferencesVM: preferencesVM, environment: environment)

        let source = InputSource.getCurrentInputSource().persistentIdentifier
        await applicationVM.receiveTerminalControl(lines: "isp:\(dead):select:\(source)\nisp:\(dead):push:\(source)\n")
        XCTAssertTrue(preferencesVM.terminalControl.isControlled(tty))

        state.lock.withLock { state.isAlive = false }
        await applicationVM.receiveTerminalControl(lines: "isp:\(alive):pop\n")
        XCTAssertFalse(preferencesVM.terminalControl.isControlled(tty), "Nothing of the dead program's is left to pop")
    }

    /// A helper that exits without `release` hands the pane back even while its parent
    /// stays in the foreground and the terminal sends no further focus or title events.
    func testAWriterThatDiesWhileItsTTYAncestorLivesLeavesItsPaneUncontrolled() async throws {
        let pid: pid_t = 999_010
        let parent: pid_t = 999_020
        let tty = "/dev/ttys998"

        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_009)
        let htop = TerminalProgram(key: "htop", pane: tty, tty: tty)
        final class State: @unchecked Sendable {
            let lock = NSLock()
            var probes = 0
            var isAlive = true
        }
        let state = State()
        let environment = ApplicationVM.Environment(
            frontmostApplication: { ghostty },
            focusedApplication: { nil },
            runningApplications: Just([ghostty]).eraseToAnyPublisher(),
            isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in
                state.lock.withLock { state.probes += 1 }
                return TerminalReading(program: htop, pane: tty, tty: tty)
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { writer in
                guard writer == parent || (writer == pid && state.lock.withLock({ state.isAlive })) else { return nil }
                return (parent, tty, 0)
            },
            jobState: { owner, _ in owner == parent ? .foreground : .gone }
        )
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: ["claude"])
        defer { restore() }
        let applicationVM = ApplicationVM(preferencesVM: preferencesVM, environment: environment)
        let program = { applicationVM.appKind?.getTerminalInfo()?.program }

        try await Self.waitFor("both activation probes read htop") {
            state.lock.withLock { state.probes >= 2 } && preferencesVM.terminalPrograms[.ghostty] == htop
        }
        // Wait for the settled activation probe's result to reach the main queue before the writer exits.
        let delivered = expectation(description: "settled probe delivered")
        TerminalProcess.queue.async { DispatchQueue.main.async { delivered.fulfill() } }
        await fulfillment(of: [delivered], timeout: 5)
        let source = InputSource.getCurrentInputSource().persistentIdentifier
        await applicationVM.receiveTerminalControl(lines: "isp:\(pid):select:\(source)\n")
        try await Self.waitFor("htop's pane becomes its own context") { program() == htop }

        let probes = state.lock.withLock {
            state.isAlive = false
            return state.probes
        }
        try await Self.waitFor("htop's pane goes back to the terminal's context") { program() == nil }
        XCTAssertFalse(preferencesVM.terminalControl.isControlled(tty))
        XCTAssertEqual(state.lock.withLock { state.probes }, probes + 1, "Confirm the pane once when the writer exits")
    }

    func testWriterExitRetryPreservesManualKeyboardAfterWatcherPublishesReplacement() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.alacritty.rawValue, pid: 999_138)
        let tty = "/dev/ttys138"
        let editor = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let replacement = TerminalProgram(key: "less", pane: tty, tty: tty)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .alacritty, rules: ["less"])
        defer { restore() }
        let forced = InputSource.getCurrentInputSource()
        let manual = OtherInputSource(tisInputSource: forced.tisInputSource)
        var live: InputSource = manual
        prefs.terminalControl.select(manual, on: tty, writer: .init(pid: 138, startTime: 0))

        let activation = expectation(description: "both activation probes")
        activation.expectedFulfillmentCount = 2
        var program: TerminalProgram? = editor
        var writerAlive = true
        var controlAttempts = 0
        // This case needs the watcher to win the race with the shell recheck.
        // Deliver its first change on the next turn, independent of libproc timing.
        var watcher = TerminalWatcher.Environment.live()
        watcher.poll = { _, _, fire in
            let change = DispatchWorkItem { fire("foreground group changed") }
            DispatchQueue.main.async(execute: change)
            return AnyCancellable { change.cancel() }
        }
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { app },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: prefs.isTerminalEnabled,
            probedProgram: { _, _ in
                var reading = TerminalReading(program: program, pane: tty, tty: tty)
                if program == editor { activation.fulfill() }
                if program == nil {
                    // The control probe sees the shell. A stale foreground group
                    // makes TerminalWatcher discover less during the shell hold.
                    reading.trail.ttys = [.init(pid: .max, foregroundPgid: 138)]
                    program = replacement
                }
                return reading
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            terminalChanges: { _, _ in Empty().eraseToAnyPublisher() }, terminalWatcher: watcher,
            ttyOwner: { writerAlive ? ($0, tty, 0) : nil }, jobState: { _, _ in .foreground },
            temporaryInputWindowInProgress: { controlAttempts += 1; return false },
            inputSourceForReconciliation: { live }, privateSelection: { .init() },
            activationRechecks: { Empty().eraseToAnyPublisher() }
        ))
        func waitForDelivery() async {
            let delivered = expectation(description: "probe delivered on the main queue")
            TerminalProcess.queue.async { DispatchQueue.main.async { delivered.fulfill() } }
            await fulfillment(of: [delivered], timeout: 5)
        }
        await fulfillment(of: [activation], timeout: 5)
        await waitForDelivery()
        XCTAssertEqual(vm.appKind?.getTerminalInfo()?.program, editor)

        var state = SourceReconciliationCore.Snapshot(appKind: vm.appKind, inputSource: live, inputSourceChangeReason: ())
        let dependencies = SourceReconciliationCore.Dependencies<AppKind, InputSource, Void>(
            readActual: { live }, rule: { vm.keyboardRule(for: $0).map { ($0.inputSource, ()) } },
            select: { source, _, _ in live = source; return true }, cache: vm.cacheKeyboardFor,
            noChanges: (), system: (), shortcut: ()
        )
        let contexts = vm.$appKind.dropFirst().compactMap { $0 }.sink {
            state = SourceReconciliationCore.reduce(state, .appChanged($0), deps: dependencies)
        }
        defer { contexts.cancel() }

        TerminalProcess.queue.sync { program = nil }
        writerAlive = false
        try await Self.waitFor("the watcher applies the replacement program's rule") {
            vm.appKind?.getTerminalInfo()?.program == replacement && live == forced
        }
        XCTAssertEqual(controlAttempts, 1)
        live = manual
        state = SourceReconciliationCore.reduce(state, .inputSourceChanged(manual), deps: dependencies)
        try await Self.waitFor("the writer's control retry") { controlAttempts >= 2 }
        await waitForDelivery()
        XCTAssertEqual(live, manual, "Verifying the same pane must not force the program's keyboard again")
    }

    func testCommandFromPreviousTerminalWhileActivatedTerminalIsBeingRead() async throws {
        let old = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_091)
        let new = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_092)
        var front: NSRunningApplication = old
        let tty = "/dev/ttys-review"
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: [])
        defer { restore() }
        preferencesVM.setTerminal(.iterm, enabled: true)
        let vm = ApplicationVM(preferencesVM: preferencesVM, environment: .init(
            frontmostApplication: { front },
            focusedApplication: { nil },
            runningApplications: Just([old, new]).eraseToAnyPublisher(),
            isTerminalEnabled: { _ in true },
            probedProgram: { terminal, _ in
                let path = terminal == .ghostty ? tty : "/dev/ttys-other"
                return TerminalReading(program: nil, pane: path, tty: path)
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground }
        ))
        try await Self.waitFor("first tty") { preferencesVM.focusedTerminalTTY(.ghostty) == tty }
        var switches = 0
        let subscription = vm.terminalSwitches.sink { _ in switches += 1 }
        defer { subscription.cancel() }
        front = new
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: new])
        let source = InputSource.getCurrentInputSource().persistentIdentifier
        await vm.receiveTerminalControl(lines: "isp:1234:select:\(source)\n")
        XCTAssertTrue(preferencesVM.terminalControl.isControlled(tty))
        XCTAssertEqual(switches, 0, "old terminal's command should only update its pane")
    }

    func testCommandFromPaneJustLeftOnlyChangesThatPanesState() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_105)
        let oldTTY = "/dev/ttys101"
        let newTTY = "/dev/ttys102"
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: [])
        defer { restore() }
        let lock = NSLock()
        var focusedTTY = oldTTY
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in
                let tty = lock.withLock { focusedTTY }
                return TerminalReading(program: nil, pane: tty, tty: tty)
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, oldTTY, 0) }, jobState: { _, _ in .foreground }
        ))
        try await Self.waitFor("old pane read") { prefs.focusedTerminalTTY(.ghostty) == oldTTY }
        let source = InputSource.getCurrentInputSource()
        // A focus-lost hook arrives before the UI reports the split change.
        lock.withLock { focusedTTY = newTTY }
        var liveSwitches = 0
        let switches = vm.terminalSwitches.sink { _ in liveSwitches += 1 }
        defer { switches.cancel() }
        await vm.receiveTerminalControl(lines: "isp:1234:select:\(source.persistentIdentifier)\n")
        XCTAssertEqual(prefs.terminalControl.current(on: oldTTY, in: .ghostty), source)
        XCTAssertEqual(prefs.focusedTerminalTTY(.ghostty), newTTY)
        XCTAssertNil(vm.appKind?.controlledShellTTY)
        XCTAssertEqual(liveSwitches, 0)
    }

    func testGhosttyFocusOutHookWaitsForItsFocusedPaneToSettleWithoutAX() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_109)
        let departedTTY = "/dev/ttys105"
        let arrivingTTY = "/dev/ttys106"
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: [])
        defer { restore() }
        let lock = NSLock()
        var probeCount = 0
        var arrivingPaneVisibleAt = TimeInterval.infinity
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in
                let tty = lock.withLock {
                    probeCount += 1
                    return ProcessInfo.processInfo.systemUptime < arrivingPaneVisibleAt ? departedTTY : arrivingTTY
                }
                return TerminalReading(program: nil, pane: tty, tty: tty)
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, departedTTY, 0) }, jobState: { _, _ in .foreground }
        ))
        try await Self.waitFor("both activation probes") { lock.withLock { probeCount >= 2 } }

        var controlledPanes: [String] = []
        let contexts = vm.$appKind.compactMap { $0?.controlledShellTTY }.sink { controlledPanes.append($0) }
        defer { contexts.cancel() }
        let source = InputSource.getCurrentInputSource()
        let lines = "isp:1234:select:\(source.persistentIdentifier)\n"
        // The writer already lost focus, but Ghostty still reports its pane.
        lock.withLock { arrivingPaneVisibleAt = ProcessInfo.processInfo.systemUptime + 0.020 }
        await vm.receiveTerminalControl(lines: lines)
        XCTAssertEqual(prefs.terminalControl.current(on: departedTTY, in: .ghostty), source)
        XCTAssertEqual(prefs.focusedTerminalTTY(.ghostty), arrivingTTY)
        XCTAssertTrue(controlledPanes.isEmpty, "The departed pane's command must never publish a live switch")
    }

    func testFirstPushTakesControlBeforePublishingNewProgramsRule() async throws {
        let app = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_106)
        let tty = "/dev/ttys103"
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: ["nvim"])
        defer { restore() }
        let lock = NSLock()
        var foreground: TerminalProgram?
        var probes = 0
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { app }, focusedApplication: { nil },
            runningApplications: Just([app]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .ghostty },
            probedProgram: { _, _ in
                lock.withLock {
                    probes += 1
                    return TerminalReading(program: foreground, pane: tty, tty: tty)
                }
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground }
        ))
        try await Self.waitFor("shell's activation probes") { lock.withLock { probes >= 2 } }
        var ownersAtPublication: [pid_t?] = []
        let changes = vm.$appKind.sink {
            if $0?.getTerminalInfo()?.program == program { ownersAtPublication.append(prefs.terminalControl.activeWriter(on: tty)?.pid) }
        }
        defer { changes.cancel() }
        lock.withLock { foreground = program }
        let source = InputSource.getCurrentInputSource()
        await vm.receiveTerminalControl(lines: "isp:1234:push:\(source.persistentIdentifier)\n")
        XCTAssertEqual(ownersAtPublication, [1234])
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: .init(pid: 1234, startTime: 0)), source)
    }

    func testSwitchDuringVerificationReconcilesTheNewFrontTerminal() async throws {
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_107)
        let iterm = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_108)
        let tty = "/dev/ttys104"
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .ghostty, rules: ["nvim"])
        defer { restore() }
        prefs.setTerminal(.iterm, enabled: true)
        let source = InputSource.getCurrentInputSource()
        prefs.terminalControl.select(source, on: tty, writer: .init(pid: 1234, startTime: 0))
        var front: NSRunningApplication = ghostty
        var switchOnVerification = false
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: {
                if switchOnVerification {
                    switchOnVerification = false
                    DispatchQueue.main.async {
                        front = iterm
                        NSWorkspace.shared.notificationCenter.post(
                            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                            userInfo: [NSWorkspace.applicationUserInfoKey: iterm]
                        )
                    }
                }
                return front
            },
            focusedApplication: { nil }, runningApplications: Just([ghostty, iterm]).eraseToAnyPublisher(),
            isTerminalEnabled: { _ in true },
            probedProgram: { terminal, _ in
                terminal == .iterm ? TerminalReading(program: program, pane: tty, tty: tty)
                    : TerminalReading(program: nil, pane: "/dev/ttys105", tty: "/dev/ttys105")
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { ($0, tty, 0) }, jobState: { _, _ in .foreground }
        ))
        var reappliedRule = false
        let changes = vm.$appKind.sink { kind in
            if kind?.getTerminalInfo()?.program == program && !prefs.terminalControl.isControlled(tty) {
                reappliedRule = true
            }
        }
        defer { changes.cancel() }
        switchOnVerification = true
        await vm.receiveTerminalControl(lines: "isp:1234:release\n")
        try await Self.waitFor("iTerm reapplied its rule after release") { reappliedRule }
    }

    func testTemporaryInputWindowHandbackRechecksCommandsFromItsBatchAndItsTimeInFront() async throws {
        let terminal = FakeApp(bundleIdentifier: Terminal.iterm.rawValue, pid: 999_111)
        let temporaryWindow = FakeApp(bundleIdentifier: "example.isp", pid: getpid())
        let tty = "/dev/ttys111"
        let writer = TerminalProcess.Identity(pid: 111, startTime: 0)
        let program = TerminalProgram(key: "nvim", pane: tty, tty: tty)
        let source = InputSource.getCurrentInputSource()
        var liveSource: InputSource = OtherInputSource(tisInputSource: source.tisInputSource)
        let prefs = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(prefs, enabled: .iterm, rules: ["nvim"])
        defer { restore() }
        prefs.terminalControl.select(source, on: tty, writer: writer)
        var front: NSRunningApplication = terminal
        var focused: NSRunningApplication = terminal
        var windowOpen = false
        var handbackWaits = 0
        var laggingFocusReads = 0
        var writerAlive = true
        let restored = PassthroughSubject<Void, Never>()
        let lock = NSLock()
        var probes = 0
        var pane = tty
        var pauseNextProbe: (() -> Void)?
        let vm = ApplicationVM(preferencesVM: prefs, environment: .init(
            frontmostApplication: { front }, focusedApplication: {
                if front == terminal && focused == temporaryWindow { laggingFocusReads += 1 }
                return focused
            },
            runningApplications: Just([terminal]).eraseToAnyPublisher(), isTerminalEnabled: { $0 == .iterm },
            probedProgram: { _, _ in
                let (reading, pause) = lock.withLock {
                    probes += 1
                    defer { pauseNextProbe = nil }
                    return (TerminalReading(program: pane == tty ? program : nil, pane: pane, tty: pane), pauseNextProbe)
                }
                pause?()
                return reading
            },
            terminalPanelFocus: Self.standardTerminalWindow,
            ttyOwner: { writerAlive ? ($0, tty, 0) : nil }, jobState: { _, _ in .foreground },
            temporaryInputWindowInProgress: { windowOpen },
            isTemporaryInputWindowActivation: { $0 === temporaryWindow },
            temporaryInputWindowRestored: restored.handleEvents(receiveSubscription: { _ in handbackWaits += 1 }).eraseToAnyPublisher(),
            inputSourceForReconciliation: { liveSource }
        ))
        try await Self.waitFor("both activation probes") { lock.withLock { probes >= 2 } }
        let delivered = expectation(description: "settled probe delivered")
        TerminalProcess.queue.async { DispatchQueue.main.async { delivered.fulfill() } }
        await fulfillment(of: [delivered], timeout: 5)

        var publishedProgramSources = 0
        let contexts = vm.$appKind.dropFirst().sink { app in
            if app?.getTerminalInfo()?.program == program { publishedProgramSources += 1 }
        }
        // A CJKV selection brings up ISP's temporary window during the first command.
        func openWindow() {
            windowOpen = true
            front = temporaryWindow
            focused = temporaryWindow
        }
        func handBackWindow() {
            windowOpen = false
            front = terminal
            restored.send()
        }
        func notifyActivation() {
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: front]
            )
        }
        var switchCount = 0
        let switches = vm.terminalSwitches.sink { selected in
            switchCount += 1
            liveSource = selected
            openWindow()
        }
        defer { contexts.cancel(); switches.cancel() }
        let initialWaits = handbackWaits
        let selectLine = "isp:111:select:\(source.persistentIdentifier)\n"
        let batch = Task { await vm.receiveTerminalControl(lines: selectLine + selectLine + "isp:111:release\n") }
        try await Self.waitFor("the release waits for the first command's window") { handbackWaits > initialWaits }
        XCTAssertTrue(prefs.terminalControl.isControlled(tty))
        handBackWindow()
        try await Self.waitFor("NSWorkspace has handed back before AX") { laggingFocusReads > 0 }
        focused = terminal
        await batch.value
        XCTAssertEqual(switchCount, 1, "Selecting the same source on focus return must not open another window")
        XCTAssertFalse(prefs.terminalControl.isControlled(tty))
        XCTAssertEqual(publishedProgramSources, 1, "The unchanged editor reapplies its terminal rule")

        // A first push arriving during another handback remembers the live source.
        openWindow()
        let beforePush = handbackWaits
        let push = Task { await vm.receiveTerminalControl(lines: "isp:111:push:\(source.persistentIdentifier)\n") }
        try await Self.waitFor("the first push waits") { handbackWaits > beforePush }
        XCTAssertFalse(prefs.terminalControl.isControlled(tty))
        focused = terminal
        handBackWindow()
        await push.value
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), source)

        // A writer can also exit while the temporary window is in front, with
        // no further command to prompt a fresh probe after handback.
        openWindow()
        writerAlive = false
        notifyActivation()
        XCTAssertEqual(vm.appKind?.getApp().bundleIdentifier, terminal.bundleIdentifier)
        let beforeExit = publishedProgramSources
        try await Self.waitFor("the writer exits while the temporary window has focus") {
            !prefs.terminalControl.isControlled(tty)
        }
        let beforeExitHandback = laggingFocusReads
        handBackWindow()
        try await Self.waitFor("AX still reports ISP after the writer exits") { laggingFocusReads > beforeExitHandback }
        notifyActivation()
        XCTAssertEqual(vm.appKind?.getApp().bundleIdentifier, terminal.bundleIdentifier)
        focused = terminal
        try await Self.waitFor("the writer's exit reapplies its program rule") { publishedProgramSources == beforeExit + 1 }
        writerAlive = true
        let beforeAnotherPane = publishedProgramSources

        // An independent command while the window is frontmost stays with its
        // pane if the terminal hands focus back to a different one.
        openWindow()
        let beforeSelect = handbackWaits
        let select = Task { await vm.receiveTerminalControl(lines: "isp:111:select:\(source.persistentIdentifier)\n") }
        try await Self.waitFor("the select waits") { handbackWaits > beforeSelect }
        let otherTTY = "/dev/ttys112"
        lock.withLock { pane = otherTTY }
        focused = terminal
        handBackWindow()
        await select.value
        XCTAssertTrue(prefs.terminalControl.isControlled(tty))
        XCTAssertEqual(prefs.focusedTerminalTTY(.iterm), otherTTY)
        XCTAssertEqual(publishedProgramSources, beforeAnotherPane)
        XCTAssertNil(vm.appKind?.getTerminalInfo())

        // A focus-gained hook can arrive after the restoration notification.
        // Its first push still needs the actual source once AX catches up.
        prefs.terminalControl.release(tty, writer: writer)
        openWindow()
        lock.withLock { pane = tty }
        handBackWindow()
        let beforeLatePush = laggingFocusReads
        let latePush = Task { await vm.receiveTerminalControl(lines: "isp:111:push:\(source.persistentIdentifier)\n") }
        try await Self.waitFor("the focus-gained hook checks AX") { laggingFocusReads > beforeLatePush }
        focused = terminal
        await latePush.value
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), source)

        // A lookup can span the entire temporary window's lifetime. Its old
        // pane must not decide whether the returning pane's first push is live.
        prefs.terminalControl.release(tty, writer: writer)
        let probeStarted = expectation(description: "command lookup read the old pane")
        let resumeProbe = DispatchSemaphore(value: 0)
        lock.withLock {
            pane = otherTTY
            pauseNextProbe = {
                probeStarted.fulfill()
                _ = resumeProbe.wait(timeout: .now() + 5)
            }
        }
        let overlappingPush = Task { await vm.receiveTerminalControl(lines: "isp:111:push:\(source.persistentIdentifier)\n") }
        await fulfillment(of: [probeStarted], timeout: 5)
        openWindow()
        lock.withLock { pane = tty }
        handBackWindow()
        focused = terminal
        resumeProbe.signal()
        await overlappingPush.value
        XCTAssertEqual(prefs.focusedTerminalTTY(.iterm), tty)
        XCTAssertEqual(prefs.terminalControl.pop(on: tty, writer: writer), source)
    }

    func testRulesAreSavedByIdAndSwitchesAreStoredOnce() throws {
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let restore = Self.setTerminalPreferences(preferencesVM, enabled: .ghostty, rules: ["claude"])
        defer { restore() }

        var claude = try XCTUnwrap(preferencesVM.terminalRules.first)
        claude.disabled = true
        preferencesVM.saveTerminalRule(claude)
        let nvim = TerminalRule(program: "nvim")
        preferencesVM.saveTerminalRule(nvim)
        XCTAssertEqual(preferencesVM.terminalRules, [claude, nvim], "Same id replaces, a new id appends")
        XCTAssertNil(preferencesVM.getTerminalRule(program: TerminalProgram(key: "claude")), "A disabled rule matches nothing")

        preferencesVM.deleteTerminalRules(ids: [claude.id])
        XCTAssertEqual(preferencesVM.terminalRules, [nvim])

        preferencesVM.setTerminal(.ghostty, enabled: true)
        preferencesVM.setTerminal(.iterm, enabled: true)
        XCTAssertEqual(preferencesVM.preferences.enabledTerminals, [Terminal.ghostty.rawValue, Terminal.iterm.rawValue])
        preferencesVM.setTerminal(.ghostty, enabled: false)
        XCTAssertFalse(preferencesVM.isTerminalEnabled(.ghostty))
        XCTAssertTrue(preferencesVM.isTerminalEnabled(.iterm))
    }

    private func restoreDefaultsAfterTest(_ keys: [String]) {
        let defaults = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        addTeardownBlock {
            for key in keys {
                defaults.set(saved?[key], forKey: key)
            }
        }
    }

    func testLegacyAppRestoreFlagsFollowThePreviousOverrideUntilEdited() throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource"])
        let preferencesVM = try Self.inMemoryPreferencesVM()
        preferencesVM.update { $0.isRestorePreviouslyUsedInputSource = false }
        let rule = try XCTUnwrap(preferencesVM.addAppCustomization(.current))
        rule.doRestoreKeyboard = true
        rule.doNotRestoreKeyboard = true
        try preferencesVM.container.viewContext.save()
        let app = AppKind.normal(app: .current, info: (nil, false))
        XCTAssertTrue(preferencesVM.appNeedCacheKeyboard(app))

        let detail = ApplicationDetail(selectedApp: .constant([rule]))
            .environmentObject(preferencesVM)
            .environmentObject(preferencesVM.permissionsVM)
            .environmentObject(RulesSelectionState())
        let window = NSWindow(contentViewController: NSHostingController(rootView: detail))
        window.setContentSize(NSSize(width: 470, height: 800))
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        let restore = KeyboardRestoreStrategy.RestorePreviouslyUsedOne.name
        func restorePicker(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton, button.itemTitles.contains(restore) {
                return button
            }
            return view.subviews.lazy.compactMap { restorePicker(in: $0) }.first
        }
        let content = try XCTUnwrap(window.contentView)
        Self.waitUntil("The app picker reflects the legacy restore override", timeout: 2) {
            restorePicker(in: content)?.titleOfSelectedItem == restore
        }
        preferencesVM.update { $0.isRestorePreviouslyUsedInputSource = true }
        XCTAssertFalse(preferencesVM.appNeedCacheKeyboard(app))
        Self.waitUntil("The app picker reflects the legacy default override", timeout: 2) {
            restorePicker(in: content)?.titleOfSelectedItem == KeyboardRestoreStrategy.UseDefaultKeyboardInstead.name
        }
        XCTAssertTrue(rule.doRestoreKeyboard)
        XCTAssertTrue(rule.doNotRestoreKeyboard)

        let picker = try XCTUnwrap(restorePicker(in: content))
        picker.selectItem(withTitle: restore)
        XCTAssertTrue(picker.sendAction(try XCTUnwrap(picker.action), to: picker.target))
        XCTAssertTrue(rule.doRestoreKeyboard)
        XCTAssertFalse(rule.doNotRestoreKeyboard)
        XCTAssertTrue(preferencesVM.appNeedCacheKeyboard(app))
    }

    func testTerminalRuleRestoresOnlyForTheSameProgramAfterEdits() throws {
        restoreDefaultsAfterTest(["terminalRules", "enabledTerminals", "systemWideDefaultKeyboardId"])
        let vm = try Self.inMemoryPreferencesVM()
        let source = try XCTUnwrap(InputSource.sources.first)
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_021)
        var rule = TerminalRule(program: "vim")
        rule.keyboardRestoreStrategy = .RestorePreviouslyUsedOne
        vm.update {
            $0.terminalRules = [rule]
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.systemWideDefaultKeyboardId = ""
        }

        vm.terminalPrograms[.ghostty] = TerminalProgram(key: "vim")
        vm.cacheKeyboardFor(AppKind.from(ghostty, preferencesVM: vm), keyboard: source)
        rule.program = "  ViM\n"
        vm.saveTerminalRule(rule)
        vm.terminalPrograms[.ghostty] = TerminalProgram(key: "editor", name: "vim", pane: "B")
        XCTAssertEqual(vm.getAppAutoSwitchKeyboard(AppKind.from(ghostty, preferencesVM: vm))?.inputSource, source)

        rule.program = "nvim"
        vm.saveTerminalRule(rule)
        vm.terminalPrograms[.ghostty] = TerminalProgram(key: "nvim")
        let nvim = AppKind.from(ghostty, preferencesVM: vm)
        XCTAssertEqual(nvim.getTerminalInfo()?.rule?.id, rule.id)
        XCTAssertNil(vm.getAppAutoSwitchKeyboard(nvim))
    }

    func testDisablingGlobalRestoreKeepsOnlyExplicitRuleChoices() throws {
        restoreDefaultsAfterTest([
            "terminalRules", "isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId", "shortcutOwnerIDs",
        ])
        let vm = try Self.inMemoryPreferencesVM()
        let source = try XCTUnwrap(InputSource.sources.first)
        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_022)
        var rule = TerminalRule(program: "vim")
        rule.keyboardRestoreStrategy = .RestorePreviouslyUsedOne
        vm.update {
            $0.terminalRules = [rule]
            $0.isRestorePreviouslyUsedInputSource = true
            $0.systemWideDefaultKeyboardId = ""
        }
        let terminal = AppKind.terminal(app: ghostty, info: (nil, true, TerminalProgram(key: "vim"), rule))
        let shell = AppKind.normal(app: ghostty, info: (nil, true))
        let app = AppKind.normal(app: .current, info: (nil, true))
        let appRule = try XCTUnwrap(vm.addAppCustomization(.current))
        vm.setKeyboardRestoreStrategy(.RestorePreviouslyUsedOne, for: [appRule])
        let safari = FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_023)
        let url = try XCTUnwrap(URL(string: "https://docs.example.org"))
        let browserRule = vm.addBrowserRule(
            type: .domain, value: "docs.example.org", sample: url.absoluteString,
            inputSourceId: "", hideIndicator: false, keyboardRestoreStrategy: .RestorePreviouslyUsedOne
        )
        let browser = AppKind.browser(app: safari, info: (nil, true, url, browserRule, false))

        let application = ApplicationVM(preferencesVM: vm, environment: .init(
            frontmostApplication: { nil }, focusedApplication: { nil },
            runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
            probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
            terminalPanelFocus: Self.standardTerminalWindow
        ))
        let indicator = IndicatorVM(
            permissionsVM: vm.permissionsVM, preferencesVM: vm, applicationVM: application,
            inputSourceVM: InputSourceVM(preferencesVM: vm)
        )
        defer { KeyboardShortcuts.removeAllHandlers() }
        withExtendedLifetime(indicator) {
            for context in [terminal, app, browser, shell] {
                vm.cacheKeyboardFor(context, keyboard: source)
                XCTAssertEqual(vm.getAppAutoSwitchKeyboard(context)?.inputSource, source)
            }
            vm.update { $0.isRestorePreviouslyUsedInputSource = false }
            XCTAssertEqual(vm.getAppAutoSwitchKeyboard(terminal)?.inputSource, source)
            XCTAssertEqual(vm.getAppAutoSwitchKeyboard(app)?.inputSource, source)
            XCTAssertEqual(vm.getAppAutoSwitchKeyboard(browser)?.inputSource, source)
            vm.update { $0.isRestorePreviouslyUsedInputSource = true }
            XCTAssertNil(vm.getAppAutoSwitchKeyboard(shell))

            vm.clearKeyboardCache()
            XCTAssertNil(vm.getAppAutoSwitchKeyboard(terminal))
            XCTAssertNil(vm.getAppAutoSwitchKeyboard(app))
            XCTAssertNil(vm.getAppAutoSwitchKeyboard(browser))
        }
    }

    func testTerminalRuleWithoutForcedKeyboardFallsBackToRestoreSetting() throws {
        restoreDefaultsAfterTest(["isRestorePreviouslyUsedInputSource"])
        let preferencesVM = try Self.inMemoryPreferencesVM()
        preferencesVM.update { $0.isRestorePreviouslyUsedInputSource = true }

        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_010)
        let ruleWithoutKeyboard = TerminalRule(
            program: "claude",
            inputSourceId: nil,
            hideIndicator: true
        )
        let terminalKind = AppKind.terminal(
            app: ghostty,
            info: (focusedElement: nil, isFocusOnInputContainer: true, program: TerminalProgram(key: "claude"), rule: ruleWithoutKeyboard)
        )
        XCTAssertTrue(
            preferencesVM.appNeedCacheKeyboard(terminalKind),
            "Terminal rule with no forcedKeyboard and no restoreStrategy should fall back to global/app restore setting"
        )

        let ruleWithKeyboard = TerminalRule(
            program: "claude",
            inputSourceId: InputSource.getCurrentInputSource().persistentIdentifier
        )
        let forcedKind = AppKind.terminal(
            app: ghostty,
            info: (focusedElement: nil, isFocusOnInputContainer: true, program: TerminalProgram(key: "claude"), rule: ruleWithKeyboard)
        )
        XCTAssertFalse(
            preferencesVM.appNeedCacheKeyboard(forcedKind),
            "Terminal rule with forcedKeyboard and no restoreStrategy should not restore cached keyboard"
        )
    }

    func testPunctuationGuidanceTracksBothPermissions() {
        let permissions = PermissionsVM()
        func bannerHeight(accessibility: Bool, monitoring: Bool) -> CGFloat {
            permissions.isAccessibilityEnabled = accessibility
            permissions.isInputMonitoringEnabled = monitoring
            let banner = PunctuationPermissionBanner(permissions: permissions)
            return NSHostingView(rootView: banner.frame(width: 360)).fittingSize.height
        }

        let granted = bannerHeight(accessibility: true, monitoring: true)
        let missingAccessibility = bannerHeight(accessibility: false, monitoring: true)
        let missingMonitoring = bannerHeight(accessibility: true, monitoring: false)
        let both = bannerHeight(accessibility: false, monitoring: false)
        XCTAssertEqual(granted, 0)
        XCTAssertGreaterThan(missingAccessibility, granted)
        XCTAssertGreaterThan(missingMonitoring, granted)
        XCTAssertGreaterThan(both, max(missingAccessibility, missingMonitoring))
    }

    func testCanTurnOffTerminalPunctuationWithoutEnhancedMode() throws {
        let preferencesVM = try Self.inMemoryPreferencesVM()
        restoreDefaultsAfterTest(["isDetectSpotlightLikeApp", "terminalRules"])

        let rule = TerminalRule(program: "vim", forceEnglishPunctuation: true)
        preferencesVM.update {
            $0.isEnhancedModeEnabled = false
            $0.terminalRules = [rule]
        }
        let program = TerminalProgram(key: "vim")
        XCTAssertEqual(preferencesVM.getTerminalRule(program: program)?.forceEnglishPunctuation, true)

        let detail = TerminalRuleDetailPane(selectedRuleIds: .constant([rule.id]))
            .environmentObject(preferencesVM)
            .environmentObject(preferencesVM.permissionsVM)
            .environmentObject(RulesSelectionState())
        try turnOffPunctuation(in: detail)
        XCTAssertNil(preferencesVM.getTerminalRule(program: program))
    }

    func testCanTurnOffAppPunctuationWithoutEnhancedMode() throws {
        let preferencesVM = try Self.inMemoryPreferencesVM()
        restoreDefaultsAfterTest(["isDetectSpotlightLikeApp"])
        preferencesVM.update { $0.isEnhancedModeEnabled = false }
        let rule = preferencesVM.addAppCustomization(URL(fileURLWithPath: "/Applications/Safari.app"), bundleId: "com.apple.Safari")
        preferencesVM.setForceEnglishPunctuation(rule, true)

        let detail = ApplicationDetail(selectedApp: .constant([rule]))
            .environmentObject(preferencesVM)
            .environmentObject(preferencesVM.permissionsVM)
            .environmentObject(RulesSelectionState())
        try turnOffPunctuation(in: detail)
        XCTAssertFalse(rule.shouldForceEnglishPunctuation)
    }

    func testCanTurnOffBrowserPunctuationWithoutEnhancedMode() throws {
        let preferencesVM = try Self.inMemoryPreferencesVM()
        restoreDefaultsAfterTest(["isDetectSpotlightLikeApp"])
        preferencesVM.update { $0.isEnhancedModeEnabled = false }
        let rule = preferencesVM.addBrowserRule(
            type: .domain, value: "docs.example.org", sample: "",
            inputSourceId: "", hideIndicator: false, keyboardRestoreStrategy: nil
        )
        preferencesVM.setBrowserRuleForceEnglishPunctuation(rule, true)

        let detail = BrowserRuleDetailPane(selectedRules: .constant([rule]))
            .environmentObject(preferencesVM)
            .environmentObject(preferencesVM.permissionsVM)
            .environmentObject(RulesSelectionState())
        try turnOffPunctuation(in: detail)
        XCTAssertFalse(rule.forceEnglishPunctuation)
    }

    private func turnOffPunctuation(in detail: some View) throws {
        let window = NSWindow(contentViewController: NSHostingController(rootView: detail))
        window.setContentSize(NSSize(width: 470, height: 800))
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()

        func toggle(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == "Force English Punctuation".i18n() {
                return button
            }
            return view.subviews.lazy.compactMap { toggle(in: $0) }.first
        }

        let content = try XCTUnwrap(window.contentView)
        Self.waitUntil("The punctuation toggle reflects the selected rule") {
            toggle(in: content)?.state == .on
        }
        let button = try XCTUnwrap(toggle(in: content))
        XCTAssertTrue(button.isEnabled)
        guard button.state == .on else { return }
        button.performClick(nil)
    }

    func testInlineRuleEditsAndUndoKeepThePreferencesKeyboardAndRefreshMatchingApps() throws {
        restoreDefaultsAfterTest([
            "isDetectSpotlightLikeApp", "isEnableURLSwitchForSafari", "terminalRules", "enabledTerminals",
            "isRestorePreviouslyUsedInputSource", "systemWideDefaultKeyboardId",
        ])
        let preferences = try Self.inMemoryPreferencesVM()
        let keyboard = try XCTUnwrap(InputSource.sources.first)
        preferences.permissionsVM.isAccessibilityEnabled = true
        preferences.update {
            $0.isEnhancedModeEnabled = true
            $0.isEnableURLSwitchForSafari = true
            $0.enabledTerminals = [Terminal.ghostty.rawValue]
            $0.terminalRules = []
            $0.isRestorePreviouslyUsedInputSource = false
            $0.systemWideDefaultKeyboardId = keyboard.persistentIdentifier
        }
        preferences.terminalPrograms[.ghostty] = TerminalProgram(key: "nvim")
        let browser = preferences.addBrowserRule(
            type: .domain, value: "newta", sample: "", inputSourceId: "", hideIndicator: true, keyboardRestoreStrategy: nil
        )
        var terminal = TerminalRule(program: "nvi", hideIndicator: true)
        preferences.saveTerminalRule(terminal)
        preferences.resetUndoHistory()

        func observing(_ app: NSRunningApplication) -> ApplicationVM {
            ApplicationVM(preferencesVM: preferences, environment: .init(
                frontmostApplication: { app }, focusedApplication: { nil },
                runningApplications: Empty().eraseToAnyPublisher(), isTerminalEnabled: { _ in false },
                probedProgram: { _, _ in TerminalReading(program: nil, pane: nil) },
                terminalPanelFocus: Self.standardTerminalWindow
            ))
        }
        let editor = observing(.current)
        let safari = observing(FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_019))
        let ghostty = observing(FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_020))
        var keyboardRequests: [InputSource] = []
        let observation = editor.$appKind.dropFirst().compactMap { $0 }.sink { app in
            if let request = preferences.getAppAutoSwitchKeyboard(app) {
                keyboardRequests.append(request.inputSource)
            }
        }
        defer { observation.cancel() }

        preferences.updateBrowserRule(
            browser, type: .domain, value: "newtab", sample: "", inputSourceId: "",
            hideIndicator: true, keyboardRestoreStrategy: nil
        )
        XCTAssertTrue(safari.appKind?.getBrowserInfo()?.rule === browser)
        XCTAssertTrue(keyboardRequests.isEmpty)

        terminal.program = "nvim"
        preferences.saveTerminalRule(terminal)
        XCTAssertEqual(ghostty.appKind?.getTerminalInfo()?.rule, terminal)
        XCTAssertTrue(keyboardRequests.isEmpty)

        let undone = expectation(description: "Rule edits undone")
        let undoObservation = preferences.undoRedoChanges.first().sink { undone.fulfill() }
        preferences.undoManager.undo()
        wait(for: [undone], timeout: 2)
        undoObservation.cancel()
        XCTAssertNil(safari.appKind?.getBrowserInfo()?.rule)
        XCTAssertNil(ghostty.appKind?.getTerminalInfo())
        XCTAssertTrue(keyboardRequests.isEmpty)

        XCTAssertNotNil(preferences.addAppCustomization(.current))
        XCTAssertEqual(keyboardRequests, [keyboard])
    }

    func testSafariNewTabRuleRequiresEnhancedMode() throws {
        restoreDefaultsAfterTest(["isDetectSpotlightLikeApp", "isEnableURLSwitchForSafari"])
        let vm = try Self.inMemoryPreferencesVM()
        vm.permissionsVM.isAccessibilityEnabled = true
        vm.update {
            $0.isEnhancedModeEnabled = false
            $0.isEnableURLSwitchForSafari = true
        }
        let safari = FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_018)
        let rule = vm.addBrowserRule(
            type: .domain, value: "newtab", sample: URL.newtab.absoluteString,
            inputSourceId: "", hideIndicator: false, keyboardRestoreStrategy: nil
        )
        vm.setBrowserRuleForceEnglishPunctuation(rule, true)
        let service = PunctuationService(preferencesVM: vm)
        let context = AppKind.from(safari, preferencesVM: vm)
        XCTAssertNil(context.getBrowserInfo())
        XCTAssertFalse(service.shouldEnable(for: context))
        XCTAssertNil(vm.getBrowserURL(safari.bundleIdentifier, application: nil))

        vm.update { $0.isEnhancedModeEnabled = true }
        XCTAssertTrue(vm.isBrowserAndEnabled(safari))
        XCTAssertEqual(vm.getBrowserURL(safari.bundleIdentifier, application: nil), .newtab)
        XCTAssertTrue(vm.getBrowserRule(url: .newtab) === rule)
    }

    func testPunctuationServiceSupportsTerminalBrowserAndActiveAppRules() throws {
        let preferencesVM = try Self.inMemoryPreferencesVM()
        let service = PunctuationService(preferencesVM: preferencesVM)

        let ghostty = FakeApp(bundleIdentifier: Terminal.ghostty.rawValue, pid: 999_011)
        let terminalRule = TerminalRule(program: "claude", forceEnglishPunctuation: true)
        let terminalKind = AppKind.terminal(
            app: ghostty,
            info: (focusedElement: nil, isFocusOnInputContainer: true, program: TerminalProgram(key: "claude"), rule: terminalRule)
        )
        XCTAssertTrue(service.shouldEnable(for: terminalKind))

        let url = try XCTUnwrap(URL(string: "https://docs.example.org"))
        let safari = FakeApp(bundleIdentifier: Browser.Safari.rawValue, pid: 999_012)
        let browserRule = preferencesVM.addBrowserRule(
            type: .domain, value: "docs.example.org", sample: url.absoluteString,
            inputSourceId: "", hideIndicator: false, keyboardRestoreStrategy: nil
        )
        preferencesVM.setBrowserRuleForceEnglishPunctuation(browserRule, true)
        let browserKind = AppKind.browser(app: safari, info: (
            focusedElement: nil, isFocusOnInputContainer: true, url: url,
            rule: preferencesVM.getBrowserRule(url: url), isFocusedOnAddressBar: false
        ))
        XCTAssertTrue(service.shouldEnable(for: browserKind))
        preferencesVM.setBrowserRuleForceEnglishPunctuation(browserRule, false)
        XCTAssertFalse(service.shouldEnable(for: browserKind))

        let appRule = try XCTUnwrap(preferencesVM.addAppCustomization(.current))
        let normal = AppKind.normal(app: .current, info: (focusedElement: nil, isFocusOnInputContainer: true))
        preferencesVM.setForceEnglishPunctuation(appRule, true)
        XCTAssertTrue(service.shouldEnable(for: normal))
        preferencesVM.setDisabled(appRule, true)
        XCTAssertFalse(service.shouldEnable(for: normal))
    }

    private static var standardTerminalWindow: TerminalPanelFocus.Environment {
        .init(
            read: { _, _ in AnyCancellable {} },
            controlAttributes: { _ in .init(isFrontmost: true, focusedWindowSubrole: "AXStandardWindow") }
        )
    }

    static func inMemoryPreferencesVM(
        inputSourceNotificationCenter: NotificationCenter = NotificationCenter()
    ) throws -> PreferencesVM {
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        let defaults = UserDefaults.standard
        let key = UpdateChannelSettings.preferenceKey
        let hadChannelPreference = defaults.object(forKey: key) != nil
        let preferencesVM = PreferencesVM(
            permissionsVM: PermissionsVM(),
            container: container,
            inputSourceNotificationCenter: inputSourceNotificationCenter
        )
        if !hadChannelPreference { defaults.removeObject(forKey: key) }
        preferencesVM.mainStorage.refresh()
        return preferencesVM
    }

    final class OtherInputSource: InputSource {
        override var persistentIdentifier: String { "test.other-input-source" }
    }

    /// An app that isn't running: AX on its pid answers nothing.
    final class FakeApp: NSRunningApplication, @unchecked Sendable {
        private let fakeBundleIdentifier: String
        private let pid: pid_t
        var policy = NSApplication.ActivationPolicy.regular

        init(bundleIdentifier: String, pid: pid_t) {
            fakeBundleIdentifier = bundleIdentifier
            self.pid = pid
            super.init()
        }

        override var bundleIdentifier: String? { fakeBundleIdentifier }
        override var activationPolicy: NSApplication.ActivationPolicy { policy }
        override var processIdentifier: pid_t { pid }
        override var isTerminated: Bool { false }
        // NSRunningApplication compares its own process handle, which fakes don't have.
        override func isEqual(_ object: Any?) -> Bool { (object as AnyObject?) === self }
        override var hash: Int { ObjectIdentifier(self).hashValue }
    }
}
