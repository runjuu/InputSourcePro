import AppKit
import AXSwift
import Combine
import CombineExt
import KeyboardShortcuts
import os

@MainActor
final class IndicatorVM: ObservableObject {
    private var cancelBag = CancelBag()
    private lazy var shortcutTriggerManager = ShortcutTriggerManager(preferencesVM: preferencesVM)

    let applicationVM: ApplicationVM
    let preferencesVM: PreferencesVM
    let inputSourceVM: InputSourceVM
    let permissionsVM: PermissionsVM
    let punctuationService: PunctuationService

    let logger = ISPLogger(category: String(describing: IndicatorVM.self))

    /// The function-key mode currently enforced by the app (per-app rule, default,
    /// or shortcut override). Published so the Function Keys settings chip can mirror
    /// the live mode the indicator shows, instead of the stored global default.
    @Published private(set) var currentFKeyMode: FKeyMode?

    @Published private(set) var isCapsLockOn = NSEvent.modifierFlags.contains(.capsLock)

    /// Fires when the user toggles the function-key mode via the shortcut, so the
    /// indicator can show the new mode the same way it shows input-source changes.
    let functionKeyModeChangeSubject = PassthroughSubject<FKeyMode, Never>()

    let showCurrentInputSourceSubject = PassthroughSubject<Void, Never>()

    private var shortcutOwners: ShortcutConflict.Owners = [:]
    private var restoredShortcutOwners: ShortcutConflict.Restoration?
    @Published private(set) var shortcutConflicts: [String: String] = [:]

    @Published
    private(set) var state: State

    private let actionRelay = SourceReconciliationCore.SerializedActionRelay<Action>(
        onFault: { fault in
            NSLog("Input Source Pro: input-source action relay TERMINAL FAULT %@; subsequent actions rejected until restart", String(describing: fault))
        }
    )

    private(set) lazy var activateEventPublisher = activationEvents()
        .handleEvents(receiveOutput: { IndicatorDiagnostics.record("activation.emitted event=\($0.diagnosticDescription)") })
        .share()

    private(set) lazy var indicatorIsSuspendedPublisher = Self.indicatorSuspensionPublisher(
        lockNotificationCenter: DistributedNotificationCenter.default(),
        workspaceNotificationCenter: NSWorkspace.shared.notificationCenter
    )

    static func indicatorSuspensionPublisher(
        lockNotificationCenter: NotificationCenter,
        workspaceNotificationCenter: NotificationCenter
    ) -> AnyPublisher<Bool, Never> {
        let isLocked = Publishers.Merge(
            lockNotificationCenter
                .publisher(for: Notification.Name(rawValue: "com.apple.screenIsLocked"))
                .mapTo(true),
            lockNotificationCenter
                .publisher(for: Notification.Name(rawValue: "com.apple.screenIsUnlocked"))
                .mapTo(false)
        )
        .receive(on: DispatchQueue.main)
        .prepend(false)

        let isSleeping = Publishers.Merge(
            workspaceNotificationCenter
                .publisher(for: NSWorkspace.willSleepNotification)
                .mapTo(true),
            workspaceNotificationCenter
                .publisher(for: NSWorkspace.didWakeNotification)
                .mapTo(false)
        )
        .receive(on: DispatchQueue.main)
        .prepend(false)

        // Waking the Mac must not resume the indicator while the screen is locked.
        return Publishers.CombineLatest(isLocked, isSleeping)
            .map { isLocked, isSleeping in isLocked || isSleeping }
            .removeDuplicates()
            .share(replay: 1)
            .eraseToAnyPublisher()
    }

