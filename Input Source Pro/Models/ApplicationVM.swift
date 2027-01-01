import AppKit
import AXSwift
import Combine
import CombineExt
import os

struct SilentUpdateFocus: Equatable {
    let pid: pid_t
    let context: String
}

@MainActor
final class ApplicationVM: ObservableObject {
    @Published private(set) var appKind: AppKind? = nil {
        didSet { appKindNeedsRuleRefresh = false }
    }
    @Published private(set) var appsDiff: AppsDiff = .empty
    private var appKindNeedsRuleRefresh = false

    // A terminal's new probe can still be pending when appKind names the same
    // process from a previous activation. Keep the pick and its own result together.
    private let pickedApplication = CurrentValueSubject<(app: NSRunningApplication, context: AppKind?)?, Never>(nil)

    var punctuationContexts: AnyPublisher<(app: NSRunningApplication, context: AppKind?), Never> {
        pickedApplication.compactMap { $0 }.eraseToAnyPublisher()
    }

    let logger = ISPLogger(category: String(describing: ApplicationVM.self))

    let cancelBag = CancelBag()
    let preferencesVM: PreferencesVM

    /// Reads a terminal's focused pane; run again to confirm a change to a shell.
    typealias TerminalLookup = () -> AnyPublisher<TerminalReading, Never>

    private let terminalProgramChanges = PassthroughSubject<Terminal, Never>()
    private let terminalPaneFocus = PassthroughSubject<pid_t, Never>()
    private let terminalFieldChanges = PassthroughSubject<Void, Never>()
    private enum TerminalField { case panel, secondary, settlingPane, pane, checkingSession, settledSession }
    private var pendingTerminalField: (phase: TerminalField, showHint: Bool)?

    struct TerminalFocus {
        let app: NSRunningApplication
        let paneChanged: Bool
        let resolvedShortcut: Bool
        var fieldChanged = false
    }

    let resolvedTerminalFocus = PassthroughSubject<TerminalFocus, Never>()
    let terminalFocusInvalidated = PassthroughSubject<Void, Never>()

    /// Per terminal, the last focused pane read.
    private var terminalPanes: [Terminal: String] = [:]
    private weak var watchedTerminalApp: NSRunningApplication?
    private struct RestartFocus {
        enum Phase { case resolving, applyingFallback, timedOut }
        let saved: SilentUpdateFocus
        var checkingPanel = false
        var checkingPane = false
        var checkingWebsite = false
        var newKeyboard: (context: AppKind, source: InputSource)?
        private(set) var clientTTYs: [String] = []
        var phase: Phase = .resolving

        var isWaiting: Bool { checkingPanel || checkingPane || checkingWebsite }

        mutating func beginPanelLookup() {
            checkingPane = true
            clientTTYs.removeAll()
        }

        mutating func resolvePane(_ reading: TerminalReading) -> Bool {
            guard checkingPane else { return false }
            if !reading.hasResolvedPane {
                // A shorter or longer prefix is a retry of the same lookup.
                // A different tty at a known depth identifies a new pane.
                let path = reading.clientTTYs.isEmpty ? [reading.pane].compactMap { $0 } : reading.clientTTYs
                if path.starts(with: clientTTYs) { clientTTYs = path }
                if clientTTYs.starts(with: path) { return false }
            }
            checkingPane = false
            return true
        }
    }
    private var focusBeforeUpdate: RestartFocus?
    private var pendingFunctionKeyToggle: (focus: SilentUpdateFocus, mode: FKeyMode)?
    private let resolvedFunctionKeyFocus = PassthroughSubject<AppKind, Never>()

    var functionKeyContexts: AnyPublisher<AppKind?, Never> {
        $appKind.merge(with: resolvedFunctionKeyFocus.map(Optional.some)).eraseToAnyPublisher()
    }

    // Focus notifications remember the last known pane. A restart needs
    // the current one, including a confirmed transition to a search field.
    private var publishedTerminalPane: String?
    private var terminalFocusRevision: UInt64 = 0
    // A delayed terminal publication may adopt an early shortcut only
    // until focus moves or a newer foreground command chooses a keyboard.
    private(set) var shortcutContextRevision: UInt64 = 0

    // A replacement probe can cancel publication of an already running
    // read. Keep its pane identity only for this activation.
    private final class PendingTerminalLookup: @unchecked Sendable {
        // The serial terminal queue can be several reads behind the main
        // thread. Compare the shortcut with reads that actually started.
        private let lock = NSLock()
        private var pane: String?
        private var probe = 0
        private var shortcutProbe = 0
        private var firstProbeAfterTitleChange = 0
        private var skippedPane: String?

        var firstPane: String? { lock.withLock { pane } }
        var hasStarted: Bool { lock.withLock { probe > 0 } }

        @discardableResult
        func startProbe() -> Int {
            lock.withLock {
                probe += 1
                return probe
            }
        }

        func titleChanged() {
            // A title can be the only signal of a pane change. An older
            // read cannot identify the pane for a press after that signal.
            lock.withLock {
                // If a second title arrives after the press but before a
                // new read starts, the pane may have changed on either
                // signal. Keep the old identity to detect a different pane.
                if shortcutProbe > probe {
                    shortcutProbe = probe
                    pane = skippedPane
                }
                firstProbeAfterTitleChange = probe + 1
            }
        }

        func noteShortcut() {
            lock.withLock {
                shortcutProbe = max(probe, firstProbeAfterTitleChange)
                skippedPane = nil
                pane = nil
            }
        }

        func record(_ value: String, from probe: Int) {
            lock.withLock {
                if probe < shortcutProbe {
                    skippedPane = value
                } else if pane == nil {
                    pane = value
                }
            }
        }
    }

    private var pendingTerminalLookup: PendingTerminalLookup?
    private var earlyShortcut: (pid: pid_t, commands: Set<String>)?

    func isPublishedContext(_ context: AppKind) -> Bool {
        // The shortcut reducer can cache its owner on departure, after the
        // restart marker is gone. Only confirm a matching fallback here.
        if let pending = focusBeforeUpdate, pending.checkingPane,
           updateFocus(for: context) != pending.saved { return false }
        return pickedApplication.value?.context?.isSameAppOrWebsite(with: context, detectAddressBar: true) == true
    }

    func isResolvingTerminal(_ app: NSRunningApplication) -> Bool {
        pendingTerminalLookup != nil && watchedTerminalApp?.processIdentifier == app.processIdentifier
    }

    func noteEarlyShortcut(in app: NSRunningApplication) {
        guard let terminal = Terminal(app), environment.isTerminalEnabled(terminal) else {
            earlyShortcut = nil
            return
        }
        if isResolvingTerminal(app) { pendingTerminalLookup?.noteShortcut() }
        earlyShortcut = (app.processIdentifier, [])
    }

    private var terminalFocusSettleUntil: TimeInterval = 0
    private var lastTerminalHandback: TimeInterval?
    private struct PaneKeyboardObservation {
        let id = UUID()
        let app: NSRunningApplication
        let terminal: Terminal
        let tty: String
        let writer: TerminalProcess.Identity
        var source: InputSource
        let epoch: UInt64
        let shortcutTarget: InputSource?
    }
    private enum PaneKeyboard {
        case verifying(PaneKeyboardObservation)
        case verified(PaneKeyboardObservation)
        case superseded(tty: String, shortcut: InputSource)

        var observation: PaneKeyboardObservation? {
            switch self {
            case let .verifying(value), let .verified(value): return value
            case .superseded: return nil
            }
        }

        func supersedes(_ source: InputSource?, unconfirmed: InputSource?, on tty: String) -> Bool {
            guard case let .superseded(pane, shortcut) = self, pane == tty else { return false }
            return shortcut == source || shortcut == unconfirmed
        }
    }
    private var paneKeyboard: PaneKeyboard?
    private var verifyingPaneKeyboard = false
    private struct FocusedControlWriter {
        let app: NSRunningApplication
        let tty: String
        let writer: TerminalProcess.Identity
        let focusRevision: UInt64
    }
    private let terminalRefreshes = PassthroughSubject<Void, Never>()
    private let herdrFocusChanges = PassthroughSubject<HerdrDesktop.Focus, Never>()
    private let terminalControlRechecks = PassthroughSubject<Terminal, Never>()
    private enum PendingControl { case reapply, verifyOnly }
    private var terminalControlPendingTTYs = [String: PendingControl]()
    private let terminalWriterChanges = PassthroughSubject<Void, Never>()
    /// Sources a program switched its focused pane to; `IndicatorVM` selects them.
    let terminalSwitches = PassthroughSubject<InputSource, Never>()
    private let terminalProgramGate = TerminalProgramGate {
        Timer.delay(seconds: ApplicationVM.terminalShellConfirmationDelay).mapToVoid().eraseToAnyPublisher()
    }
    private lazy var terminalWatcher = TerminalWatcher(
        environment: environment.terminalWatcher,
        refresh: { [weak self] in self?.requestTerminalRefresh(paneMayHaveChanged: $0) },
        focusHerdr: { [weak self] in self?.herdrFocusChanges.send($0) }
    )
    /// Terminals whose program was forgotten and is being read again: the read publishes
    /// what it finds even when that is no change, and the wait publishes if no read answers.
    private var terminalRepublishes: [Terminal: AnyCancellable] = [:]
    private lazy var terminalPanelFocus = TerminalPanelFocus(
        environment: environment.terminalPanelFocus,
        evaluated: { [weak self] in self?.finishRestartPanelCheck($0) }
    ) { [weak self] in
        self?.receiveTerminalPanel($0)
    }
    private let terminalPanelChanges = PassthroughSubject<Void, Never>()
    /// Fallbacks for a panel that hides without a notification, while one has focus.
    private var terminalPanelRecheck: AnyCancellable?

    lazy var windowAXNotificationPublisher = ApplicationVM
        .createWindowAXNotificationPublisher(preferencesVM: preferencesVM)

