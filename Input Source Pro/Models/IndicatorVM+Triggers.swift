import AppKit
import AXSwift
import Combine
import CombineExt

extension IndicatorVM {
    @MainActor
    enum ActivateEvent {
        case justHide
        case longMouseDown
        case showCurrentInputSource
        case appChanges(current: AppKind?, prev: AppKind?, inputSourceDidChange: Bool)
        case inputSourceChanges(InputSource, InputSourceChangeReason)
        case functionKeyModeChanges(FKeyMode)
        case capsLockChanges(Bool)

        func isAppChangesWithSameAppOrWebsite() -> Bool {
            switch self {
            case let .appChanges(current, prev, _):
                return current?.isSameAppOrWebsite(with: prev) == true
            case .inputSourceChanges:
                return false
            case .functionKeyModeChanges, .capsLockChanges:
                return false
            case .longMouseDown, .showCurrentInputSource:
                return false
            case .justHide:
                return false
            }
        }

        var isAppChangesWithUnchangedInputSource: Bool {
            switch self {
            case let .appChanges(_, _, inputSourceDidChange):
                return !inputSourceDidChange
            default:
                return false
            }
        }

        var isJustHide: Bool {
            switch self {
            case .justHide: return true
            default: return false
            }
        }

        func shouldActivateInitially(
            onAppSwitch: Bool,
            onInputFocus: Bool,
            isInputFocused: @autoclosure () -> Bool
        ) -> Bool {
            switch self {
            case .inputSourceChanges, .longMouseDown, .showCurrentInputSource, .functionKeyModeChanges, .capsLockChanges:
                // These events have already passed their own trigger preferences.
                return true
            case let .appChanges(_, _, inputSourceDidChange):
                return (onAppSwitch && inputSourceDidChange) || (onInputFocus && isInputFocused())
            case .justHide:
                return false
            }
        }
    }