    init(
        permissionsVM: PermissionsVM,
        preferencesVM: PreferencesVM,
        applicationVM: ApplicationVM,
        inputSourceVM: InputSourceVM,
        focusBeforeUpdate: SilentUpdateFocus? = nil
    ) {
        self.permissionsVM = permissionsVM
        self.preferencesVM = preferencesVM
        self.applicationVM = applicationVM
        self.inputSourceVM = inputSourceVM
        self.punctuationService = PunctuationService(preferencesVM: preferencesVM)
        state = .from(
            preferencesVM: preferencesVM,
            inputSourceChangeReason: .system,
            applicationVM.appKind,
            InputSource.getCurrentInputSource()
        )

        clearAppKeyboardCacheIfNeed()
        watchState()
        watchPunctuationRules()
        watchFunctionKeyMode(focusBeforeUpdate: focusBeforeUpdate)
        watchCapsLock()
    }

    private func watchCapsLock() {
        let flags = Publishers.Merge(
            NSEvent.watch(matching: .flagsChanged),
            NSEvent.watchLocal(matching: .flagsChanged)
        )
        .map(\.modifierFlags)

        let resumed = Publishers.Merge(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).mapToVoid(),
            DistributedNotificationCenter.default()
                .publisher(for: Notification.Name("com.apple.screenIsUnlocked")).mapToVoid()
        )
        .receive(on: DispatchQueue.main)
        .map { NSEvent.modifierFlags }

        Self.confirmedCapsLockPublisher(
            states: Publishers.Merge(flags, resumed)
                .map { $0.contains(.capsLock) }
                .eraseToAnyPublisher(),
            initialState: isCapsLockOn
        )
        .handleEvents(receiveOutput: { IndicatorDiagnostics.record("capsLock.state on=\($0)") })
        .assign(to: &$isCapsLockOn)
    }

    static func confirmedCapsLockPublisher(
        states: AnyPublisher<Bool, Never>,
        initialState: Bool,
        confirmation: @escaping () -> AnyPublisher<Void, Never> = {
            Timer.delay(seconds: 0.1).mapToVoid().eraseToAnyPublisher()
        }
    ) -> AnyPublisher<Bool, Never> {
        states
            .removeDuplicates()
            .handleEvents(receiveOutput: { IndicatorDiagnostics.record("capsLock.raw on=\($0)") })
            .flatMapLatest { isOn -> AnyPublisher<Bool, Never> in
                // Input-source switching can briefly set the Caps Lock flag.
                // Confirm activation before publishing to either indicator; an off
                // event cancels the pending confirmation and clears the state now.
                isOn ? confirmation().first().mapTo(true).eraseToAnyPublisher()
                    : Just(false).eraseToAnyPublisher()
            }
            .prepend(initialState)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    private func clearAppKeyboardCacheIfNeed() {
        applicationVM.$appsDiff
            .sink { [weak self] appsDiff in
                for bundleId in appsDiff.removedBundleIds {
                    self?.preferencesVM.removeKeyboardCacheFor(bundleId: bundleId)
                }
            }
            .store(in: cancelBag)

        preferencesVM.$preferences
            .map(\.isRestorePreviouslyUsedInputSource)
            .removeDuplicates()
            .filter { $0 == false }
            .sink { [weak self] _ in
                self?.preferencesVM.clearInheritedKeyboardCache()
            }
            .store(in: cancelBag)
    }

    private func watchPunctuationRules() {
        Self.englishPunctuationPublisher(
            app: applicationVM.punctuationContexts,
            hasRule: { [weak self] target in self?.punctuationService.shouldEnable(for: target) == true }
        )
        .sink { [weak self] in self?.punctuationService.apply($0) }
        .store(in: cancelBag)
    }

    typealias PunctuationTarget = (app: NSRunningApplication, context: AppKind?)

    static func englishPunctuationPublisher(
        app: AnyPublisher<PunctuationTarget, Never>,
        hasRule: @escaping (PunctuationTarget) -> Bool
    ) -> AnyPublisher<PunctuationService.Decision, Never> {
        app.map { target in
            PunctuationService.Decision(
                app: target.app,
                isOn: hasRule(target),
                awaitingPage: target.context == nil && NSApplication.isBrowser(target.app)
            )
        }
        .eraseToAnyPublisher()
    }

    private func watchFunctionKeyMode(focusBeforeUpdate: SilentUpdateFocus?) {
        Self.watchFunctionKeyMode(
            apps: applicationVM.functionKeyContexts,
            defaults: preferencesVM.$preferences.map(\.functionKeyMode).eraseToAnyPublisher(),
            focusBeforeUpdate: focusBeforeUpdate,
            resolvedFocus: { [applicationVM] kind in
                applicationVM.isResolvingUpdateFocus(for: kind) ? nil : applicationVM.updateFocus(for: kind)
            },
            continuesToggle: applicationVM.continuesFunctionKeyToggle,
            preserve: { [weak self] in
                self?.currentFKeyMode = try? FKeyManager.getCurrentFKeyMode().get()
            },
            apply: { [weak self] in self?.applyFunctionKeyMode(for: $0) }
        )
        .store(in: cancelBag)
    }

    static func watchFunctionKeyMode<App>(
        apps: AnyPublisher<App?, Never>,
        defaults: AnyPublisher<FKeyMode, Never>,
        focusBeforeUpdate: SilentUpdateFocus?,
        resolvedFocus: @escaping (App) -> SilentUpdateFocus?,
        continuesToggle: @escaping (App, FKeyMode) -> Bool = { _, _ in false },
        preserve: @escaping () -> Void,
        apply: @escaping (App) -> Void
    ) -> AnyCancellable {
        // The keyboard subscription can consume its marker before this one runs.
        // A shortcut override lasts until the next switch, even across an update.
        var saved = focusBeforeUpdate
        // The toggle shortcut also writes the global default. A defaults
        // notification cannot establish that the user switched contexts.
        return apps.combineLatest(defaults.removeDuplicates()).sink { app, mode in
            guard let app else { return }
            if continuesToggle(app, mode) {
                saved = nil
                return
            }
            if let previous = saved {
                guard let focus = resolvedFocus(app) else { return preserve() }
                saved = nil
                if focus == previous { return preserve() }
            }
            apply(app)
        }
    }

    private func applyFunctionKeyMode(for appKind: AppKind) {
        let desiredMode = preferencesVM.functionKeyMode(for: appKind)

        guard desiredMode != currentFKeyMode else { return }

        do {
            try FKeyManager.setCurrentFKeyMode(desiredMode)
            currentFKeyMode = desiredMode
        } catch {
            logger.debug { "Failed to set function key mode: \(error.localizedDescription)" }
        }
    }
}