    /// What picking the app rules apply to reads from the system; tests fake it.
    struct Environment {
        var frontmostApplication: () -> NSRunningApplication?
        /// The system-wide focused app when enhanced mode is on, else nil.
        var focusedApplication: () -> NSRunningApplication?
        var runningApplications: AnyPublisher<[NSRunningApplication], Never>
        var isTerminalEnabled: (Terminal) -> Bool
        /// Asks a terminal for its focused pane; runs off the main thread.
        var probedProgram: (Terminal, pid_t) -> TerminalReading
        var terminalPanelFocus: TerminalPanelFocus.Environment
        var terminalChanges: @MainActor (NSRunningApplication, Terminal) -> AnyPublisher<NSRunningApplication.WatchAXOutput, Never> = { app, terminal in
            app.watchAX([
                .focusedUIElementChanged,
                .focusedWindowChanged,
                .titleChanged,
                .windowCreated,
            ], [.application, .window], attachImmediately: terminal == .rex)
        }
        var terminalWatcher: TerminalWatcher.Environment = .live()
        var readContext: @MainActor (NSRunningApplication, PreferencesVM) -> AppKind = {
            .from($0, preferencesVM: $1)
        }
        var browserChanges: @MainActor (NSRunningApplication, PreferencesVM) -> AnyPublisher<NSRunningApplication, Never> = {
            app, preferencesVM in
            Timer
                .interval(seconds: 1)
                .prepend(Date())
                .compactMap { _ in app.focusedUIElement(preferencesVM: preferencesVM) }
                .first()
                .flatMapLatest { _ in
                    // ⌘L right after switching to the browser moves focus into the address bar. Skip the
                    // default 0.5s attach delay (the browser already answers AX) and re-read once attached.
                    app.watchAX([
                        .focusedUIElementChanged,
                        .titleChanged,
                        .windowCreated,
                    ], [.application, .window], attachImmediately: true)
                        .filter { $0.notification != .windowCreated }
                        .map { event in event.runningApp }
                }
                .eraseToAnyPublisher()
        }
        /// The process a program's command is traced back to, with its tty.
        var ttyOwner: (pid_t) -> TerminalProcess.TTYOwner? = { TerminalProcess.ttyOwner(ofPID: $0) }
        /// Where a controlling program's process stands on its tty.
        var jobState: (pid_t, String) -> TerminalProcess.JobState = TerminalProcess.jobState
        var temporaryInputWindowInProgress: () -> Bool = { false }
        var isTemporaryInputWindowActivation: @MainActor (NSRunningApplication) -> Bool = {
            InputSourceSwitcher.isTemporaryInputWindowApplicationActivation($0)
        }
        var temporaryInputWindowRestored: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
        var inputSourceForReconciliation: @MainActor () -> InputSource = { InputSourceSwitcher.inputSourceForReconciliation() }
        var privateSelection: @MainActor () -> InputSourceSwitcher.PrivateSelectionQueue<InputSource>.Status = {
            InputSourceSwitcher.privateSelectionStatus
        }
        var hasPendingShortcut: @MainActor () -> Bool = { InputSourceSwitcher.pendingShortcut != nil }
        var hasKeyboardFocus: (pid_t) -> Bool = { _ in true }
        var restartFocusTimeout: () -> AnyPublisher<Void, Never> = {
            Timer.delay(seconds: 5).mapToVoid().eraseToAnyPublisher()
        }
        var activationRechecks: () -> AnyPublisher<Void, Never> = {
            // Keep one check at the end of the AX focus window even if the
            // three quick reads finish before Accessibility catches up.
            Timer.interval(seconds: 0.04)
                .prefix(3)
                .merge(with: Timer.delay(seconds: 0.8))
                .mapToVoid()
                .eraseToAnyPublisher()
        }

        @MainActor static func live(_ preferencesVM: PreferencesVM) -> Self {
            Self(
                frontmostApplication: { NSWorkspace.shared.frontmostApplication },
                focusedApplication: {
                    guard preferencesVM.preferences.isEnhancedModeEnabled,
                          let elm: UIElement = try? systemWideElement.attribute(.focusedApplication),
                          let pid = try? elm.pid()
                    else { return nil }
                    return NSRunningApplication(processIdentifier: pid)
                },
                runningApplications: NSWorkspace.shared.publisher(for: \.runningApplications).eraseToAnyPublisher(),
                isTerminalEnabled: preferencesVM.isTerminalEnabled,
                probedProgram: TerminalProbe.program,
                terminalPanelFocus: .live,
                temporaryInputWindowInProgress: { InputSourceSwitcher.isTemporaryInputWindowInProgress },
                temporaryInputWindowRestored: InputSourceSwitcher.temporaryInputWindowRestored,
                hasKeyboardFocus: { pid in
                    if let focused = PrivateInputSourceSelector.keyFocusPID() { return focused == pid }
                    guard let app: UIElement = try? systemWideElement.attribute(.focusedApplication) else { return false }
                    return (try? app.pid()) == pid
                }
            )
        }
    }

    private let environment: Environment
    /// The running terminals `terminalPanelFocus` watches.
    private var panelTerminals: [NSRunningApplication] = []

    init(preferencesVM: PreferencesVM, environment: Environment? = nil) {
        self.preferencesVM = preferencesVM
        self.environment = environment ?? .live(preferencesVM)
        appKind = .from(self.environment.frontmostApplication(), preferencesVM: preferencesVM)

        preferencesVM.focusForSilentRestart = { [weak self] in
            guard let self, let app = self.appKind else { return nil }
            return self.updateFocus(for: app)
        }

        // A pop can empty the stack before a fresh pane read can apply its return.
        preferencesVM.hasDeferredTerminalReturn = { [weak self] in
            guard let self, let terminal = self.watchedTerminalApp.flatMap(Terminal.init) else { return false }
            return self.terminalControlPendingTTYs.keys.contains { tty in
                guard let writer = self.preferencesVM.terminalControl.unverifiedPopWriter(on: tty, in: terminal) else { return false }
                return self.terminalWriterState(writer, on: tty) != .gone
            }
        }

        activateAccessibilitiesForCurrentApp()
        watchApplicationChange()
        watchTerminalPanels()
        watchRuntimeRuleChange()
        watchAppsDiffChange()
    }
}

extension ApplicationVM {
    private var activationRecheckApp: NSRunningApplication? {
        guard preferencesVM.terminalPanel == nil, !environment.temporaryInputWindowInProgress(),
              let front = environment.frontmostApplication(), front.processIdentifier != getpid(),
              pickedApplication.value?.app.processIdentifier != front.processIdentifier else { return nil }
        return front
    }

    private func readTerminalContext(_ app: NSRunningApplication) -> AppKind {
        // The program is already known. Switch the tap before reading AX focus
        // so typing in a new pane cannot use the previous program's rule.
        let context = AppKind.terminalOrNormal(app, preferencesVM: preferencesVM)
        // The grace timer can confirm an unchanged shell. A shortcut
        // pressed during the lookup still needs that first publication.
        if earlyShortcut?.pid == app.processIdentifier, isResolvingTerminal(app), pickedApplication.value?.context == nil {
            appKindNeedsRuleRefresh = true
        }
        pickedApplication.send((app, context))
        return environment.readContext(app, preferencesVM)
    }

    private func readBrowserContext(_ app: NSRunningApplication, refreshingRules: Bool = false) -> AppKind {
        let previous = pickedApplication.value?.context
        // A title or focus event can mean a new tab in the same process.
        // The tap can still receive keys while the browser answers AX.
        if previous != nil { pickedApplication.send((app, nil)) }
        let next = environment.readContext(app, preferencesVM)
        // Suggestions in the address bar are not navigations.
        if !refreshingRules, let previous, previous.getBrowserInfo()?.isFocusedOnAddressBar == true,
           next.getBrowserInfo()?.isFocusedOnAddressBar == true {
            return previous
        }
        return next
    }

    func updateFocus(for kind: AppKind) -> SilentUpdateFocus {
        let app = kind.getApp()
        let browser = kind.getBrowserInfo()
        let terminal = kind.getTerminalInfo()
        let pane = terminal?.program.pane ?? Terminal(app).flatMap {
            watchedTerminalApp == app ? publishedTerminalPane ?? preferencesVM.terminalTTYs[$0] : nil
        }
        // Use the rule's persistent record ID or, for unruled pages, the same
        // host as the keyboard cache. Only the comparison token leaves memory.
        let website = browser.flatMap { page -> String? in
            // Suggestions can change the reported URL without leaving the address bar.
            guard !page.isFocusedOnAddressBar else { return nil }
            return page.rule?.objectID.uriRepresentation().absoluteString ?? kind.getId()
        }
        let context = [
            app.bundleIdentifier ?? "", terminal?.rule?.id.uuidString ?? "", pane ?? "",
            website ?? "",
            browser?.isFocusedOnAddressBar == true ? "address" : "",
        ].joined(separator: "\0").sha256()
        return SilentUpdateFocus(pid: app.processIdentifier, context: context)
    }

    private func isWaitingForPage(_ kind: AppKind) -> Bool {
        guard let page = kind.getBrowserInfo() else { return true }
        // Safari also returns the new-tab URL when AX cannot read its window.
        guard !page.isFocusedOnAddressBar, let id = kind.getApp().bundleIdentifier,
              let fallback = Browser(rawValue: id)?.fallbackTabURL else { return false }
        return page.url == fallback
    }

    func preserveKeyboardAfterUpdate(_ focus: SilentUpdateFocus) {
        // Ghostty's quick terminal can cover any app, including Ghostty's own
        // window. Its initial AX read can finish after the window's pane probe.
        let checkingPanel = panelTerminals.contains { $0.processIdentifier == focus.pid && Terminal($0) == .ghostty }
        guard checkingPanel || appKind?.getApp().processIdentifier == focus.pid else { return }
        // A browser's first AX read may identify the app before its page.
        // Defer the app rule only if the saved context was more specific.
        let checkingWebsite = appKind.map { kind in
            kind.getApp().processIdentifier == focus.pid && NSApplication.isBrowser(kind.getApp()) &&
                isWaitingForPage(kind) && updateFocus(for: kind) != focus
        } ?? false
        let pending = RestartFocus(
            saved: focus, checkingPanel: checkingPanel,
            checkingPane: watchedTerminalApp?.processIdentifier == focus.pid, checkingWebsite: checkingWebsite
        )
        focusBeforeUpdate = pending
        guard pending.isWaiting else { return }
        // An unavailable terminal might never identify its pane. Give the
        // activation probes time, then apply the current rule once.
        environment.restartFocusTimeout().first().sink { [weak self] in
            guard let self, let pending = self.focusBeforeUpdate, pending.isWaiting else { return }
            guard let current = self.appKind else {
                self.focusBeforeUpdate = nil
                return
            }
            // A page or pane can still answer after the function-key deadline.
            // Keep its identity to continue a newer keyboard or function-key choice.
            if self.hasNewKeyboardChoice(pending) {
                self.focusBeforeUpdate?.phase = .timedOut
                self.resolvedFunctionKeyFocus.send(current)
                return
            }
            // Compare the fallback once, but keep the unfinished lookup for
            // a shortcut or manual choice made after this deadline.
            self.focusBeforeUpdate?.phase = .applyingFallback
            self.appKind = current
        }
        .store(in: cancelBag)
    }

    private func finishRestartPanelCheck(_ pid: pid_t) {
        guard var pending = focusBeforeUpdate, pending.checkingPanel, pending.saved.pid == pid else { return }
        pending.checkingPanel = false
        // A panel starts a fresh pane lookup. Discard any answer from the
        // window behind it. Otherwise the original app may already be ready.
        if preferencesVM.terminalPanel?.processIdentifier == pid { pending.beginPanelLookup() }
        focusBeforeUpdate = pending
        if shouldRepublishRestartFocus(unchanged: appKind), let current = appKind { appKind = current }
    }

    private func hasNewKeyboardChoice(_ pending: RestartFocus) -> Bool {
        pending.newKeyboard != nil || environment.hasPendingShortcut() || environment.privateSelection().inFlightShortcut != nil
    }

    private func shouldRepublishRestartFocus(unchanged: AppKind?) -> Bool {
        guard let pending = focusBeforeUpdate, !pending.isWaiting else { return false }
        // A late shell can confirm the same generic app whose fallback ran
        // at the deadline. Only a newer choice still needs reconciliation.
        guard pending.phase == .timedOut, !hasNewKeyboardChoice(pending) else { return true }
        focusBeforeUpdate = nil
        // A changed program will publish its own context. An unchanged shell
        // can settle the toggle without replaying the keyboard rule.
        if pendingFunctionKeyToggle != nil, let unchanged { resolvedFunctionKeyFocus.send(unchanged) }
        return false
    }

