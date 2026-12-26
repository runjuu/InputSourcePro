import AppKit
import AXSwift
import Foundation

extension PreferencesVM {
    func addBrowserRule(
        type: BrowserRuleType,
        value: String,
        sample: String,
        inputSourceId: String,
        hideIndicator: Bool,
        keyboardRestoreStrategy: KeyboardRestoreStrategy?,
        createdAt: Date = Date()
    ) {
        let rule = BrowserRule(context: container.viewContext)

        rule.createdAt = createdAt
        rule.type = type
        rule.value = value
        rule.sample = sample
        rule.inputSourceId = inputSourceId
        rule.keyboardRestoreStrategyRaw = keyboardRestoreStrategy?.rawValue
        rule.hideIndicator = hideIndicator
        rule.disabled = false

        if saveContext() {
            notifyRuntimeRulesChanged()
        }
    }

    func deleteBrowserRule(_ rule: BrowserRule) {
        container.viewContext.delete(rule)
        if saveContext() {
            notifyRuntimeRulesChanged()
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
        if saveContext({
            rule.type = type
            rule.value = value
            rule.sample = sample
            rule.inputSourceId = inputSourceId
            rule.hideIndicator = hideIndicator
            rule.keyboardRestoreStrategyRaw = keyboardRestoreStrategy?.rawValue
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    /// Sets the keyboard for this website only, leaving a broader rule that matches it unchanged.
    func setBrowserKeyboard(_ inputSourceId: String, for url: URL) {
        let rules = getBrowserRules()
        let matched = BrowserRule.firstEnabledRule(matching: url, in: rules)
        let own = BrowserRule.firstEnabledRule(matching: url, in: rules.filter { $0.type == .domain })
        let host = url.host ?? ""
        // Earlier rules win. Use a whole second because settings backups drop fractions.
        let createdAt = matched?.createdAt?.addingTimeInterval(-1) ?? Date()

        if let own {
            if own !== matched {
                own.createdAt = createdAt
            }

            updateBrowserRule(
                own,
                type: .domain,
                value: host,
                sample: url.absoluteString,
                inputSourceId: inputSourceId,
                hideIndicator: own.hideIndicator,
                keyboardRestoreStrategy: own.keyboardRestoreStrategy
            )
        } else {
            addBrowserRule(
                type: .domain,
                value: host,
                sample: url.absoluteString,
                inputSourceId: inputSourceId,
                hideIndicator: matched?.hideIndicator ?? false,
                keyboardRestoreStrategy: matched?.keyboardRestoreStrategy,
                createdAt: createdAt
            )
        }
    }

    func toggleBrowserRule(_ rule: BrowserRule) {
        if saveContext({
            rule.disabled.toggle()
        }) {
            notifyRuntimeRulesChanged()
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
        return BrowserRule.firstEnabledRule(matching: url, in: getBrowserRules())
    }
}

extension PreferencesVM {
    var isNeedToDetectBrowserTabChanges: Bool {
        guard preferences.isEnhancedModeEnabled else { return false }

        return Browser.allCases.contains(where: isBrowserEnabled)
    }

    func isBrowserAndEnabled(_ app: NSRunningApplication) -> Bool {
        guard let browser = NSApplication.getBrowser(app)
        else { return false }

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