    func longMouseDownPublisher() -> AnyPublisher<ActivateEvent, Never> {
        preferencesVM.$preferences
            .map(\.isActiveWhenLongpressLeftMouse)
            .removeDuplicates()
            .flatMapLatest { isEnabled -> AnyPublisher<ActivateEvent, Never> in
                guard isEnabled else { return Empty().eraseToAnyPublisher() }

                return AnyPublisher<NSEvent, Never>
                    .create { observer in
                        let monitor = NSEvent.addGlobalMonitorForEvents(
                            matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged],
                            handler: { observer.send($0) }
                        )

                        return AnyCancellable {
                            if let monitor = monitor {
                                NSEvent.removeMonitor(monitor)
                            }
                        }
                    }
                    .flatMapLatest { event -> AnyPublisher<Void, Never> in
                        if event.type == .leftMouseDown {
                            return Timer
                                .delay(seconds: 0.35)
                                .mapToVoid()
                                .eraseToAnyPublisher()
                        } else {
                            return Empty<Void, Never>().eraseToAnyPublisher()
                        }
                    }
                    .mapTo(.longMouseDown)
                    .eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    func showCurrentInputSourcePublisher() -> AnyPublisher<ActivateEvent, Never> {
        showCurrentInputSourceSubject
            .mapTo(.showCurrentInputSource)
            .eraseToAnyPublisher()
    }

    func functionKeyModeChangesPublisher() -> AnyPublisher<ActivateEvent, Never> {
        functionKeyModeChangeSubject
            .map { ActivateEvent.functionKeyModeChanges($0) }
            .eraseToAnyPublisher()
    }

    func capsLockChangesPublisher() -> AnyPublisher<ActivateEvent, Never> {
        Self.capsLockChangesPublisher(
            states: $isCapsLockOn.eraseToAnyPublisher(),
            enabled: preferencesVM.$preferences.map(\.isShowCapsLockStatus).eraseToAnyPublisher()
        )
    }

    static func capsLockChangesPublisher(
        states: AnyPublisher<Bool, Never>,
        enabled: AnyPublisher<Bool, Never>
    ) -> AnyPublisher<ActivateEvent, Never> {
        states
            .removeDuplicates()
            .dropFirst()
            .withLatestFrom(enabled) { (state: $0, enabled: $1) }
            .filter(\.enabled)
            .map { .capsLockChanges($0.state) }
            .eraseToAnyPublisher()
    }

    @MainActor
    enum ShortcutFeedback {
        case idle, showing, waitingForContext

        mutating func route(
            _ event: ActivateEvent,
            previous: State?,
            current: State,
            onSourceChange: Bool,
            onFocus: Bool,
            needsContext: (AppKind) -> Bool,
            hidden: (AppKind) -> Bool
        ) -> ActivateEvent? {
            let earlier = self
            self = .idle
            if case .inputSourceChanges(_, .shortcut) = event, let owner = current.shortcutOwner {
                // An app-only context cannot decide a program or website exclusion.
                if needsContext(owner) {
                    self = .waitingForContext
                    return .justHide
                }
                self = .showing
            } else if onSourceChange, earlier != .idle, current.confirmsEarlyShortcut(from: previous),
                      let app = current.appKind {
                if hidden(app) { return .justHide }
                // The terminal grace timer can publish the app before the first pane.
                if current.shortcutOwner != nil { self = earlier }
                if earlier == .waitingForContext {
                    return current.shortcutOwner == nil ? .inputSourceChanges(current.inputSource, .shortcut) : .justHide
                }
                if !onFocus { return nil }
            }
            // A same-layout handback only retires ownership. Keep any intervening manual badge.
            if let previous, current.isSame(with: previous) { return nil }
            return event
        }
    }

    /// A slow probe can publish a generic terminal first. Hold its automatic
    /// hint until the pane confirms that context, or another activation wins.
    @MainActor
    struct ActivationFeedback {
        private var shortcut = ShortcutFeedback.idle
        private var deferred: (app: NSRunningApplication, event: ActivateEvent)?
        private var confirmedShortcut = false
        private var functionKeyBadge: FKeyMode?

        mutating func supersedePendingHints(with event: ActivateEvent, in application: ApplicationVM) {
            switch event {
            case .justHide:
                return
            case let .functionKeyModeChanges(mode):
                self = Self()
                functionKeyBadge = mode
            case .capsLockChanges, .longMouseDown, .showCurrentInputSource:
                self = Self()
            case .appChanges, .inputSourceChanges:
                functionKeyBadge = nil
            }
            // Keep the program lookup running without letting a late field hint replace this event.
            application.cancelTerminalFieldHint()
        }

        mutating func route(
            _ event: ActivateEvent, previous: State?, current: State, resolving: Bool,
            supersededFieldApp: NSRunningApplication? = nil,
            functionKeys: ((AppKind) -> FKeyMode)? = nil,
            onSourceChange: Bool, onFocus: Bool, needsContext: (AppKind) -> Bool, hidden: (AppKind) -> Bool
        ) -> ActivateEvent? {
            confirmedShortcut = onSourceChange && shortcut != .idle && current.confirmsEarlyShortcut(from: previous)
            guard let event = shortcut.route(
                event, previous: previous, current: current, onSourceChange: onSourceChange,
                onFocus: onFocus, needsContext: needsContext, hidden: hidden
            ) else { return nil }
            let pending = deferred
            deferred = nil
            // A ruled pane publishes through appKind instead of resolvedTerminalFocus.
            // If it keeps the keyboard, preserve the trigger that selected it.
            if event.isAppChangesWithUnchangedInputSource || event.isJustHide,
               let app = pending?.app ?? supersededFieldApp, let next = current.appKind,
               next.getApp() == app, previous?.appKind?.getApp() == app,
               previous?.inputSource.persistentIdentifier == current.inputSource.persistentIdentifier {
                if hidden(next) { return .justHide }
                if let pending {
                    if resolving {
                        deferred = pending
                        return .justHide
                    }
                    switch pending.event {
                    case .inputSourceChanges where onSourceChange:
                        return pending.event
                    case let .appChanges(_, previousApp, true) where !event.isJustHide:
                        return .appChanges(current: next, prev: previousApp, inputSourceDidChange: true)
                    default:
                        break
                    }
                }
                if supersededFieldApp == app {
                    // A terminal rule can reset the mode shown by a newer badge.
                    if let functionKeyBadge, let functionKeys, functionKeys(next) != functionKeyBadge { return .justHide }
                    return nil
                }
            }
            guard resolving, let app = current.appKind?.getApp() else { return event }
            switch event {
            case .appChanges, .inputSourceChanges(_, .system), .inputSourceChanges(_, .appSpecified):
                guard !confirmedShortcut else { return nil }
                deferred = (app, event)
                return .justHide
            case .justHide where previous?.appKind?.getId() != current.appKind?.getId():
                // An app-switch exclusion applies to this first field as well.
                deferred = (app, event)
                return event
            default:
                return event
            }
        }

        mutating func resolve(
            _ focus: ApplicationVM.TerminalFocus, state: State, onFocus: Bool, focusedPID: @autoclosure () -> pid_t?
        ) -> ActivateEvent? {
            defer {
                deferred = nil
                confirmedShortcut = false
            }
            // Reselecting the current keyboard and disabling source hints both
            // leave the new field without shortcut feedback.
            let pending = deferred?.app == focus.app ? deferred?.event : nil
            guard pending != nil || onFocus && (focus.paneChanged || focus.fieldChanged),
                  state.appKind?.getApp() == focus.app, !focus.resolvedShortcut || !confirmedShortcut,
                  state.canShowFocusHint(in: focus.app, focusedPID: focusedPID(), resolving: false) else { return nil }
            return pending ?? .inputSourceChanges(state.inputSource, .noChanges)
        }
    }

    private func shortcutNeedsContext(_ owner: AppKind) -> Bool {
        let app = owner.getApp()
        if let terminal = Terminal(app), preferencesVM.isTerminalEnabled(terminal) {
            return preferencesVM.terminalRules.contains { !$0.disabled && $0.hideIndicator }
        }
        if let browser = NSApplication.getBrowser(app) {
            return preferencesVM.preferences.isEnhancedModeEnabled && preferencesVM.isBrowserEnabled(browser)
        }
        return false
    }

    func activationEvents() -> AnyPublisher<ActivateEvent, Never> {
        let otherEvents = Publishers.MergeMany([
            longMouseDownPublisher(),
            showCurrentInputSourcePublisher(),
            functionKeyModeChangesPublisher(),
            capsLockChangesPublisher(),
        ])
        let changes = $state.withPrevious()
        let focus = applicationVM.resolvedTerminalFocus
        let invalidations = applicationVM.terminalFocusInvalidated
        return Deferred { [weak self] in
            var feedback = ActivationFeedback()
            let resolved = focus.compactMap { [weak self] focus -> ActivateEvent? in
                guard let self else { return nil }
                return feedback.resolve(
                    focus, state: self.state, onFocus: self.preferencesVM.needDetectFocusedFieldChanges(app: focus.app),
                    focusedPID: InputSourceSwitcher.groupFocus(expectedPID: focus.app.processIdentifier).pid
                )
            }
            return changes.compactMap { [weak self] previous, current -> ActivateEvent? in
                guard let self else { return .justHide }
                let preferences = self.preferencesVM.preferences
                let event = Self.activationEvent(
                    previous: previous,
                    current: current,
                    onAppSwitch: preferences.isActiveWhenSwitchApp,
                    onInputFocus: preferences.isActiveWhenFocusedElementChangesEnabled,
                    onInputSourceChange: preferences.isActiveWhenSwitchInputSource,
                    hideWhenSwitchAppWithForceKeyboard: preferences.isHideWhenSwitchAppWithForceKeyboard
                )
                return feedback.route(
                    event, previous: previous, current: current,
                    resolving: current.appKind.map { self.applicationVM.isResolvingTerminal($0.getApp()) } == true,
                    supersededFieldApp: self.applicationVM.supersededTerminalFieldApp,
                    functionKeys: self.preferencesVM.functionKeyMode,
                    onSourceChange: preferences.isActiveWhenSwitchInputSource,
                    onFocus: preferences.isActiveWhenFocusedElementChangesEnabled,
                    needsContext: self.shortcutNeedsContext, hidden: self.preferencesVM.isHideIndicator
                )
            }
            .merge(with: otherEvents)
            .handleEvents(receiveOutput: { [weak self] event in
                guard let self else { return }
                feedback.supersedePendingHints(with: event, in: self.applicationVM)
            })
            .merge(with: resolved, invalidations.compactMap { _ -> ActivateEvent? in
                feedback = ActivationFeedback()
                return nil
            })
        }
        .eraseToAnyPublisher()
    }

    static func activationEvent(
        previous: State?,
        current: State,
        onAppSwitch: Bool,
        onInputFocus: Bool,
        onInputSourceChange: Bool,
        hideWhenSwitchAppWithForceKeyboard: Bool
    ) -> ActivateEvent {
        let inputSourceDidChange = previous?.inputSource.persistentIdentifier != current.inputSource.persistentIdentifier

        // Reconciliation can discover an external switch during an app update.
        if previous != nil, inputSourceDidChange, onInputSourceChange,
           case .system = current.inputSourceChangeReason {
            return .inputSourceChanges(current.inputSource, current.inputSourceChangeReason)
        }

        if previous?.appKind?.getId() != current.appKind?.getId() {
            let event = ActivateEvent.appChanges(
                current: current.appKind,
                prev: previous?.appKind,
                inputSourceDidChange: inputSourceDidChange
            )

            guard onAppSwitch || onInputFocus else { return .justHide }
            if hideWhenSwitchAppWithForceKeyboard {
                switch current.inputSourceChangeReason {
                case .appSpecified(.cached):
                    return event
                default:
                    return .justHide
                }
            }
            return event
        }

        if inputSourceDidChange {
            switch current.inputSourceChangeReason {
            case .noChanges:
                return .justHide
            case .system, .shortcut, .appSpecified:
                guard onInputSourceChange else { return .justHide }
                return .inputSourceChanges(current.inputSource, current.inputSourceChangeReason)
            }
        }

        // Another pane running the same program keeps the id but is a new
        // context; with focus hints on, show it like landing in a new field.
        if onInputFocus, current.appKind?.getTerminalInfo() != nil,
           current.appKind?.isSameAppOrWebsite(with: previous?.appKind) == false {
            return .appChanges(current: current.appKind, prev: previous?.appKind, inputSourceDidChange: false)
        }

        return .justHide
    }
}

extension IndicatorVM.ActivateEvent: @preconcurrency CustomStringConvertible {
    var description: String {
        switch self {
        case let .appChanges(current, prev, inputSourceDidChange):
            return "appChanges(\(String(describing: current)), \(String(describing: prev)), inputSourceDidChange: \(inputSourceDidChange))"
        case .inputSourceChanges:
            return "inputSourceChanges"
        case let .functionKeyModeChanges(mode):
            return "functionKeyModeChanges(\(mode.rawValue))"
        case let .capsLockChanges(isOn):
            return "capsLockChanges(\(isOn))"
        case .longMouseDown:
            return "longMouseDown"
        case .showCurrentInputSource:
            return "showCurrentInputSource"
        case .justHide:
            return "justHide"
        }
    }
}

extension IndicatorVM.ActivateEvent {
    // AppKind's description can include a browser URL; log only process identity.
    var diagnosticDescription: String {
        switch self {
        case let .appChanges(current, previous, changed):
            return "appChanges(pid=\(current?.getApp().processIdentifier ?? 0),previousPID=\(previous?.getApp().processIdentifier ?? 0),sourceChanged=\(changed))"
        case let .inputSourceChanges(source, reason):
            return "inputSourceChanges(source=\(source.persistentIdentifier),reason=\(reason.diagnosticDescription))"
        default:
            return description
        }
    }
}

extension IndicatorVM.InputSourceChangeReason {
    var diagnosticDescription: String {
        switch self {
        case .noChanges: return "noChanges"
        case .system: return "system"
        case .shortcut: return "shortcut"
        case .appSpecified: return "appSpecified"
        }
    }
}
