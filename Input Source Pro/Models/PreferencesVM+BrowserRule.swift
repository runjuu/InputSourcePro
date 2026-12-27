import AppKit
import AXSwift
import Foundation

extension PreferencesVM {
    @discardableResult
    func addBrowserRule(
        type: BrowserRuleType,
        value: String,
        sample: String,
        inputSourceId: String,
        hideIndicator: Bool,
        keyboardRestoreStrategy: KeyboardRestoreStrategy?,
        isHostKeyboardOverride: Bool = false
    ) -> BrowserRule {
        let rule = BrowserRule(context: container.viewContext)

        rule.createdAt = Date()
        rule.type = type
        rule.value = value
        rule.sample = sample
        rule.inputSourceId = inputSourceId
        rule.isHostKeyboardOverride = isHostKeyboardOverride
        rule.keyboardRestoreStrategyRaw = keyboardRestoreStrategy?.rawValue
        rule.hideIndicator = hideIndicator
        rule.disabled = false

        if saveContext() {
            notifyRuntimeRulesChanged(.browser)
        }

        return rule
    }

    func resetBrowserRuleSettings(_ rule: BrowserRule) {
        if !(rule.inputSourceId ?? "").isEmpty { rule.inputSourceId = nil }
        if rule.isHostKeyboardOverride { rule.isHostKeyboardOverride = false }
        if rule.keyboardRestoreStrategyRaw != nil { rule.keyboardRestoreStrategyRaw = nil }
        if rule.hideIndicator { rule.hideIndicator = false }
        if rule.forceEnglishPunctuation { rule.forceEnglishPunctuation = false }
        if rule.functionKeyModeRaw != nil { rule.functionKeyMode = nil }
        if rule.hasChanges, saveContext() {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func deleteBrowserRule(_ rule: BrowserRule) {
        container.viewContext.delete(rule)
        if saveContext() {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func updateBrowserRule(
        _ rule: BrowserRule,
        type: BrowserRuleType,
        value: String,
        sample: String,
        inputSourceId: String,
        hideIndicator: Bool,
        keyboardRestoreStrategy: KeyboardRestoreStrategy?
    ) {
        if rule.isHostKeyboardOverride,
           type != .domain || inputSourceId.isEmpty
               || BrowserRule.normalizedDomain(rule.value) != BrowserRule.normalizedDomain(value)
        {
            rule.isHostKeyboardOverride = false
        }
        if rule.type != type { rule.type = type }
        if (rule.value ?? "") != value { rule.value = value }
        if (rule.sample ?? "") != sample { rule.sample = sample }
        if (rule.inputSourceId ?? "") != inputSourceId { rule.inputSourceId = inputSourceId }
        if rule.hideIndicator != hideIndicator { rule.hideIndicator = hideIndicator }
        if rule.keyboardRestoreStrategy != keyboardRestoreStrategy {
            rule.keyboardRestoreStrategyRaw = keyboardRestoreStrategy?.rawValue
        }
        if rule.hasChanges, saveContext() {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func toggleBrowserRule(_ rule: BrowserRule) {
        if saveContext({
            rule.disabled.toggle()
        }) {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func setBrowserRuleDisabled(_ rule: BrowserRule, _ disabled: Bool) {
        guard rule.disabled != disabled else { return }
        if saveContext({
            rule.disabled = disabled
        }) {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func setBrowserRuleForceEnglishPunctuation(_ rule: BrowserRule, _ forceEnglishPunctuation: Bool) {
        guard rule.forceEnglishPunctuation != forceEnglishPunctuation else { return }
        if saveContext({
            rule.forceEnglishPunctuation = forceEnglishPunctuation
        }) {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func setBrowserRuleFunctionKeyMode(_ rule: BrowserRule, _ mode: FKeyMode?) {
        guard rule.functionKeyMode != mode else { return }
        if saveContext({
            rule.functionKeyMode = mode
        }) {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    func setBrowserRuleFriendlyName(_ rule: BrowserRule, _ friendlyName: String) {
        guard (rule.friendlyName ?? "") != friendlyName else { return }
        if saveContext({
            rule.friendlyName = friendlyName
        }) {
            notifyRuntimeRulesChanged(.browser)
        }
    }

    private func getBrowserRules() -> [BrowserRule] {
        let request = NSFetchRequest<BrowserRule>(entityName: "BrowserRule")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]

        do {
            return try container.viewContext.fetch(request)
        } catch {
            print("getBrowserRules() error: \(error.localizedDescription)")
            return []
        }
    }

    func getBrowserRule(url: URL) -> BrowserRule? {
        BrowserRule.firstEnabledRule(matching: url, in: getBrowserRules())
    }

    private func exactHostRules(
        matching url: URL,
        sources: @autoclosure () -> [InputSource]
    ) -> (withKeyboard: BrowserRule?, editable: BrowserRule?, enabled: [BrowserRule]) {
        let matches = getBrowserRules().filter { $0.type == .domain && $0.validate(url: url) }
        let enabled = matches.filter { !$0.disabled }
        let active = enabled.first { $0.isHostKeyboardOverride && $0.forcedKeyboard(in: sources()) != nil }
            ?? enabled.first { $0.forcedKeyboard(in: sources()) != nil }
        let editable = enabled.first(where: \.isHostKeyboardOverride) ?? active ?? enabled.first ?? matches.first
        return (active, editable, enabled)
    }

    func browserHostKeyboard(for url: URL, in sources: [InputSource]) -> InputSource? {
        exactHostRules(matching: url, sources: sources).withKeyboard?.forcedKeyboard(in: sources)
    }

    func setBrowserHostKeyboard(_ keyboard: InputSource?, for url: URL) {
        guard let host = url.host, !host.isEmpty else { return }
        lazy var sources = InputSource.sources
        let matches = exactHostRules(matching: url, sources: sources)
        if let keyboard {
            guard let rule = matches.editable else {
                addBrowserRule(
                    type: .domain,
                    value: host,
                    sample: url.absoluteString,
                    inputSourceId: keyboard.persistentIdentifier,
                    hideIndicator: false,
                    keyboardRestoreStrategy: nil,
                    isHostKeyboardOverride: true
                )
                return
            }
            let inputSourceId = keyboard.persistentIdentifier
            if rule.inputSourceId != inputSourceId { rule.inputSourceId = inputSourceId }
            if !rule.isHostKeyboardOverride { rule.isHostKeyboardOverride = true }
            if rule.disabled { rule.disabled = false }
            guard rule.hasChanges else { return }
        } else {
            let assigned = matches.enabled.filter { !($0.inputSourceId ?? "").isEmpty }
            guard !assigned.isEmpty else { return }
            for rule in assigned {
                rule.inputSourceId = nil
                if rule.isHostKeyboardOverride { rule.isHostKeyboardOverride = false }
            }
        }
        if saveContext() {
            notifyRuntimeRulesChanged(.browser)
        }
    }
}

extension PreferencesVM {
    var isNeedToDetectBrowserTabChanges: Bool {
        guard preferences.isEnhancedModeEnabled else { return false }

        return Browser.allCases.contains(where: isBrowserEnabled)
    }

    func isBrowserAndEnabled(_ app: NSRunningApplication) -> Bool {
        guard preferences.isEnhancedModeEnabled, let browser = NSApplication.getBrowser(app) else { return false }

        return isBrowserEnabled(browser)
    }

    func isBrowserEnabled(_ browser: Browser) -> Bool {
        switch browser {
        case .Safari:
            return preferences.isEnableURLSwitchForSafari
        case .SafariTechnologyPreview:
            return preferences.isEnableURLSwitchForSafariTechnologyPreview
        case .Chrome:
            return preferences.isEnableURLSwitchForChrome
        case .Chromium:
            return preferences.isEnableURLSwitchForChromium
        case .Arc:
            return preferences.isEnableURLSwitchForArc
        case .Edge:
            return preferences.isEnableURLSwitchForEdge
        case .Brave:
            return preferences.isEnableURLSwitchForBrave
        case .BraveBeta:
            return preferences.isEnableURLSwitchForBraveBeta
        case .BraveNightly:
            return preferences.isEnableURLSwitchForBraveNightly
        case .Vivaldi:
            return preferences.isEnableURLSwitchForVivaldi
        case .Opera:
            return preferences.isEnableURLSwitchForOpera
        case .Thorium:
            return preferences.isEnableURLSwitchForThorium
        case .Firefox:
            return preferences.isEnableURLSwitchForFirefox
        case .FirefoxDeveloperEdition:
            return preferences.isEnableURLSwitchForFirefoxDeveloperEdition
        case .FirefoxNightly:
            return preferences.isEnableURLSwitchForFirefoxNightly
        case .Zen:
            return preferences.isEnableURLSwitchForZen
        case .Dia:
            return preferences.isEnableURLSwitchForDia
        case .Helium:
            return preferences.isEnableURLSwitchForHelium
        case .Comet:
            return preferences.isEnableURLSwitchForComet
        case .Aside:
            return preferences.isEnableURLSwitchForAside
        case .Whale:
            return preferences.isEnableURLSwitchForWhale
        case .EgoLite:
            return preferences.isEnableURLSwitchForEgoLite
        }
    }

    func getBrowserInfo(app: NSRunningApplication) -> (url: URL, rule: BrowserRule?)? {
        guard let url = getBrowserURL(app.bundleIdentifier, application: Application(app)) else { return nil }

        return (url, getBrowserRule(url: url))
    }
}