    func keyboardRule(for kind: AppKind) -> PreferencesVM.AppAutoSwitchKeyboardStatus? {
        // After the deadline only continuesKeyboardChoiceAfterUpdate may
        // claim the saved focus. An ordinary activation applies its rule.
        if focusBeforeUpdate?.phase == .timedOut {
            // A multiplexer client can appear before its inner pane. Apply
            // the fallback rule, but keep tracking choices until it answers.
            if !isWaitingForKeyboardContext(for: kind) { focusBeforeUpdate = nil }
            return preferencesVM.getAppAutoSwitchKeyboard(kind)
        }
        guard !shouldPreserveKeyboardAfterUpdate(for: kind) else { return nil }
        return preferencesVM.getAppAutoSwitchKeyboard(kind)
    }

    func continuesKeyboardChoiceAfterUpdate(for kind: AppKind, awaitingShortcut: Bool) -> Bool {
        // Replaying the focus of a shortcut still in flight would cancel it
        // and select the previous source even when there is no keyboard rule.
        (awaitingShortcut || focusBeforeUpdate?.newKeyboard != nil) && shouldPreserveKeyboardAfterUpdate(for: kind)
    }

    func isResolvingUpdateFocus(for kind: AppKind) -> Bool {
        focusBeforeUpdate?.phase == .resolving && isWaitingForKeyboardContext(for: kind)
    }

    func noteFunctionKeyToggle(_ mode: FKeyMode) {
        guard let pending = focusBeforeUpdate, pending.isWaiting else { return }
        // The keyboard observer can consume the restart focus before function keys see the answer.
        pendingFunctionKeyToggle = (pending.saved, mode)
    }

    func continuesFunctionKeyToggle(for kind: AppKind, defaultMode: FKeyMode) -> Bool {
        guard let toggle = pendingFunctionKeyToggle else { return false }
        if toggle.mode == defaultMode, isWaitingForKeyboardContext(for: kind) { return true }
        pendingFunctionKeyToggle = nil
        return toggle.mode == defaultMode && toggle.focus == updateFocus(for: kind)
    }

    private func isWaitingForKeyboardContext(for kind: AppKind) -> Bool {
        guard let pending = focusBeforeUpdate else { return false }
        return pending.checkingPanel || pending.checkingPane || (pending.checkingWebsite && isWaitingForPage(kind))
    }

    private func shouldPreserveKeyboardAfterUpdate(for kind: AppKind) -> Bool {
        guard let pending = focusBeforeUpdate else { return false }
        if pending.phase == .applyingFallback {
            // An unreachable multiplexer may still have the same outer pane.
            focusBeforeUpdate?.phase = .timedOut
        } else {
            guard !isWaitingForKeyboardContext(for: kind) else { return true }
            focusBeforeUpdate = nil
        }
        return preferencesVM.controlledTerminalPane(kind) == nil && pending.saved == updateFocus(for: kind)
    }

    private func watchApplicationChange() {
        let preferencesVM = preferencesVM
        let environment = environment
        let axNotification = windowAXNotificationPublisher
            .mapToVoid()

        // A different app can already be in front when the temporary window
        // closes. It won't activate again. Leave same-app handbacks to the pane watcher.
        let changedDuringHandback = environment.temporaryInputWindowRestored
            .compactMap { [weak self] in self?.activationRecheckApp }
            .map(Optional.some)

        // Workspace and AX can both still name the previous app. Skip the AX
        // read when they agree, but keep the remaining checks for a late change.
        let activations = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
            .map { _ in environment.frontmostApplication() }
            .merge(with: changedDuringHandback)
            .flatMapLatest { [weak self] front in
                environment.activationRechecks().prefix(4)
                    .compactMap { [weak self] in self?.activationRecheckApp }
                    .map(Optional.some)
                    .prepend(front)
            }

        let activeSpaceDidChangeNotification = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
            .mapToVoid()

        // focusedApplication lags AX events, so re-read it a few times after each one.
        let axNotificationBurst = axNotification
            .flatMapLatest { _ in
                Timer.interval(seconds: 0.04)
                    .prepend(Date())
                    .prefix(21) // ~0.8 s
                    .mapToVoid()
            }

        let applications = Publishers
            .MergeMany([
                axNotificationBurst.eraseToAnyPublisher(),
                activeSpaceDidChangeNotification.eraseToAnyPublisher(),
                terminalPanelChanges.eraseToAnyPublisher(),
                // A terminal's switch flipped while it is in front starts or stops its watch.
                preferencesVM.runtimeRuleChanges,
            ])
            // Watch the current app at launch as well as on later changes.
            .prepend(())
            .map { _ in environment.frontmostApplication() }
            .merge(with: activations)
            .compactMap { frontmost -> NSRunningApplication? in
                let app = Self.ruledApp(
                    front: frontmost,
                    isOwn: frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                    panel: preferencesVM.terminalPanel
                ) { environment.focusedApplication() ?? frontmost }
                guard let app, !environment.isTemporaryInputWindowActivation(app) else { return nil }
                return app
            }
            .eraseToAnyPublisher()

        Self.frontmostSubscriptions(
            applications: applications,
            watchedTerminal: { app in Terminal(app).flatMap { environment.isTerminalEnabled($0) ? $0 : nil } },
            subscribe: { [weak self] app, terminal -> AnyPublisher<AppKind, Never> in
                guard let self else { return Empty().eraseToAnyPublisher() }

                if let early = self.earlyShortcut, early.pid != app.processIdentifier || terminal == nil {
                    self.earlyShortcut = nil
                    self.shortcutContextRevision &+= 1
                }
                self.pendingTerminalLookup = nil
                self.pendingTerminalField = nil
                if app.processIdentifier != self.pendingFunctionKeyToggle?.focus.pid {
                    self.pendingFunctionKeyToggle = nil
                }
                if let pending = self.focusBeforeUpdate, app.processIdentifier != pending.saved.pid {
                    // A terminal without Automation permission may never answer.
                    // On departure its fallback context is the only one we saw.
                    if pending.checkingPane, !pending.checkingPanel,
                       let choice = pending.newKeyboard, choice.context.getApp().processIdentifier == pending.saved.pid,
                       choice.context.isSameAppOrWebsite(with: self.appKind),
                       self.updateFocus(for: choice.context) == pending.saved {
                        preferencesVM.cacheKeyboardFor(choice.context, keyboard: choice.source)
                    }
                    // If the panel closed before its pane answered, the window
                    // underneath is still published but its rule never ran.
                    self.focusBeforeUpdate = app == self.appKind?.getApp() ? RestartFocus(saved: pending.saved) : nil
                }
                self.watchedTerminalApp = terminal == nil ? nil : app
                self.lastTerminalHandback = nil
                self.terminalControlPendingTTYs.removeAll()
                self.terminalFocusDidChange()
                // Retarget the tap before a synchronous AX read can block the main
                // thread. Page and program rules wait for this pick's own result.
                self.pickedApplication.send((app, nil))
                if let terminal {
                    return self.watchTerminalProgram(app, terminal)
                }

                guard let browser = NSApplication.getBrowser(app)
                else { return Just(.from(app, preferencesVM: preferencesVM)).eraseToAnyPublisher() }

                // A switch can change the current page's rules without an AX event.
                // Both @UserDefault switches are written before $preferences publishes.
                let browserSettingChanges = preferencesVM.$preferences
                    .map { $0.isEnhancedModeEnabled && preferencesVM.isBrowserEnabled(browser) }
                    .removeDuplicates()
                    .dropFirst()
                    .map { _ in app }

                return environment.browserChanges(app, preferencesVM)
                    .prepend(app)
                    .merge(with: browserSettingChanges)
                    .compactMap { [weak self] app in self?.readBrowserContext(app) }
                    .eraseToAnyPublisher()
            }
        )
            .sink { [weak self] next in
                guard let self else { return }
                let changedContext = self.appKindNeedsRuleRefresh || !next.isSameAppOrWebsite(with: self.appKind, detectAddressBar: true)
                let changed = self.shouldRepublishRestartFocus(unchanged: changedContext ? nil : next) || changedContext
                // The first result confirms this pick even when the program or page
                // matches the last one the indicator saw before switching away.
                if changed || self.pickedApplication.value?.context == nil {
                    self.pickedApplication.send((next.getApp(), next))
                }
                if changed { self.appKind = next }
            }
            .store(in: cancelBag)
    }
}

extension ApplicationVM {
    /// The app rules apply to: ISP's own window when it is in front, else a
    /// terminal's focused floating panel, else the focused app.
    static func ruledApp<App>(front: App?, isOwn: Bool, panel: App?, focused: () -> App?) -> App? {
        if isOwn { return front }
        return panel ?? focused()
    }

    /// One subscription for the app rules apply to, picked again on each
    /// evaluation. It is rebuilt when the app changes, or when whether Terminal
    /// Rules watch it does (its switch flipped while it is in front).
    static func frontmostSubscriptions<App: Equatable, Output>(
        applications: AnyPublisher<App, Never>,
        watchedTerminal: @escaping (App) -> Terminal?,
        subscribe: @escaping (App, Terminal?) -> AnyPublisher<Output, Never>
    ) -> AnyPublisher<Output, Never> {
        applications
            .map { app in (app: app, terminal: watchedTerminal(app)) }
            .removeDuplicates { (a: (app: App, terminal: Terminal?), b: (app: App, terminal: Terminal?)) in
                a.app == b.app && a.terminal == b.terminal
            }
            .flatMapLatest { (pick: (app: App, terminal: Terminal?)) in subscribe(pick.app, pick.terminal) }
            .eraseToAnyPublisher()
    }
}

extension ApplicationVM {
    /// Watches every running terminal with Terminal Rules on for a floating
    /// panel taking focus (Ghostty's quick terminal); see `TerminalPanelFocus`.
    private func watchTerminalPanels() {
        let environment = environment
        let enabledTerminals = preferencesVM.runtimeRuleChanges
            .prepend(())
            .map { Terminal.allCases.filter(environment.isTerminalEnabled) }

        environment.runningApplications
            .combineLatest(enabledTerminals) { apps, enabled in
                apps.filter { Terminal($0).map(enabled.contains) == true }
            }
            .removeDuplicates()
            .flatMapLatest { [weak self] apps -> AnyPublisher<pid_t, Never> in
                self?.panelTerminals = apps
                self?.terminalPanelFocus.watch(Set(apps.map(\.processIdentifier)))
                return Publishers.MergeMany(apps.map { app in
                    app.watchAX(TerminalPanelFocus.notifications, [.application, .window])
                        .mapToVoid()
                        // Once on watch too: ISP may start with the panel up.
                        .prepend(())
                        .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
                        .map { app.processIdentifier }
                })
                .eraseToAnyPublisher()
            }
            .sink { [weak self] in self?.terminalPanelFocus.evaluate($0) }
            .store(in: cancelBag)
    }

