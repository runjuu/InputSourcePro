import AppKit
import Foundation

extension PreferencesVM {
    @discardableResult
    func addAppCustomization(_ app: NSRunningApplication) -> AppRule? {
        guard let url = app.bundleURL ?? app.executableURL,
              let bundleId = app.bundleId()
        else { return nil }

        return addAppCustomization(url, bundleId: bundleId)
    }

    func addAppCustomization(_ url: URL, bundleId: String) -> AppRule {
        if let appCustomization = getAppCustomization(bundleId: bundleId) {
            return appCustomization
        }

        let appCustomization = insertAppCustomization(url, bundleId: bundleId)
        if saveContext() {
            notifyRuntimeRulesChanged()
        }
        return appCustomization
    }

    private func insertAppCustomization(_ url: URL, bundleId: String) -> AppRule {
        let rule = AppRule(context: container.viewContext)
        rule.createdAt = Date()
        rule.url = url
        rule.bundleId = bundleId
        rule.bundleName = FileManager.default.displayName(atPath: url.path)
        return rule
    }

    func setAppMenuKeyboard(_ keyboard: InputSource?, for app: NSRunningApplication) {
        let rule: AppRule
        if let existing = getAppCustomization(app: app) {
            guard keyboard != nil || (!existing.disabled && !(existing.inputSourceId ?? "").isEmpty) else { return }
            rule = existing
        } else {
            guard keyboard != nil, let url = app.bundleURL ?? app.executableURL,
                  let bundleId = app.bundleId()
            else { return }

            rule = insertAppCustomization(url, bundleId: bundleId)
        }

        if rule.disabled { rule.disabled = false }
        setForceKeyboard(rule, keyboard?.persistentIdentifier)
    }

    func resetAppRuleSettings(_ rule: AppRule) {
        if saveContext({
            rule.inputSourceId = nil
            rule.doRestoreKeyboard = false
            rule.doNotRestoreKeyboard = false
            rule.hideIndicator = false
            rule.forceEnglishPunctuation = false
            rule.functionKeyMode = nil
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func removeAppCustomization(_ appCustomization: AppRule) {
        container.viewContext.delete(appCustomization)
        if saveContext() {
            notifyRuntimeRulesChanged()
        }
    }

    func setForceKeyboard(_ appCustomization: AppRule?, _ inputSourceId: String?) {
        guard let appCustomization = appCustomization else { return }

        if saveContext({
            appCustomization.inputSourceId = inputSourceId
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func keyboardRestoreStrategy(for app: AppRule) -> KeyboardRestoreStrategy? {
        switch (app.doRestoreKeyboard, app.doNotRestoreKeyboard) {
        case (true, true):
            return preferences.isRestorePreviouslyUsedInputSource ? .UseDefaultKeyboardInstead : .RestorePreviouslyUsedOne
        case (true, false):
            return .RestorePreviouslyUsedOne
        case (false, true):
            return .UseDefaultKeyboardInstead
        case (false, false):
            return nil
        }
    }

    func setKeyboardRestoreStrategy(_ strategy: KeyboardRestoreStrategy?, for apps: Set<AppRule>) {
        if saveContext({
            for app in apps {
                app.doRestoreKeyboard = strategy == .RestorePreviouslyUsedOne
                app.doNotRestoreKeyboard = strategy == .UseDefaultKeyboardInstead
            }
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func setHideIndicator(_ appCustomization: AppRule?, _ hideIndicator: Bool) {
        guard let appCustomization = appCustomization else { return }

        if saveContext({
            appCustomization.hideIndicator = hideIndicator
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func setForceEnglishPunctuation(_ appCustomization: AppRule?, _ forceEnglishPunctuation: Bool) {
        guard let appCustomization = appCustomization else { return }

        if saveContext({
            appCustomization.forceEnglishPunctuation = forceEnglishPunctuation
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func setFunctionKeyMode(_ appCustomization: AppRule?, _ mode: FKeyMode?) {
        guard let appCustomization = appCustomization else { return }

        if saveContext({
            appCustomization.functionKeyMode = mode
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func setDisabled(_ appCustomization: AppRule?, _ disabled: Bool) {
        guard let appCustomization = appCustomization else { return }

        if saveContext({
            appCustomization.disabled = disabled
        }) {
            notifyRuntimeRulesChanged()
        }
    }

    func getActiveAppCustomization(app: NSRunningApplication) -> AppRule? {
        guard let rule = getAppCustomization(app: app), !rule.disabled else { return nil }
        return rule
    }

    func getAppCustomization(app: NSRunningApplication) -> AppRule? {
        return getAppCustomization(bundleId: app.bundleId())
    }

    func getAppCustomization(bundleId: String?) -> AppRule? {
        guard let bundleId = bundleId else { return nil }

        do {
            return try AppRule.matching(bundleId: bundleId, in: container.viewContext)
        } catch {
            print("getAppCustomization(bundleId) error: \(error.localizedDescription)")
            return nil
        }
    }

    func cleanRemovedAppCustomizationIfNeed() {
        guard preferences.prevInstalledBuildVersion < 308 else { return }

        let request = AppRule.fetchRequest()

        request.predicate = NSPredicate(format: "removed == %@", "1")

        do {
            let appRules = try container.viewContext.fetch(request)
            appRules.forEach { removeAppCustomization($0) }
        } catch {
            print("cleanRemovedAppCustomization error: \(error.localizedDescription)")
        }
    }
}
