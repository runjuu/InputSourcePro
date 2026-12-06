import AppKit

extension PreferencesVM {
    /// The controlled pane whose own source takes precedence over rules and the cache.
    func controlledTerminalPane(_ appKind: AppKind) -> (terminal: Terminal, tty: String)? {
        guard let terminal = Terminal(appKind.getApp()),
              let tty = appKind.getTerminalInfo()?.program.tty ?? appKind.controlledShellTTY,
              terminalControl.isControlled(tty, in: terminal) else { return nil }
        return (terminal, tty)
    }

    func appNeedCacheKeyboard(_ appKind: AppKind) -> Bool {
        // A program rule is a forced default unless a restore strategy is explicitly set.
        // A controlled pane keeps its own source instead (`TerminalControlTracker`).
        if let terminalRule = appKind.getTerminalInfo()?.rule,
           let keyboardRestoreStrategy = terminalRule.keyboardRestoreStrategy
        {
            switch keyboardRestoreStrategy {
            case .RestorePreviouslyUsedOne:
                return true
            case .UseDefaultKeyboardInstead:
                return false
            }
        }

        if appKind.controlledShellTTY != nil
            || controlledTerminalPane(appKind) != nil
            || appKind.getTerminalInfo()?.rule?.forcedKeyboard != nil
        {
            return false
        }

        if let browserRule = appKind.getBrowserInfo()?.rule,
           let keyboardRestoreStrategy = browserRule.keyboardRestoreStrategy
        {
            switch keyboardRestoreStrategy {
            case .RestorePreviouslyUsedOne:
                return true
            case .UseDefaultKeyboardInstead:
                return false
            }
        }

        let appRule = getActiveAppCustomization(app: appKind.getApp())

        if appRule?.doNotRestoreKeyboard == true {
            return false
        }

        if appRule?.doRestoreKeyboard == true {
            return true
        }

        return preferences.isRestorePreviouslyUsedInputSource
    }

    func cacheKeyboardFor(_ appKind: AppKind, keyboard: InputSource) {
        let defaultKeyboard = getAppDefaultKeyboard(appKind)

        if appNeedCacheKeyboard(appKind),
           defaultKeyboard?.persistentIdentifier != keyboard.persistentIdentifier
        {
            appKeyboardCache.save(appKind, keyboard: keyboard)
        } else {
            appKeyboardCache.remove(appKind)
        }
    }

    func removeKeyboardCacheFor(bundleId: String) {
        appKeyboardCache.remove(byBundleId: bundleId)
    }

    func clearKeyboardCache() {
        appKeyboardCache.clear()
    }

    enum AppAutoSwitchKeyboardStatus {
        case cached(InputSource), specified(InputSource)

        var inputSource: InputSource {
            switch self {
            case let .cached(i): return i
            case let .specified(i): return i
            }
        }
    }

    func getAppAutoSwitchKeyboard(
        _ appKind: AppKind
    ) -> AppAutoSwitchKeyboardStatus? {
        // A controlled pane goes back to its own source, or stays as it is.
        if let pane = controlledTerminalPane(appKind) {
            return terminalControl.current(on: pane.tty, in: pane.terminal).map { .specified($0) }
        }

        if let cachedKeyboard = getAppCachedKeyboard(appKind) {
            return .cached(cachedKeyboard)
        }

        if let defaultKeyboard = getAppDefaultKeyboard(appKind) {
            return .specified(defaultKeyboard)
        }

        // Fallback to system-wide default keyboard to prevent input method getting stuck
        // This ensures that apps without specific keyboard configuration will always
        // switch to the system default, resolving issues like ChatGPT → Terminal switching
        if let systemDefaultKeyboard = systemWideDefaultKeyboard {
            return .specified(systemDefaultKeyboard)
        }

        return nil
    }

    func getAppCachedKeyboard(_ appKind: AppKind) -> InputSource? {
        guard appNeedCacheKeyboard(appKind) else { return nil }
        return appKeyboardCache.retrieve(appKind)
    }

    func getAppDefaultKeyboard(_ appKind: AppKind) -> InputSource? {
        if appKind.getBrowserInfo()?.isFocusedOnAddressBar == true,
           let browserAddressKeyboard = browserAddressDefaultKeyboard
        {
            return browserAddressKeyboard
        }

        if let inputSource = appKind.getBrowserInfo()?.rule?.forcedKeyboard {
            return inputSource
        }

        if let inputSource = appKind.getTerminalInfo()?.rule?.forcedKeyboard {
            return inputSource
        }

        return getActiveAppCustomization(app: appKind.getApp())?.forcedKeyboard ?? systemWideDefaultKeyboard
    }
}