    private func receiveTerminalPanel(_ pid: pid_t?) {
        let panel = pid.flatMap { pid in panelTerminals.first { $0.processIdentifier == pid } }
        IndicatorDiagnostics.record("terminal.panel bundle=\((panel ?? preferencesVM.terminalPanel)?.bundleIdentifier ?? "-") focused=\(panel != nil)")
        // The program last read belongs to the other side of the panel: forget it, and
        // probe this side next (in order with the reads on the queue).
        // The first AX report can simply confirm the keyboard owner
        // already identified by the shortcut over a different front app.
        let initialPanel = preferencesVM.terminalPanel == nil && panel != nil &&
            panel?.processIdentifier != environment.frontmostApplication()?.processIdentifier
        // A delayed placement still belongs to the side we just left. A
        // shortcut sent to a newly discovered panel already belongs there.
        if !initialPanel || earlyShortcut?.pid != pid, pickedApplication.value?.app.processIdentifier != getpid() {
            terminalFocusInvalidated.send(())
        }
        pendingTerminalField = nil
        terminalFocusDidChange(paneMayHaveChanged: !initialPanel)
        for (app, isFocused) in [(preferencesVM.terminalPanel, false), (panel, true)] {
            guard let app, let terminal = Terminal(app) else { continue }
            TerminalProcess.queue.async { terminal.setPanelFocused(isFocused) }
            awaitTerminalProgram(terminal)
            // The two AX observers can report the field before or after
            // panel detection. The confirmed transition itself identifies
            // the new field even when a Ghostty split has no pane ID.
            if terminal == .ghostty, watchedTerminalApp == app, appKind?.getApp() == app,
               environment.frontmostApplication() == app {
                pendingTerminalField = (.panel, true)
            }
            // A panel and its window share one subscription. Keep the keyboard
            // context until the probe answers, but drop the old program's punctuation now.
            if let pick = pickedApplication.value, pick.app == app, pick.context != nil {
                pickedApplication.send((app, nil))
            }
        }
        preferencesVM.terminalPanel = panel
        // Re-evaluates the frontmost app, which the panel now stands in for or hands back to.
        terminalPanelChanges.send(())

        // While the panel has focus, another app's activation and a slow poll
        // re-evaluate too, in case it hides without a notification.
        terminalPanelRecheck = pid.map { pid in
            NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
                .mapToVoid()
                .merge(with: Timer.interval(seconds: Self.terminalPanelRecheckInterval).mapToVoid())
                .sink { [weak self] _ in self?.terminalPanelFocus.evaluate(pid) }
        }
    }

    static let terminalPanelRecheckInterval: TimeInterval = 0.5

    /// TIS can announce the new window's source before its app or pane is published.
    func cacheKeyboardFor(
        _ context: AppKind,
        keyboard: InputSource,
        reason: SourceReconciliationCore.CacheReason = .observation
    ) {
        // Provisional app selections must not train the keyboard cache. A
        // newer shortcut or manual choice also supersedes the deferred rule.
        if focusBeforeUpdate != nil {
            guard reason != .selection else { return }
            // Keep the identity until the page or pane answers. Only a real
            // context change should apply another rule over this choice.
            if isWaitingForKeyboardContext(for: context) {
                focusBeforeUpdate?.newKeyboard = (context, keyboard)
                // Reconciliation caches the choice when the saved context
                // is confirmed. The provisional shell may have its own rule.
                return
            }
            focusBeforeUpdate = nil
        }
        let previous = paneKeyboard
        paneKeyboard = nil
        let selection = environment.privateSelection()
        guard keyboard != selection.unconfirmedBaseline else { return }
        guard let pane = preferencesVM.controlledTerminalPane(context) else {
            preferencesVM.cacheKeyboardFor(context, keyboard: keyboard)
            return
        }
        let app = context.getApp()
        if reason == .observation,
           previous?.supersedes(keyboard, unconfirmed: selection.unconfirmedShortcut, on: pane.tty) == true {
            paneKeyboard = previous
            return
        }
        if reason == .observation, var observation = previous?.observation, let target = observation.shortcutTarget,
           target == keyboard || target == selection.unconfirmedShortcut,
           observation.app == app, observation.terminal == pane.terminal, observation.tty == pane.tty {
            if case .verifying = previous {
                observation.source = keyboard
                paneKeyboard = .verifying(observation)
                return
            }
            guard isCurrentWriter(observation),
                  preferencesVM.terminalControl.current(on: pane.tty, in: pane.terminal) == observation.source else { return }
            preferencesVM.terminalControl.follow(keyboard, on: pane.tty, in: pane.terminal)
            if target == selection.unconfirmedShortcut {
                observation.source = keyboard
                paneKeyboard = .verified(observation)
            }
            return
        }
        guard selection.unconfirmedShortcut != nil || preferencesVM.terminalControl.current(on: pane.tty, in: pane.terminal) != keyboard,
              currentTerminalForControl() == app,
              let writer = preferencesVM.terminalControl.activeWriter(on: pane.tty, in: pane.terminal) else { return }
        paneKeyboard = .verifying(PaneKeyboardObservation(
            app: app, terminal: pane.terminal, tty: pane.tty, writer: writer, source: keyboard,
            epoch: preferencesVM.terminalControl.epoch,
            shortcutTarget: reason == .shortcut ? keyboard : selection.unconfirmedShortcut
        ))
        guard !verifyingPaneKeyboard else { return }
        verifyingPaneKeyboard = true
        Task { @MainActor in
            defer { verifyingPaneKeyboard = false }
            while case let .verifying(observation) = paneKeyboard {
                let reading = await verifiedTerminalReading(for: observation.app)
                guard case let .verifying(current) = paneKeyboard, current.id == observation.id else { continue }
                guard let tty = reading?.tty, tty == current.tty else {
                    paneKeyboard = nil
                    continue
                }
                followObservedKeyboard(in: observation.app, on: tty)
            }
        }
    }

    private func followObservedKeyboard(in app: NSRunningApplication, on tty: String) {
        guard case let .verifying(observation) = paneKeyboard, observation.app == app, observation.tty == tty else { return }
        paneKeyboard = nil
        guard currentTerminalForControl() == app, isCurrentWriter(observation) else { return }
        let actual = environment.inputSourceForReconciliation()
        guard actual == observation.source || actual == observation.shortcutTarget else { return }
        preferencesVM.terminalControl.follow(actual, on: tty, in: observation.terminal)
        if observation.shortcutTarget != nil, actual == observation.source { paneKeyboard = .verified(observation) }
    }

    private func isCurrentWriter(_ observation: PaneKeyboardObservation) -> Bool {
        preferencesVM.terminalControl.acceptsCommands(from: observation.epoch, in: observation.terminal)
            && preferencesVM.terminalControl.activeWriter(on: observation.tty, in: observation.terminal) == observation.writer
            && terminalWriterState(observation.writer, on: observation.tty) == .foreground
    }

    /// What programs wrote on the control pipe: `isp:` lines, handled in order.
    /// Writes that queued up between reads arrive together; other lines are ignored.
    func receiveTerminalControl(lines: String) async {
        let epoch = preferencesVM.terminalControl.epoch
        guard preferencesVM.terminalControl.acceptsCommands(from: epoch) else { return }
        let messages = lines.split { $0 == "\n" || $0 == "\r\n" }.compactMap(TerminalControlCommand.init(line:))
        guard !messages.isEmpty else { return }
        var remaining = messages[...]
        var previousFocus = appKind.flatMap { context -> FocusedControlWriter? in
            guard let pane = preferencesVM.controlledTerminalPane(context),
                  preferencesVM.focusedTerminalTTY(pane.terminal) == pane.tty,
                  let writer = preferencesVM.terminalControl.activeWriter(on: pane.tty, in: pane.terminal),
                  context.getApp() == currentTerminalForControl() else { return nil }
            return FocusedControlWriter(app: context.getApp(), tty: pane.tty, writer: writer, focusRevision: terminalFocusRevision)
        }
        while !remaining.isEmpty {
            let waiting = environment.temporaryInputWindowInProgress()
            var windowStillOpen = waiting
            if let app = watchedTerminalApp {
                if waiting {
                    // A first push needs the live source of the pane we're returning to.
                    // The FIFO already holds later batches while this delivery is suspended.
                    let handback = environment.temporaryInputWindowRestored
                        .merge(with: Timer.delay(seconds: 1).mapToVoid())
                        .first()
                    for await _ in handback.values { break }
                    windowStillOpen = environment.temporaryInputWindowInProgress()
                }
                // A terminal's focus-gained hook can write after the window is
                // already closed, while AX still names ISP as the focused app.
                let recentlyRestored = lastTerminalHandback.map { ProcessInfo.processInfo.systemUptime - $0 <= 0.8 } ?? false
                if (waiting || recentlyRestored) && !windowStillOpen {
                    for await _ in settledHandback(for: app).values { break }
                }
            }
            await receiveTerminalControl(&remaining, epoch: epoch, windowStillOpen: windowStillOpen, previousFocus: &previousFocus)
        }
    }

    /// NSWorkspace can report the terminal in front while AX still reports ISP.
    /// Give AX the same 0.8s settling window as the app activation observer.
    private func settledHandback(for app: NSRunningApplication) -> AnyPublisher<Void, Never> {
        Timer.interval(seconds: 0.04)
            .prepend(Date())
            .prefix(21)
            .first { [weak self] _ in
                self?.watchedTerminalApp != app || self?.currentTerminalForControl() == app
            }
            .mapToVoid()
            .eraseToAnyPublisher()
    }

    private func receiveTerminalControl(
        _ remaining: inout ArraySlice<TerminalControlCommand>, epoch: UInt64, windowStillOpen: Bool,
        previousFocus: inout FocusedControlWriter?
    ) async {
        // A focus-lost hook can reach the FIFO before the terminal's AX or tmux
        // notification reaches us. Verify the pane again after each handback.
        var focusedTTY: String?
        let handbackBeforeLookup = lastTerminalHandback
        let initialApp = windowStillOpen ? nil : currentTerminalForControl()
        var publishReading: (() -> Void)?
        if let app = initialApp, let terminal = Terminal(app) {
            let lookup = controlLookup(for: app, terminal: terminal)
            if let reading = await verifiedTerminalReading(for: app) {
                publishReading = { self.receiveTerminalProgram(reading, for: terminal, recheck: lookup) }
                focusedTTY = reading.tty
            }
        }
        func publishVerifiedPane() {
            publishReading?()
            publishReading = nil
        }
        // An ordinary rule can open and even close a window during the lookup.
        // Keep the commands queued and verify the pane after that handback.
        guard handbackBeforeLookup == lastTerminalHandback,
              windowStillOpen || !environment.temporaryInputWindowInProgress() else { return }
        var changedTTYs = Set<String>()
        repeat {
            let message = remaining.removeFirst()
            if let tty = receiveTerminalControl(
                message, epoch: epoch, focusedTTY: focusedTTY, verifiedApp: initialApp,
                previousFocus: &previousFocus, publishVerifiedPane: publishVerifiedPane
            ) {
                changedTTYs.insert(tty)
            }
        } while !remaining.isEmpty && (windowStillOpen || !environment.temporaryInputWindowInProgress())
        publishVerifiedPane()
        guard !changedTTYs.isEmpty, let watchedTerminalApp, let watched = Terminal(watchedTerminalApp),
              preferencesVM.terminalControl.acceptsCommands(from: epoch, in: watched) else { return }
        let currentApp = currentTerminalForControl()
        // The terminal may have changed during verification, or a preceding
        // command may have opened ISP's temporary input window mid-batch.
        // A change to the verified pane that did not switch live is still owed.
        guard focusedTTY == nil || currentApp != initialApp || changedTTYs.contains(where: { $0 == focusedTTY }) else { return }
        for tty in changedTTYs { terminalControlPendingTTYs[tty] = .reapply }
        terminalControlRechecks.send(watched)
    }