extension IndicatorVM {
    enum InputSourceChangeReason {
        case noChanges, system, shortcut, appSpecified(PreferencesVM.AppAutoSwitchKeyboardStatus)
    }

    @MainActor
    struct State {
        let appKind: AppKind?
        let inputSource: InputSource
        let inputSourceChangeReason: InputSourceChangeReason
        private(set) var shortcutOwner: AppKind? = nil

        static func from(_ snapshot: SourceReconciliationCore.Snapshot<AppKind, InputSource, InputSourceChangeReason>) -> State {
            State(
                appKind: snapshot.appKind, inputSource: snapshot.inputSource,
                inputSourceChangeReason: snapshot.inputSourceChangeReason,
                shortcutOwner: snapshot.shortcutOwner?.context
            )
        }

        func appForIndicator(_ event: ActivateEvent, published: AppKind?) -> AppKind? {
            // A focused panel or a slow terminal can receive the shortcut
            // before its app is published. A subsequent app switch wins.
            guard case .inputSourceChanges(_, .shortcut) = event,
                  let shortcutOwner, published?.getApp() == appKind?.getApp(),
                  shortcutOwner.getApp() != published?.getApp() else { return published }
            return shortcutOwner
        }

        func canShowFocusHint(in app: NSRunningApplication, focusedPID: pid_t?, resolving: Bool) -> Bool {
            focusedPID == app.processIdentifier && !resolving && shortcutOwner?.getApp() != app
        }

        func confirmsEarlyShortcut(from previous: State?) -> Bool {
            // A dismissed panel can share both the process and layout with the underlying window.
            guard let previous, case .shortcut = previous.inputSourceChangeReason,
                  case .shortcut = inputSourceChangeReason, let owner = previous.shortcutOwner else { return false }
            return owner.getApp() == appKind?.getApp() && previous.inputSource == inputSource
        }

