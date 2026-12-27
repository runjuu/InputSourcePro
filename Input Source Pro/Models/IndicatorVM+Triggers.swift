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

    func stateChangesPublisher() -> AnyPublisher<ActivateEvent, Never> {
        $state
            .withPrevious()
            .map { [weak self] previous, current -> ActivateEvent in
                guard let preferences = self?.preferencesVM.preferences else { return .justHide }
                return Self.activationEvent(
                    previous: previous,
                    current: current,
                    onAppSwitch: preferences.isActiveWhenSwitchApp,
                    onInputFocus: preferences.isActiveWhenFocusedElementChangesEnabled,
                    onInputSourceChange: preferences.isActiveWhenSwitchInputSource,
                    hideWhenSwitchAppWithForceKeyboard: preferences.isHideWhenSwitchAppWithForceKeyboard
                )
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
