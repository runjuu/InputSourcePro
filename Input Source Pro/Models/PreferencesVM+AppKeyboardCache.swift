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
        let override = restoreOverride(
            for: appKind.getApp().bundleId(),
            terminal: appKind.getTerminalInfo()?.rule,
            browser: appKind.getBrowserInfo()?.rule,
            controlled: appKind.controlledShellTTY != nil || controlledTerminalPane(appKind) != nil
        )
        return override.map { $0 == .RestorePreviouslyUsedOne } ?? preferences.isRestorePreviouslyUsedInputSource
    }

    private func restoreOverride(
        for bundleId: String?,
        terminal: TerminalRule? = nil,
        browser: BrowserRule? = nil,
        controlled: Bool = false
    ) -> KeyboardRestoreStrategy? {
        if let strategy = terminal?.keyboardRestoreStrategy { return strategy }
        if controlled || terminal?.forcedKeyboard != nil { return .UseDefaultKeyboardInstead }
        if let strategy = browser?.keyboardRestoreStrategy { return strategy }
        guard let app = getAppCustomization(bundleId: bundleId), !app.disabled else { return nil }
        return keyboardRestoreStrategy(for: app)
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

    func clearInheritedKeyboardCache() {
        lazy var rules = terminalRules
        appKeyboardCache.clear { key in
            let strategy: KeyboardRestoreStrategy?
            switch key.rule {
            case let .terminal(id, program):
                guard let rule = rules.first(where: { $0.id == id }), !rule.disabled,
                      rule.normalizedProgram == program else { return false }
                strategy = restoreOverride(for: key.bundleId, terminal: rule)
            case let .browser(id):
                guard let rule = try? container.viewContext.existingObject(with: id) as? BrowserRule,
                      !rule.disabled else { return false }
                strategy = restoreOverride(for: key.bundleId, browser: rule)
            case nil:
                strategy = restoreOverride(for: key.bundleId)
            }
            return strategy == .RestorePreviouslyUsedOne
        }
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