        func isSame(with other: State) -> Bool {
            return State.isSame(self, other)
        }

        static func isSame(_ lhs: IndicatorVM.State, _ rhs: IndicatorVM.State) -> Bool {
            return SourceReconciliationCore.same(
                .init(appKind: lhs.appKind, inputSource: lhs.inputSource, inputSourceChangeReason: lhs.inputSourceChangeReason),
                .init(appKind: rhs.appKind, inputSource: rhs.inputSource, inputSourceChangeReason: rhs.inputSourceChangeReason),
                sameContext: { $0.isSameAppOrWebsite(with: $1, detectAddressBar: true) }
            )
        }

        static func from(
            preferencesVM _: PreferencesVM,
            inputSourceChangeReason: InputSourceChangeReason,
            _ appKind: AppKind?,
            _ inputSource: InputSource
        ) -> State {
            return .init(
                appKind: appKind,
                inputSource: inputSource,
                inputSourceChangeReason: inputSourceChangeReason
            )
        }
    }

    typealias Action = SourceReconciliationCore.Action<AppKind, InputSource>

    func send(_ action: Action) {
        actionRelay.send(action)
    }

    func refreshShortcut(undoable: Bool = true) {
        let previousOwners = preferencesVM.preferences.shortcutOwnerIDs ?? []
        let registrations = ShortcutConflict.registrations(
            for: shortcutBindings(), previousOwners: previousOwners, restoredOwners: restoredShortcutOwners ?? .init()
        ) {
            KeyboardShortcuts.getShortcut(for: .init($0))
        }
        restoredShortcutOwners = nil
        if undoable {
            registerShortcutOwnerUndo(restoring: shortcutOwners, replacing: registrations.ownersByTrigger)
        }
        shortcutOwners = registrations.ownersByTrigger
        if registrations.owners != previousOwners {
            preferencesVM.update(undoable: false) { $0.shortcutOwnerIDs = registrations.owners }
        }
        if shortcutConflicts != registrations.conflicts {
            shortcutConflicts = registrations.conflicts
        }
        shortcutTriggerManager.updateBindings(registrations.active)
    }

    private func registerShortcutOwnerUndo(
        restoring before: ShortcutConflict.Owners,
        replacing after: ShortcutConflict.Owners,
        fallback: ShortcutConflict.Owners = [:]
    ) {
        guard before != after else { return }
        preferencesVM.undoManager.registerUndo(withTarget: self) { vm in
            var restored = vm.restoredShortcutOwners ?? .init(recorded: vm.shortcutOwners)
            for trigger in Set(before.keys).union(after.keys) where before[trigger] != after[trigger] {
                restored.recorded[trigger] = before[trigger]
                restored.fallback[trigger] = fallback[trigger]
            }
            vm.restoredShortcutOwners = restored
            vm.registerShortcutOwnerUndo(restoring: after, replacing: before, fallback: vm.shortcutOwners)
        }
    }