    private func terminalFocusDidChange(paneMayHaveChanged: Bool = false) {
        if paneMayHaveChanged {
            shortcutContextRevision &+= 1
            if pendingTerminalLookup != nil {
                pendingTerminalLookup = PendingTerminalLookup()
                if pendingTerminalField?.phase != .panel { pendingTerminalField = nil }
            }
        }
        terminalFocusRevision &+= 1
        terminalFocusSettleUntil = ProcessInfo.processInfo.systemUptime + Double(Self.terminalFocusSettleMilliseconds) / 1000
    }

    /// Re-resolve the writer on each read. A tty-less helper can exit while its
    /// foreground ancestor still owns the tty.
    private func terminalWriterState(_ writer: TerminalProcess.Identity, on tty: String) -> TerminalProcess.JobState {
        guard let owner = environment.ttyOwner(writer.pid), owner.tty == tty,
              owner.writerStartTime == writer.startTime else { return .gone }
        return environment.jobState(owner.pid, tty)
    }

    /// A helper can exit while both the foreground process group and its main program stay alive.
    /// Check only the writer of the pane being watched, for as long as it controls that pane.
    private func watchTerminalWriter(_ terminal: Terminal) -> AnyPublisher<Never, Never> {
        let preferencesVM = preferencesVM
        return terminalWriterChanges
            .prepend(())
            .map { _ -> String? in
                guard let tty = preferencesVM.focusedTerminalTTY(terminal),
                      preferencesVM.terminalControl.isControlled(tty, in: terminal) else { return nil }
                return tty
            }
            .removeDuplicates()
            .flatMapLatest { tty -> AnyPublisher<String, Never> in
                guard let tty else { return Empty().eraseToAnyPublisher() }
                return Timer.interval(seconds: 0.25).map { _ in tty }.eraseToAnyPublisher()
            }
            .handleEvents(receiveOutput: { [weak self] tty in
                guard let self, let writer = preferencesVM.terminalControl.activeWriter(on: tty, in: terminal),
                      self.terminalWriterState(writer, on: tty) != .foreground else { return }
                preferencesVM.terminalControl.check(tty, state: self.terminalWriterState)
                // Its exit can coincide with switching splits. Confirm the pane
                // before applying the rules that replace the writer's override.
                self.terminalControlPendingTTYs[tty] = .reapply
                self.terminalControlRechecks.send(terminal)
                self.terminalWriterChanges.send(())
            })
            .ignoreOutput()
            .eraseToAnyPublisher()
    }

    /// A terminal activation publishes its AppKind after its pane lookup. During
    /// that wait the previous app's pane is still cached, but can no longer switch.
    private func focusedTerminalApp(on tty: String) -> NSRunningApplication? {
        guard let app = currentTerminalForControl(), appKind?.getApp() == app,
              let terminal = Terminal(app), preferencesVM.focusedTerminalTTY(terminal) == tty
        else { return nil }
        return app
    }

    private func currentTerminalForControl() -> NSRunningApplication? {
        guard let app = watchedTerminalApp, let terminal = Terminal(app), preferencesVM.isTerminalEnabled(terminal) else { return nil }
        // A nonactivating panel can take keyboard focus without changing the
        // frontmost app or delivering its Accessibility notification yet.
        guard environment.hasKeyboardFocus(app.processIdentifier) else { return nil }
        let front = environment.frontmostApplication()
        let panel = preferencesVM.terminalPanel
        guard front == app || panel == app else { return nil }
        let focused = Self.ruledApp(front: front, isOwn: front?.processIdentifier == getpid(), panel: panel) {
            environment.focusedApplication() ?? front
        }
        return focused == app ? app : nil
    }

    /// A verified pane for a live source change. If focus moves during the
    /// lookup, confirm the new pane once after the transition settles.
    func verifiedTerminalReading(for app: NSRunningApplication) async -> TerminalReading? {
        guard let terminal = Terminal(app) else { return nil }
        let lookup = controlLookup(for: app, terminal: terminal)
        // Ghostty can still name the departed split for 20 ms after its
        // focus-out hook fires, even before we receive any focus event.
        let ghosttySettleUntil = terminal == .ghostty ? ProcessInfo.processInfo.systemUptime + 0.020 : 0
        for _ in 0 ..< 2 {
            let revision = terminalFocusRevision
            let delay = max(terminalFocusSettleUntil, ghosttySettleUntil) - ProcessInfo.processInfo.systemUptime
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, currentTerminalForControl() == app else { return nil }
            guard revision == terminalFocusRevision else { continue }
            for await reading in lookup().subscribe(on: DispatchQueue.main).values {
                if revision == terminalFocusRevision, currentTerminalForControl() == app { return reading }
            }
            if revision == terminalFocusRevision { break }
        }
        return nil
    }

    /// Asking Ghostty for all surfaces still finds the quick terminal while it
    /// is hidden. Confirm the panel against AX after the tty probe, including
    /// when the panel appeared over a normal Ghostty window without an event.
    private func controlLookup(for app: NSRunningApplication, terminal: Terminal) -> TerminalLookup {
        let probe = environment.probedProgram
        let pid = app.processIdentifier
        return validatingPanel(for: app, terminal: terminal, forControl: true) {
            TerminalProcess.onQueue { probe(terminal, pid) }
        }
    }

