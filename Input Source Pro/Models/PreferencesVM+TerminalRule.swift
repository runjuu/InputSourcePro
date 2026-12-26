import Foundation

extension PreferencesVM {
    var terminalRules: [TerminalRule] {
        preferences.terminalRules ?? []
    }

    /// Adds `rule`, or replaces the stored rule with the same id.
    func saveTerminalRule(_ rule: TerminalRule) {
        saveTerminalRules([rule])
    }

    func saveTerminalRules(_ updatedRules: [TerminalRule]) {
        guard !updatedRules.isEmpty else { return }
        var rules = terminalRules

        for rule in updatedRules {
            if let index = rules.firstIndex(where: { $0.id == rule.id }) {
                rules[index] = rule
            } else {
                rules.append(rule)
            }
        }

        setTerminalRules(rules)
    }

    func resetTerminalRuleSettings(_ rule: TerminalRule) {
        var updated = rule
        updated.inputSourceId = nil
        updated.hideIndicator = false
        updated.forceEnglishPunctuation = false
        updated.functionKeyMode = nil
        updated.keyboardRestoreStrategy = nil
        saveTerminalRule(updated)
    }

    func deleteTerminalRules(ids: Set<UUID>) {
        setTerminalRules(terminalRules.filter { !ids.contains($0.id) })
    }

    func getTerminalRule(program: TerminalProgram) -> TerminalRule? {
        lazy var sources = InputSource.sources
        return TerminalRule.firstEnabledRule(matching: program, in: terminalRules) { rule in
            if rule.hideIndicator || rule.forceEnglishPunctuation || rule.functionKeyMode != nil || rule.keyboardRestoreStrategy != nil {
                return true
            }
            guard let id = rule.inputSourceId, !id.isEmpty else { return false }
            return InputSource.resolvePersistedIdentifier(id, in: sources) != nil
        }
    }

    private func setTerminalRules(_ rules: [TerminalRule]) {
        update { $0.terminalRules = rules }
        notifyRuntimeRulesChanged(.terminal)
    }
}

extension PreferencesVM {
    func isTerminalEnabled(_ terminal: Terminal) -> Bool {
        preferences.enabledTerminals.contains(terminal.rawValue)
    }

    /// The tty of an enabled terminal's focused pane, whether it runs a program or a shell.
    func focusedTerminalTTY(_ terminal: Terminal) -> String? {
        isTerminalEnabled(terminal) ? terminalTTYs[terminal] : nil
    }

    func setTerminal(_ terminal: Terminal, enabled: Bool) {
        update { $0.setTerminal(terminal, enabled: enabled) }
        notifyRuntimeRulesChanged(.terminal)
    }
}

extension Preferences {
    mutating func setTerminal(_ terminal: Terminal, enabled: Bool) {
        // One write: each assignment goes to UserDefaults.
        enabledTerminals = enabledTerminals.filter { $0 != terminal.rawValue } + (enabled ? [terminal.rawValue] : [])
    }
}