    private static func keyboardOwner(_ context: AppKind?) -> SourceReconciliationCore.KeyboardOwner<AppKind> {
        let expected = context?.getApp().processIdentifier
        let focus = InputSourceSwitcher.groupFocus(expectedPID: expected)
        guard let pid = focus.pid else { return .unavailable }
        guard pid != expected else { return .current }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return .unavailable }
        let owner = AppKind.normal(app: app, info: (nil, true))
        return focus.panelPID == nil ? .otherApp(owner) : .panel(owner)
    }

    private func watchState() {
        let initial = SourceReconciliationCore.Snapshot(
            appKind: state.appKind,
            inputSource: state.inputSource,
            inputSourceChangeReason: state.inputSourceChangeReason
        )
        // R3 ownership contract: do not retain the VM's collaborators for the
        // lifetime of the scan. Promote weak owner to strong only for one action.
        let dependencies: () -> SourceReconciliationCore.Dependencies<AppKind, InputSource, InputSourceChangeReason>? = { [weak self] in
            guard let self else { return nil }
            let inputSourceVM = self.inputSourceVM
            return SourceReconciliationCore.Dependencies(
                readActual: { InputSourceSwitcher.inputSourceForReconciliation() },
                rule: { app in
                    guard let status = self.applicationVM.keyboardRule(for: app) else { return nil }
                    return (status.inputSource, .appSpecified(status))
                },
                select: { source, app, origin in
                    inputSourceVM.select(inputSource: source, app: app?.getApp(), origin: origin)
                },
                cache: { app, source, reason in
                    self.applicationVM.cacheKeyboardFor(app, keyboard: source, reason: reason)
                },
                noChanges: .noChanges,
                system: .system,
                shortcut: .shortcut,
                continuesSelection: self.applicationVM.continuesKeyboardChoiceAfterUpdate,
                prepareForContextChange: InputSourceSwitcher.prepareForContextChange,
                isPanelFocused: { PrivateInputSourceSelector.keyFocusPID() == $0.getApp().processIdentifier },
                panelSelectionSources: { InputSourceSwitcher.panelSelectionSources },
                keyboardOwner: Self.keyboardOwner,
                sameApplication: { $0.getApp().processIdentifier == $1.getApp().processIdentifier },
                shortcutContextRevision: { self.applicationVM.shortcutContextRevision },
                isResolvingContext: { self.applicationVM.isResolvingTerminal($0.getApp()) },
                isPublishedContext: { self.applicationVM.isPublishedContext($0) },
                noteEarlyShortcut: { self.applicationVM.noteEarlyShortcut(in: $0.getApp()) },
                pendingShortcut: { InputSourceSwitcher.pendingShortcut },
                prepareForPanelHandback: InputSourceSwitcher.prepareForPanelHandback
            )
        }
        SourceReconciliationCore.states(
            actions: actionRelay.publisher,
            initial: initial,
            dependencies: dependencies,
            sameContext: { $0.isSameAppOrWebsite(with: $1, detectAddressBar: true) }
        )
        .map { State.from($0) }
            .handleEvents(receiveOutput: {
                IndicatorDiagnostics.record("state.published source=\($0.inputSource.persistentIdentifier) reason=\($0.inputSourceChangeReason.diagnosticDescription) pid=\($0.appKind?.getApp().processIdentifier ?? 0)")
            })
            .assign(to: &$state)

        applicationVM.$appKind
            .compactMap { $0 }
            .sink(receiveValue: { [weak self] in self?.send(.appChanged($0)) })
            .store(in: cancelBag)

        inputSourceVM.inputSourceChangesPublisher
            .sink(receiveValue: { [weak self] in
                // Attribute the change before a blocking layout read can outlive panel focus.
                self?.send(.inputSourceChanged($0))
                self?.punctuationService.refreshInputSource()
            })
            .store(in: cancelBag)

        applicationVM.terminalSwitches
            .sink(receiveValue: { [weak self] in self?.send(.terminalSelection($0)) })
            .store(in: cancelBag)

        preferencesVM.undoRedoChanges
            .merge(with: preferencesVM.enabledInputSourceChanges)
            .sink { [weak self] _ in
                self?.refreshShortcut(undoable: false)
            }
            .store(in: cancelBag)

        refreshShortcut(undoable: false)
        send(.start)
    }

    private func shortcutBindings() -> [ShortcutBinding] {
        var bindings: [ShortcutBinding] = []

        for inputSource in InputSource.sources {
            let mode = preferencesVM.shortcutMode(for: inputSource)
            let trigger = preferencesVM.singleModifierTrigger(for: inputSource)
            let modifierCombo = preferencesVM.modifierCombo(for: inputSource)

            bindings.append(
                ShortcutBinding(
                    id: inputSource.persistentIdentifier,
                    mode: mode,
                    modifierCombo: modifierCombo,
                    singleModifierTrigger: trigger,
                    onTrigger: { [weak self] in
                        self?.send(.switchInputSourceByShortcut(inputSource))
                    }
                )
            )
        }

        for group in preferencesVM.getHotKeyGroups() {
            guard let id = group.id else { continue }

            let mode = preferencesVM.shortcutMode(for: group)
            let trigger = preferencesVM.singleModifierTrigger(for: group)
            let modifierCombo = preferencesVM.modifierCombo(for: group)

            bindings.append(
                ShortcutBinding(
                    id: id,
                    mode: mode,
                    modifierCombo: modifierCombo,
                    singleModifierTrigger: trigger,
                    onTrigger: { [weak self] in
                        self?.triggerHotKeyGroup(group)
                    }
                )
            )
        }

        bindings.append(
            ShortcutBinding(
                id: PreferencesVM.functionKeysToggleShortcutId,
                mode: preferencesVM.functionKeysToggleMode(),
                modifierCombo: preferencesVM.functionKeysToggleCombo(),
                singleModifierTrigger: preferencesVM.functionKeysToggleTrigger(),
                onTrigger: { [weak self] in
                    self?.toggleFunctionKeyMode()
                }
            )
        )

        bindings.append(
            ShortcutBinding(
                id: PreferencesVM.showCurrentInputSourceShortcutId,
                mode: preferencesVM.showCurrentInputSourceMode(),
                modifierCombo: preferencesVM.showCurrentInputSourceCombo(),
                singleModifierTrigger: preferencesVM.showCurrentInputSourceTrigger(),
                onTrigger: { [weak self] in
                    self?.showCurrentInputSourceSubject.send(())
                }
            )
        )

        return bindings
    }

    private func toggleFunctionKeyMode() {
        let current = currentFKeyMode
            ?? (try? FKeyManager.getCurrentFKeyMode().get())
            ?? preferencesVM.preferences.functionKeyMode
        let toggled: FKeyMode = current == .functionKeys ? .mediaKeys : .functionKeys

        // Persist as the new global default. This keeps the change for apps without a
        // per-app rule and keeps the General → "Default Function Keys" toggle in sync.
        // The synchronous `watchFunctionKeyMode` sink may re-apply a per-app rule here.
        preferencesVM.update { $0.functionKeyMode = toggled }

        // Force the live system mode afterwards so the toggle takes effect immediately,
        // even when the frontmost app has a per-app Function Keys rule. The rule
        // re-asserts on the next app switch.
        do {
            try FKeyManager.setCurrentFKeyMode(toggled)
            currentFKeyMode = toggled
            applicationVM.noteFunctionKeyToggle(toggled)
            functionKeyModeChangeSubject.send(toggled)
        } catch {
            logger.debug { "Failed to toggle function key mode: \(error.localizedDescription)" }
        }
    }

    private func triggerHotKeyGroup(_ group: HotKeyGroup) {
        let published = state.appKind?.getApp().processIdentifier
        let focus = InputSourceSwitcher.groupFocus(expectedPID: published)
        let pid = focus.pid ?? published
        guard let next = Self.nextInputSource(in: group.inputSources, expectedPID: pid) else { return }

        var panel: AppKind?
        // The second read expects the focused PID and can no longer
        // distinguish the panel from its underlying browser.
        if let panelPID = focus.panelPID ?? next.panelPID {
            guard let app = NSRunningApplication(processIdentifier: panelPID) else { return }
            panel = .normal(app: app, info: (nil, true))
        }
        send(.switchInputSourceByShortcut(next.source, panel: panel))
    }

    static func nextInputSource(
        in inputSources: [InputSource], expectedPID: pid_t? = nil
    ) -> (source: InputSource, panelPID: pid_t?)? {
        guard inputSources.count > 0 else { return nil }

        // A switch still in progress counts as current, so a quick second press moves on from its target.
        guard let current = InputSourceSwitcher.sourceForNextPress(expectedPID: expectedPID) else { return nil }
        let nextIndex = (
            (inputSources.firstIndex {
                current.source.persistentIdentifier == $0.persistentIdentifier
            } ?? -1) + 1
        ) % inputSources.count

        return (inputSources[nextIndex], current.panelPID)
    }
}