    /// A pending command is settled by a verified tty (including another
    /// pane), or by a known unsupported configuration. Retry unanswered reads
    /// while this terminal remains watched. Only one probe runs at a time.
    private func pendingControlReading(
        for app: NSRunningApplication, lookup: @escaping TerminalLookup, requestRevision: @escaping () -> UInt64
    ) -> AnyPublisher<TerminalReading, Never> {
        var previousRequest: UInt64?
        var retryAt: TimeInterval = 0
        var retryDelay: TimeInterval = 0
        return Timer.interval(seconds: 0.25)
            .prepend(Date())
            .delay(for: .milliseconds(Self.terminalFocusSettleMilliseconds), scheduler: DispatchQueue.main)
            // A shell read can be held, then cancelled or left unanswered. Keep
            // the same retry schedule until a verified result actually publishes.
            .prefix(while: { [weak self] _ in self?.terminalControlPendingTTYs.isEmpty == false })
            .flatMapFirst { [weak self] _ -> AnyPublisher<TerminalReading, Never> in
                let revision = requestRevision()
                let now = ProcessInfo.processInfo.systemUptime
                guard let self, revision != previousRequest || now >= retryAt,
                      now >= self.terminalFocusSettleUntil, !self.environment.temporaryInputWindowInProgress(),
                      self.currentTerminalForControl() == app else { return Empty().eraseToAnyPublisher() }
                // A terminal that stays unreadable (e.g. Automation denied)
                // gets at most one probe per minute after the initial retries.
                retryDelay = revision == previousRequest ? min(60, retryDelay * 2) : 0.5
                previousRequest = revision
                retryAt = now + retryDelay
                return lookup().filter { _ in revision == requestRevision() }.eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    /// Panel polls report transitions only. If AX misses the pane validation,
    /// repeat the whole lookup while this panel still needs its first reading.
    /// A replacement lookup cancels the timer and any queued read together.
    private func resolvingPanel(for app: NSRunningApplication, lookup probe: @escaping TerminalLookup) -> AnyPublisher<TerminalReading, Never> {
        let lookup: TerminalLookup = { [weak self] in
            guard self?.pendingTerminalField?.phase == .panel else { return probe() }
            // During the panel animation a missing tty can briefly look like a
            // shell. Recheck before publishing a generic app over a hidden rule.
            return probe().flatMap { reading -> AnyPublisher<TerminalReading, Never> in
                guard reading.pane == nil, reading.program == nil,
                      !reading.paneControlUnavailable, !reading.automationDenied else {
                    return Just(reading).eraseToAnyPublisher()
                }
                return Timer.delay(seconds: Double(Self.terminalFocusSettleMilliseconds) / 1000)
                    .flatMap { _ in probe() }
                    .eraseToAnyPublisher()
            }.eraseToAnyPublisher()
        }
        guard preferencesVM.terminalPanel == app, let pending = pendingTerminalLookup else { return lookup() }
        var retryAt: TimeInterval = 0
        var delay = Self.terminalLookupRetryDelay
        return Timer.interval(seconds: Self.terminalLookupRetryDelay)
            .prepend(Date())
            .prefix(while: { [weak self] _ in
                self?.pendingTerminalLookup === pending && self?.preferencesVM.terminalPanel == app
            })
            .flatMapFirst { _ -> AnyPublisher<TerminalReading, Never> in
                let now = ProcessInfo.processInfo.systemUptime
                guard now >= retryAt else { return Empty().eraseToAnyPublisher() }
                retryAt = now + delay
                delay = min(10, delay * 2)
                return lookup()
            }
            .filter { [weak self] _ in self?.pendingTerminalLookup === pending }
            .first()
            .eraseToAnyPublisher()
    }

    private func validatingPanel(
        for app: NSRunningApplication, terminal: Terminal, forControl: Bool, lookup: @escaping TerminalLookup
    ) -> TerminalLookup {
        { [weak self] in
            guard let self, !forControl || self.currentTerminalForControl() == app else { return Empty().eraseToAnyPublisher() }
            let panel = self.preferencesVM.terminalPanel == app
            let pid = app.processIdentifier
            let panelEnvironment = self.environment.terminalPanelFocus
            let revision = self.terminalFocusRevision
            return lookup().flatMap { [weak self] reading -> AnyPublisher<TerminalReading, Never> in
                guard let self else { return Empty().eraseToAnyPublisher() }
                // Ordinary probes can also reapply a writer or discover its exit
                // before its timer fires. Verify those reads on either side of
                // Ghostty's panel, while ordinary non-panel rules keep their fast path.
                let controlsPane = reading.tty.map {
                    self.preferencesVM.terminalControl.isControlled($0, in: terminal) || self.terminalControlPendingTTYs[$0] != nil
                } == true
                let checkPanel = panel || terminal == .ghostty && (forControl || controlsPane)
                if forControl || checkPanel || controlsPane {
                    guard revision == self.terminalFocusRevision, self.currentTerminalForControl() == app else {
                        return Empty().eraseToAnyPublisher()
                    }
                }
                guard checkPanel else { return Just(reading).eraseToAnyPublisher() }
                return TerminalProcess.onQueue { () -> TerminalPanelFocus.Focus? in
                    if let focus = panelEnvironment.controlAttributes(pid)?.focus { return focus }
                    if !panel, terminal == .ghostty, panelEnvironment.ghosttyHasOnlyWindowSurfaces(pid) { return .window }
                    return nil
                }
                    .compactMap { [weak self] focus -> TerminalReading? in
                        guard let self, let focus, revision == self.terminalFocusRevision,
                              self.currentTerminalForControl() == app else { return nil }
                        let focused = focus == .panel
                        if focused != panel {
                            self.terminalPanelFocus.reconcile(pid, isFocused: focused)
                            return nil
                        }
                        return focus == .background ? nil : reading
                    }
                    .eraseToAnyPublisher()
            }
            // A failed command probe leaves the focused pane and its keyboard in place.
            .filter { !forControl || $0.tty != nil || $0.paneControlUnavailable }
            .eraseToAnyPublisher()
        }
    }

    /// A program's command to its pane's input source (see `TerminalControlTracker`).
    /// On the focused pane it switches like a shortcut would, through the same
    /// select path as rules; elsewhere it only updates the state.
    private func receiveTerminalControl(
        _ message: TerminalControlCommand, epoch: UInt64, focusedTTY: String?, verifiedApp: NSRunningApplication?,
        previousFocus: inout FocusedControlWriter?, publishVerifiedPane: () -> Void
    ) -> String? {
        // Settings can change while verification is in flight. Keep the batch
        // only for terminals that have stayed enabled since it arrived.
        guard preferencesVM.terminalControl.acceptsCommands(from: epoch) else { return nil }
        // Sparkle can commit to quitting during the pane lookup. A new push
        // would change the keyboard without leaving anyone to handle its pop.
        if case .push = message.command, preferencesVM.isInstallingSilently { return nil }
        // Use the tty owner for foreground checks and the writer PID for its lifetime.
        guard let owner = environment.ttyOwner(message.pid) else { return nil }
        let writer = TerminalProcess.Identity(pid: message.pid, startTime: owner.writerStartTime)
        let tty = owner.tty
        // Only the pane's foreground job controls it: one in the background (`bg`, `&`)
        // must not switch the source under whoever is typing at the prompt.
        let state = environment.jobState(owner.pid, tty)
        // A background writer can relinquish its own saved stack before resuming.
        guard state == .foreground || (state == .background && message.command == .release) else {
            IndicatorDiagnostics.record("terminal.isp ignored pid=\(owner.pid) tty=\(tty) cmd=\(message.command.name) background")
            return nil
        }
        let terminal = verifiedApp.flatMap(Terminal.init)
        let eligible = terminal.map { preferencesVM.terminalControl.acceptsCommands(from: epoch, in: $0) } == true
        let focusedApp = eligible && focusedTTY == tty && currentTerminalForControl() == verifiedApp ? verifiedApp : nil
        let focusedTerminal = focusedApp.flatMap(Terminal.init)
        // A command can finish its pane lookup before a preceding manual
        // change finishes its own. A push must remember that change in order.
        if let focusedApp { followObservedKeyboard(in: focusedApp, on: tty) }
        let previousWriter = preferencesVM.terminalControl.activeWriter(on: tty, in: focusedTerminal)
        preferencesVM.terminalControl.check(tty, state: terminalWriterState)
        var target: InputSource?

        func resolve(_ id: String) -> InputSource? {
            let source = InputSource.resolvePersistedIdentifier(id)
            if source == nil {
                IndicatorDiagnostics.record("terminal.isp unresolved id=\(id)")
            }
            return source
        }

        switch message.command {
        case let .select(id):
            if let source = resolve(id) {
                preferencesVM.terminalControl.select(source, on: tty, writer: writer, epoch: epoch)
                target = source
            }
        case let .push(id):
            if let source = resolve(id) {
                let live = focusedTerminal.map { (terminal: $0, source: environment.inputSourceForReconciliation()) }
                let selection = environment.privateSelection()
                // TIS can already know about a manual switch whose notification
                // hasn't arrived. Sample it only for the writer that stayed in
                // focus; a resumed pane still needs its own remembered source.
                let useLiveForCurrentWriter = previousFocus?.app == focusedApp && previousFocus?.tty == tty
                    && previousFocus?.writer == writer && previousFocus?.focusRevision == terminalFocusRevision
                    && previousWriter == writer && !selection.hasSupersededSelection
                    && live?.source != selection.unconfirmedBaseline
                    && paneKeyboard?.supersedes(live?.source, unconfirmed: selection.unconfirmedShortcut, on: tty) != true
                preferencesVM.terminalControl.push(
                    source, on: tty, writer: writer, live: live, useLiveForCurrentWriter: useLiveForCurrentWriter, epoch: epoch
                )
                target = source
            }
        case .pop:
            target = preferencesVM.terminalControl.pop(on: tty, writer: writer, in: focusedTerminal, epoch: epoch)
        case .release:
            preferencesVM.terminalControl.release(tty, writer: writer)
        }
        let observation = paneKeyboard?.observation
        if target != nil || (message.command == .release && (previousWriter == writer || observation?.writer == writer)),
           observation?.tty == tty || appKind.flatMap(preferencesVM.controlledTerminalPane)?.tty == tty {
            let selection = environment.privateSelection()
            let shortcut = selection.inFlightShortcut ?? (focusedApp == nil ? selection.unconfirmedShortcut : nil)
            paneKeyboard = shortcut.map { .superseded(tty: tty, shortcut: $0) }
        }
        // Consecutive commands in one delivery stack their preceding result,
        // even while the system is still applying that selection.
        if target != nil, previousFocus?.tty == tty { previousFocus = nil }
        terminalWriterChanges.send(())

        IndicatorDiagnostics.record("terminal.isp pid=\(message.pid) owner=\(owner.pid) tty=\(tty) cmd=\(message.command.name) focused=\(focusedApp != nil) source=\(target?.persistentIdentifier ?? "-")")
        let controllerChanged = previousWriter != preferencesVM.terminalControl.activeWriter(on: tty, in: focusedTerminal)
        guard let focusedApp else {
            guard controllerChanged || target != nil else { return nil }
            // The command may precede AX confirmation of the terminal.
            // Only a matching tty can supersede the shortcut.
            earlyShortcut?.commands.insert(tty)
            return tty
        }
        if target != nil || controllerChanged { shortcutContextRevision &+= 1 }
        // The first push must see the keyboard in use before a newly discovered
        // program's rule can select another one. Publish after recording its command.
        let previousContext = appKind
        publishVerifiedPane()
        if appKind?.isSameAppOrWebsite(with: previousContext, detectAddressBar: true) == false { return nil }
        if controllerChanged {
            let context = AppKind.from(focusedApp, preferencesVM: preferencesVM)
            appKind = context
            return nil
        }
        // A focus-gained hook may repeat its selection when ISP's temporary
        // window hands focus back. Opening that window again would retrigger the hook.
        if let target, target != environment.inputSourceForReconciliation()
            || environment.privateSelection().needsReapplication(of: target, in: focusedApp.processIdentifier) {
            terminalSwitches.send(target)
        }
        return nil
    }

    /// How many times a lookup that reads nothing is tried, and the wait between tries.
    nonisolated static let terminalLookupAttempts = 3
    nonisolated static let terminalLookupRetryDelay: TimeInterval = 0.3

    /// `read` on `TerminalProcess.queue`, tried again after `delay` while it
    /// reads nothing, up to `attempts` times. A new terminal may not have its tty yet. Cancelled (a newer lookup), it stops, and a
    /// read still queued is skipped rather than holding up the newer one.
    static func retriedLookup(
        attempts: Int = terminalLookupAttempts,
        delay: @escaping () -> AnyPublisher<Void, Never> = {
            Timer.delay(seconds: ApplicationVM.terminalLookupRetryDelay).mapToVoid().eraseToAnyPublisher()
        },
        _ read: @escaping (_ isLastTry: Bool) -> TerminalReading?
    ) -> AnyPublisher<TerminalReading, Never> {
        TerminalProcess.onQueue { read(attempts <= 1) }
            .flatMap { reading -> AnyPublisher<TerminalReading, Never> in
                if let reading { return Just(reading).eraseToAnyPublisher() }
                guard attempts > 1 else { return Empty().eraseToAnyPublisher() }
                return delay().first()
                    .flatMap { _ in Self.retriedLookup(attempts: attempts - 1, delay: delay, read) }
                    .eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    private func requestTerminalRefresh(paneMayHaveChanged: Bool) {
        // After a pane switch the last caret sample is the other pane's; the helper's resample
        // usually lands before the lookup resolves. A job starting or ending leaves the pane as it is.
        if paneMayHaveChanged {
            terminalFocusDidChange(paneMayHaveChanged: true)
            CaretPalette.shared.markSampleStale()
        }
        terminalRefreshes.send(())
    }

    /// How long a forgotten program waits for its read before the terminal is published without one.
    static let terminalProbeGrace: TimeInterval = 0.3

    /// Forgets `terminal`'s program, which was read somewhere else (before the terminal left
    /// the front, or on the other side of its panel), and owes one publish: by the next read,
    /// or after `terminalProbeGrace` when the terminal doesn't answer.
    private func awaitTerminalProgram(_ terminal: Terminal) {
        if watchedTerminalApp.flatMap(Terminal.init) == terminal {
            pendingTerminalLookup = PendingTerminalLookup()
        }
        preferencesVM.terminalPrograms[terminal] = nil
        // Its tty with it: the pane now in front is not known to be the one a program controls.
        preferencesVM.terminalTTYs[terminal] = nil
        publishedTerminalPane = nil
        terminalRepublishes[terminal] = Timer.delay(seconds: Self.terminalProbeGrace).sink { [weak self] _ in
            guard let self, self.terminalRepublishes.removeValue(forKey: terminal) != nil else { return }
            if terminal == .herdr, self.pendingTerminalLookup?.hasStarted == false {
                if self.terminalWatcher.isWatchingHerdr {
                    // Publish the generic app now, but give a live watcher
                    // one two-second startup retry and two half-second polls.
                    self.terminalRepublishes[terminal] = self.environment.terminalWatcher.delay(3).first()
                        .sink { [weak self] _ in
                            guard let self, self.pendingTerminalLookup?.hasStarted == false else { return }
                            self.terminalRepublishes[terminal] = nil
                            self.finishSilentTerminal(terminal, alreadyPublished: true)
                        }
                } else {
                    self.finishSilentTerminal(terminal, alreadyPublished: false)
                    return
                }
            }
            self.terminalProgramChanges.send(terminal)
        }
    }

    private func finishSilentTerminal(_ terminal: Terminal, alreadyPublished: Bool) {
        guard watchedTerminalApp.flatMap(Terminal.init) == terminal else { return }
        let previous = appKind
        let shortcut = resolveEarlyShortcut(TerminalReading(program: nil, pane: nil), for: terminal)
        if !alreadyPublished || shortcut { terminalProgramChanges.send(terminal) }
        pendingTerminalField = nil
        publishTerminalFocus(after: previous, paneChanged: false, resolvedShortcut: shortcut)
    }

    /// The always-on tracker must invalidate the old caret before a rule lookup.
    func terminalPaneFocusChanges(for app: NSRunningApplication) -> AnyPublisher<Void, Never> {
        let pid = app.processIdentifier
        return terminalPaneFocus.filter { $0 == pid }.mapToVoid().eraseToAnyPublisher()
    }

    func cancelTerminalFieldHint() {
        // The first pane can still be pending after the generic app is published
        // or a panel hands focus back to its own window. A badge for the app
        // we just left must not suppress the incoming terminal's hint.
        if pendingTerminalLookup != nil, appKind?.getApp() == watchedTerminalApp, pendingTerminalField?.phase != .panel {
            pendingTerminalField = (.pane, false)
        } else {
            pendingTerminalField?.showHint = false
        }
    }

    var supersededTerminalFieldApp: NSRunningApplication? {
        pendingTerminalField?.showHint == false ? watchedTerminalApp : nil
    }

    /// A terminal can report a field change before it names the new pane.
    /// Check the program even when returning from Find to the very same shell.
    func shouldShowFieldImmediately(in app: NSRunningApplication, secondary: Bool, returning: Bool) -> Bool {
        guard watchedTerminalApp == app, let terminal = Terminal(app) else { return true }
        guard !isResolvingTerminal(app) else { return false }
        pendingTerminalField = nil
        // Rex can start in its palette and report no pane until it closes.
        guard terminalPanes[terminal] != nil || terminal == .rex && (secondary || returning) else { return true }
        guard secondary || returning else {
            // The pane observer probes Rex. In a split quick terminal the
            // field notification can be the only way to tell the panes apart.
            if terminal == .rex {
                pendingTerminalField = (.checkingSession, true)
            } else if terminal == .ghostty, preferencesVM.terminalPanel == app {
                pendingTerminalField = (.checkingSession, true)
                terminalFieldChanges.send(())
            }
            return false
        }
        if secondary {
            pendingTerminalField = (.secondary, true)
        } else {
            let needsSettling = terminal == .ghostty || terminal == .rex
            pendingTerminalField = (needsSettling ? .settlingPane : .pane, true)
        }
        terminalFieldChanges.send(())
        return false
    }

    private func resolveEarlyShortcut(_ reading: TerminalReading, for terminal: Terminal) -> Bool {
        guard let app = watchedTerminalApp, Terminal(app) == terminal, let lookup = pendingTerminalLookup else { return false }
        pendingTerminalLookup = nil
        guard let shortcut = earlyShortcut, shortcut.pid == app.processIdentifier else { return false }
        earlyShortcut = nil
        let first = lookup.firstPane
        let paneChanged = first != nil && reading.pane != nil && first != reading.pane
        if paneChanged || reading.tty.map(shortcut.commands.contains) == true {
            shortcutContextRevision &+= 1
        }
        // The grace timer may already have published an equal generic
        // context. The reducer still needs the first real probe result.
        appKindNeedsRuleRefresh = true
        return true
    }

    /// How long after a focus change the terminal is asked again for its focused pane.
    static let terminalFocusSettleMilliseconds = 100

    /// The least time between two probes that window title changes ask for.
    static let terminalTitleProbeInterval: TimeInterval = 1

    /// How long a change from a program to a shell waits before it is read again.
    static let terminalShellConfirmationDelay: TimeInterval = 0.25

    private func receiveTerminalProgram(
        _ reading: TerminalReading, for terminal: Terminal, recheck: @escaping TerminalLookup,
        settlesControl: @escaping () -> Bool = { false }
    ) {
        // While Find closes, a missing tty can look like the previous program
        // exited. Keep its rules until the scheduled pane read confirms focus.
        if pendingTerminalField?.phase == .settlingPane, reading.pane == nil { return }
        terminalWatcher.follow(reading.trail, for: terminal)
        let previous = appKind
        let paneChanged = reading.pane.map { terminalPanes[terminal] != $0 } ?? false
        // Before the gate: a held shell is always in the same pane, so this fires once, right away.
        if let pane = reading.pane, paneChanged {
            terminalPanes[terminal] = pane
            // Until the first probe finishes, appKind may still name a
            // different process with the same terminal bundle identifier.
            if let app = watchedTerminalApp, Terminal(app) == terminal,
               appKind?.getApp().processIdentifier == app.processIdentifier {
                IndicatorDiagnostics.record("terminal.paneFocus bundle=\(terminal.rawValue) pane=\(pane)")
                // A title probe can be the only signal. Invalidate the old pane
                // before either subscriber starts reading the new one.
                CaretPalette.shared.markSampleStale(in: app.processIdentifier)
                terminalPaneFocus.send(app.processIdentifier)
            }
        }
        terminalProgramGate.receive(
            reading, current: preferencesVM.terminalPrograms[terminal], for: terminal,
            confirmsControl: settlesControl(), recheck: recheck
        ) { [weak self] published in
            guard let self else { return }
            // A held shell's recheck is a lookup of its own: what it went through, and the
            // program it found, are what to watch from here on.
            if published.trail != reading.trail { self.terminalWatcher.follow(published.trail, for: terminal) }
            let wasPending = self.pendingTerminalLookup != nil
            let resolvedShortcut = self.resolveEarlyShortcut(published, for: terminal)
            let settle = settlesControl()
            defer { if settle { self.terminalControlPendingTTYs.removeAll() } }
            let reapply = settle && published.tty.flatMap { self.terminalControlPendingTTYs[$0] } == .reapply
            let changed = self.updateTerminalProgram(published, for: terminal, reapplyControl: reapply)
            let owed = self.terminalRepublishes.removeValue(forKey: terminal) != nil
            // Search fields and remote sessions positively report no local
            // pane. An unanswered probe must still allow a later one to win.
            let resolved = self.focusBeforeUpdate?.resolvePane(published) == true
            if changed || owed || resolved || resolvedShortcut && self.appKindNeedsRuleRefresh {
                let previous = self.appKind
                self.terminalProgramChanges.send(terminal)
                // The watcher can replace a held shell before the writer's retry.
                // Still verify the pane, but only apply its replacement rule once.
                if !settle, let tty = published.tty, self.terminalControlPendingTTYs[tty] == .reapply,
                   !self.preferencesVM.terminalControl.isControlled(tty, in: terminal),
                   self.appKind?.isSameAppOrWebsite(with: previous) == false {
                    self.terminalControlPendingTTYs[tty] = .verifyOnly
                }
            }
            let field = self.pendingTerminalField
            let fieldChanged: Bool
            switch field?.phase {
            case .panel:
                // A temporary miss can still resolve to an excluded program.
                // With Automation denied, AX is the only focus signal.
                fieldChanged = !paneChanged && (published.pane != nil || published.paneControlUnavailable || published.automationDenied)
                if paneChanged || field?.showHint == false { self.pendingTerminalField = nil }
            case .secondary:
                fieldChanged = true
            case .settlingPane:
                // Ghostty can still name the split that owned Find. Rex may
                // need another read to identify the pane under its palette.
                fieldChanged = paneChanged || changed
            case .pane:
                // Rex can lose Automation after identifying a previous pane.
                // Its settled palette return can still rely on AX focus.
                fieldChanged = published.pane != nil || published.paneControlUnavailable || terminal == .rex
            case .checkingSession, .settledSession:
                // A confirmed split cannot identify a pane. Keep the last
                // known pane for deduplication when it becomes readable again.
                fieldChanged = terminal == .ghostty && published.pane == nil && published.paneControlUnavailable
                if paneChanged || field?.phase == .settledSession { self.pendingTerminalField = nil }
            case nil:
                fieldChanged = false
            }
            if fieldChanged || field?.phase == .pane && field?.showHint == false {
                self.pendingTerminalField = nil
            }
            // A newer badge supersedes the focus hint. Still finish the first
            // lookup so a subsequent keyboard change can release its own hint.
            let showHint = field?.showHint != false
            if wasPending || showHint && (paneChanged || fieldChanged), published.pane == reading.pane {
                self.publishTerminalFocus(
                    after: previous, paneChanged: showHint && paneChanged,
                    resolvedShortcut: resolvedShortcut, fieldChanged: showHint && fieldChanged
                )
            }
        }
    }

    /// A changed context gets its own activation. For an unchanged shell,
    /// wait until its rules and keyboard have settled before signaling focus.
    private func publishTerminalFocus(
        after previous: AppKind?, paneChanged: Bool, resolvedShortcut: Bool, fieldChanged: Bool = false
    ) {
        guard let current = appKind, current.isSameAppOrWebsite(with: previous, detectAddressBar: true),
              watchedTerminalApp == current.getApp(), !isResolvingTerminal(current.getApp()),
              !preferencesVM.isHideIndicator(current) else { return }
        resolvedTerminalFocus.send(.init(
            app: current.getApp(), paneChanged: paneChanged, resolvedShortcut: resolvedShortcut, fieldChanged: fieldChanged
        ))
    }

    /// Records a terminal's program; true when it changed.
    private func updateTerminalProgram(_ reading: TerminalReading, for terminal: Terminal, reapplyControl: Bool) -> Bool {
        let program = reading.program
        publishedTerminalPane = reading.pane
        preferencesVM.terminalTTYs[terminal] = reading.tty
        // Control follows the controlling process, not what was read: it ends once the process
        // is gone, pauses while it is in the background (Ctrl-Z), and holds through a read
        // that predates it, since a just-started program is already the foreground job.
        var controlChanged = false
        if let tty = reading.tty {
            let previousWriter = preferencesVM.terminalControl.activeWriter(on: tty, in: terminal)
            preferencesVM.terminalControl.check(tty, state: terminalWriterState)
            controlChanged = preferencesVM.terminalControl.activeWriter(on: tty, in: terminal) != previousWriter
        }
        terminalWriterChanges.send(())
        // Two shell prompts both have a nil program. Moving between them still
        // changes the rules when either prompt controls its input source.
        let controlledShellTTY = reading.tty.flatMap { preferencesVM.terminalControl.isControlled($0, in: terminal) ? $0 : nil }
        let shellChanged = program == nil && appKind?.controlledShellTTY != controlledShellTTY
        let changed = preferencesVM.terminalPrograms[terminal] != program || shellChanged
        IndicatorDiagnostics.record("terminal.program bundle=\(terminal.rawValue) program=\(program?.id ?? "shell") pane=\(reading.pane ?? "-") changed=\(changed)")
        if changed {
            preferencesVM.terminalPrograms[terminal] = program
        }
        if !changed, controlChanged || reapplyControl,
           let tty = reading.tty, let focused = focusedTerminalApp(on: tty) {
            let context: AppKind = .from(focused, preferencesVM: preferencesVM)
            appKind = context
        }
        return changed
    }

    private func activationLookups(for app: NSRunningApplication, terminal: Terminal) -> AnyPublisher<TerminalLookup, Never> {
        let pid = app.processIdentifier
        let probedProgram = environment.probedProgram
        // Re-ask which pane has focus on activation and on AX changes: a tab
        // or split switch may announce itself only as a title change, and
        // Alacritty's only per-window signal is a window switch.
        let axChanges = environment.terminalChanges(app, terminal)
            .filter { $0.notification != .windowCreated }
            .share()
        // A program that animates the window title (an agent's spinner) changes it several
        // times a second for as long as it works, so titles ask less often than focus does.
        let titleChanges = axChanges
            .filter { $0.notification == .titleChanged }
            .handleEvents(receiveOutput: { [weak self] _ in self?.pendingTerminalLookup?.titleChanged() })
            .mapToVoid()
            .throttle(for: .seconds(Self.terminalTitleProbeInterval), scheduler: DispatchQueue.main, latest: true)
            .handleEvents(receiveOutput: { [weak self] _ in self?.terminalFocusDidChange() })
        let focusChanges = axChanges
            .filter { $0.notification != .titleChanged }
            .handleEvents(receiveOutput: { [weak self] event in
                self?.terminalFocusDidChange(paneMayHaveChanged: event.notification != nil)
            })
            .mapToVoid()
            .share()
        // Asked once more a moment later: for some 20ms after focus moves to another split,
        // Ghostty still names the split it left, and an answer from then stays until the next
        // change. Each ask has its own throttle, so the second lands a settle time after the
        // first rather than at the end of the first's window.
        let settle = DispatchQueue.SchedulerTimeType.Stride.milliseconds(Self.terminalFocusSettleMilliseconds)
        let settledFocusChanges = focusChanges
            .delay(for: settle, scheduler: DispatchQueue.main)
            .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
            .handleEvents(receiveOutput: { [weak self] _ in
                if terminal == .rex, self?.pendingTerminalField?.phase == .checkingSession {
                    self?.pendingTerminalField?.phase = .settledSession
                }
            })
        // The field observer can fire independently of the AX pane observer.
        // Only a later field change should restart this wait.
        let settledFields = terminalFieldChanges
            .debounce(for: settle, scheduler: DispatchQueue.main)
            .compactMap { [weak self] _ -> Void? in
                switch self?.pendingTerminalField?.phase {
                case .settlingPane: self?.pendingTerminalField?.phase = .pane
                case .checkingSession where terminal == .ghostty: self?.pendingTerminalField?.phase = .settledSession
                default: return nil
                }
                return ()
            }
        return focusChanges
            .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
            .merge(with: settledFocusChanges)
            .merge(with: titleChanges)
            // The terminal in front can gain or lose its panel without being picked again.
            .merge(with: terminalPanelChanges, terminalFieldChanges, settledFields)
            // Picking the terminal asks at once and, as after a focus change, once more:
            // a click on another split is what brought it to the front.
            .merge(with: Just(()).delay(for: settle, scheduler: DispatchQueue.main))
            .prepend(())
            .map { [weak self] () -> TerminalLookup in
                let pending = self?.pendingTerminalLookup
                TerminalProcess.queue.async { terminal.forgetFocusedTTY() }
                return {
                    TerminalProcess.onQueue {
                        let probe = pending?.startProbe()
                        let reading = probedProgram(terminal, pid)
                        if let pending, let probe, let pane = reading.pane {
                            pending.record(pane, from: probe)
                        }
                        return reading
                    }
                }
            }
            .eraseToAnyPublisher()
    }

    private func watchTerminalProgram(_ app: NSRunningApplication, _ terminal: Terminal) -> AnyPublisher<AppKind, Never> {
        let pid = app.processIdentifier
        // What was read before the terminal left the front may have ended, or be another
        // pane's: the terminal is published once its focused pane has been read again.
        awaitTerminalProgram(terminal)

        // A refresh (`TerminalWatcher`) reads the remembered tty again, and once
        // more a moment later in case the change it saw had not finished.
        let refreshes = terminalRefreshes
            .merge(with: terminalRefreshes.delay(for: .milliseconds(100), scheduler: DispatchQueue.main))
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
        let lookups: AnyPublisher<TerminalLookup, Never>
        if terminal == .herdr {
            var focused: HerdrDesktop.Focus?
            let changes = herdrFocusChanges.handleEvents(receiveOutput: { [weak self] focus in
                let moved = focused != nil && focused != focus
                focused = focus
                self?.terminalProgramGate.cancel(for: terminal)
                self?.terminalFocusDidChange(paneMayHaveChanged: moved)
                self?.pendingTerminalLookup?.startProbe()
                CaretPalette.shared.markSampleStale()
            })
            lookups = changes.merge(with: refreshes.merge(with: terminalFieldChanges).compactMap { focused })
                .map { focus -> TerminalLookup in
                    { Self.retriedLookup { last in terminal.herdrReading(focus, pid: pid, lastTry: last) } }
                }.eraseToAnyPublisher()
        } else {
            let probe = environment.probedProgram
            lookups = refreshes.map { () -> TerminalLookup in
                { TerminalProcess.onQueue { terminal.refreshedProgram(pid: pid, probe: probe) }.compactMap { $0 }.eraseToAnyPublisher() }
            }.merge(with: activationLookups(for: app, terminal: terminal)).eraseToAnyPublisher()
        }
        let lookedUp = lookups
            .map { [weak self] lookup in
                let checked = self?.validatingPanel(for: app, terminal: terminal, forControl: false, lookup: lookup) ?? lookup
                let reading = self?.resolvingPanel(for: app, lookup: checked) ?? checked()
                return reading.map { ($0, checked) }
            }
            .switchToLatest()
            .compactMap { [weak self] reading, lookup -> Void? in
                self?.receiveTerminalProgram(reading, for: terminal, recheck: lookup)
                return nil
            }

        // An earlier lookup may already be in flight when a writer exits or a
        // batch loses focus. Only a fresh, settled probe can settle that request.
        // The temporary input window's activation is intentionally ignored by
        // the app watcher. Verify the pane once it actually hands focus back.
        let restoredFocus = environment.temporaryInputWindowRestored
            .handleEvents(receiveOutput: { [weak self] _ in
                self?.lastTerminalHandback = ProcessInfo.processInfo.systemUptime
                self?.terminalFocusDidChange()
            })
            .filter { [weak self] in self?.terminalControlPendingTTYs.isEmpty == false }
        let recheckControl = controlLookup(for: app, terminal: terminal)
        var controlRequest: UInt64 = 0
        let controlRechecks = terminalControlRechecks
            .filter { $0 == terminal }
            .mapToVoid()
            .merge(with: restoredFocus)
            // A new request invalidates an in-flight answer. The existing timer
            // will probe again, so bursts of commands never queue extra probes.
            .handleEvents(receiveOutput: { controlRequest &+= 1 })
            .flatMapFirst { [weak self] _ -> AnyPublisher<TerminalReading, Never> in
                guard let self else { return Empty().eraseToAnyPublisher() }
                return self.pendingControlReading(for: app, lookup: recheckControl, requestRevision: { controlRequest })
            }
            .compactMap { [weak self] reading -> Void? in
                guard let self, !self.terminalControlPendingTTYs.isEmpty else { return nil }
                // A different pane or an unsupported configuration settles the
                // command even if the program change itself needs confirmation.
                self.terminalControlPendingTTYs = self.terminalControlPendingTTYs.filter { $0.key == reading.tty }
                let revision = controlRequest
                self.receiveTerminalProgram(reading, for: terminal, recheck: recheckControl) { revision == controlRequest }
                return nil
            }

        return terminalProgramChanges
            .filter { $0 == terminal }
            .mapToVoid()
            .merge(with: controlRechecks)
            .merge(with: lookedUp, terminalWatcher.watching(terminal, pid: pid).setOutputType(to: Void.self),
                   watchTerminalWriter(terminal).setOutputType(to: Void.self))
            // Leaving the front ends a Herdr pane lookup still retrying.
            .handleEvents(receiveCancel: { [weak self] in
                self?.terminalProgramGate.cancel(for: terminal)
            })
            .compactMap { [weak self] in self?.readTerminalContext(app) }
            .eraseToAnyPublisher()
    }
}

extension ApplicationVM {
    private func watchRuntimeRuleChange() {
        preferencesVM.runtimeRuleChangeNotifier.scopedChanges
            .sink { [weak self] scope in
                guard let self, let pick = self.pickedApplication.value,
                      !self.environment.isTemporaryInputWindowActivation(pick.app) else { return }
                // While a lookup is pending, an edit can affect the page or program
                // we just left. Returning to it compares equal even with new rules.
                let publishedApp = pick.context?.getApp() ?? self.appKind?.getApp()
                switch scope {
                case .browser:
                    guard let publishedApp, NSApplication.isBrowser(publishedApp) else { return }
                case .terminal:
                    guard let publishedApp, Terminal(publishedApp) != nil else { return }
                case .all:
                    break
                }
                self.focusBeforeUpdate = nil
                self.pendingFunctionKeyToggle = nil
                guard pick.context != nil else {
                    self.appKindNeedsRuleRefresh = true
                    // Only app rules can apply before the lookup finishes.
                    if case .all = scope { self.pickedApplication.send(pick) }
                    return
                }
                let next: AppKind
                if NSApplication.isBrowser(pick.app) {
                    next = self.readBrowserContext(pick.app, refreshingRules: true)
                } else if Terminal(pick.app) != nil {
                    next = self.readTerminalContext(pick.app)
                } else {
                    next = .from(pick.app, preferencesVM: self.preferencesVM)
                }
                self.pickedApplication.send((pick.app, next))
                self.appKind = next
            }
            .store(in: cancelBag)
    }

    private func watchAppsDiffChange() {
        environment.runningApplications
            .scan(AppsDiff.empty) { previous, apps in previous.diff(apps) }
            .assign(to: &$appsDiff)
    }

    private func activateAccessibilitiesForCurrentApp() {
        $appKind
            .compactMap { $0 }
            .filter { [weak self] _ in self?.preferencesVM.preferences.isEnhancedModeEnabled == true }
            .filter { [weak self] in self?.preferencesVM.isHideIndicator($0) != true }
            .sink { $0.getApp().activateAccessibilities() }
            .store(in: cancelBag)
    }
}

extension ApplicationVM {
    /// Publishes terminal lookup results. A change from a program to a shell in
    /// the same pane is believed only once `recheck` still reads a shell after
    /// the hold: the focused pane can read as a shell for a moment (focus
    /// briefly away), and publishing that flips the input source twice. A
    /// shell in another pane, or where either pane is unknown, is a pane
    /// switch; it and every other change publish at once, ending any hold.
    @MainActor
    final class TerminalProgramGate {
        private let hold: () -> AnyPublisher<Void, Never>
        /// Per terminal, the pane whose shell is on hold, and the wait for its recheck.
        private var holds: [Terminal: (
            pane: String, lookup: CurrentValueSubject<TerminalLookup, Never>,
            subscription: AnyCancellable, publish: (TerminalReading) -> Void
        )] = [:]

        init(hold: @escaping () -> AnyPublisher<Void, Never>) {
            self.hold = hold
        }

        func cancel(for terminal: Terminal) { holds[terminal] = nil }

        func receive(
            _ reading: TerminalReading,
            current: TerminalProgram?,
            for terminal: Terminal,
            confirmsControl: Bool = false,
            recheck: @escaping TerminalLookup,
            publish: @escaping (TerminalReading) -> Void
        ) {
            guard let current, reading.program == nil, let pane = reading.pane, pane == current.pane else {
                holds[terminal] = nil
                publish(reading)
                return
            }
            // Another read of the held shell (a refresh reads twice) keeps the first deadline.
            if holds[terminal]?.pane == pane {
                // A writer can exit while the watcher's delay or lookup is
                // in progress. Only a control-validated reading can settle it.
                if confirmsControl, let lookup = holds[terminal]?.lookup {
                    holds[terminal]?.publish = publish
                    lookup.send(recheck)
                }
                return
            }

            IndicatorDiagnostics.record("terminal.hold program=\(current.id) pane=\(pane)")
            let lookup = CurrentValueSubject<TerminalLookup, Never>(recheck)
            holds[terminal] = (pane, lookup, hold()
                .first()
                .flatMap { _ in
                    lookup.map { read in read().map(Optional.some).replaceEmpty(with: nil) }
                        .switchToLatest()
                        // An unanswered lookup ends the hold without publishing.
                        .first()
                        .compactMap { $0 }
                }
                .sink(
                    receiveCompletion: { [weak self] _ in self?.holds[terminal] = nil },
                    receiveValue: { [weak self] reading in self?.holds[terminal]?.publish(reading) }
                ), publish)
        }
    }
}
