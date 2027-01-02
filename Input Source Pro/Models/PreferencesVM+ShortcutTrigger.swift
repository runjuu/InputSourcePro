import Foundation
import KeyboardShortcuts

private extension Preferences {
    mutating func setInputSourceTrigger(_ trigger: SingleModifierTrigger, for key: String, legacyKey: String?) {
        var triggers = singleModifierTriggerInputSourceMapping ?? [:]
        triggers[key] = trigger
        if let legacyKey {
            triggers.removeValue(forKey: legacyKey)
        }
        singleModifierTriggerInputSourceMapping = triggers
    }

    mutating func setGroupTrigger(_ trigger: SingleModifierTrigger, for id: String) {
        var triggers = singleModifierTriggerGroupMapping ?? [:]
        triggers[id] = trigger
        singleModifierTriggerGroupMapping = triggers
    }
}

extension PreferencesVM {
    private func shortcutPreferenceKey(for inputSource: InputSource) -> String {
        return inputSource.persistentIdentifier
    }

    private func legacyShortcutPreferenceKey(for inputSource: InputSource) -> String? {
        let key = shortcutPreferenceKey(for: inputSource)
        return key == inputSource.id ? nil : inputSource.id
    }

    static func inputSourceShortcutPreferenceKeyNormalizer(
        for inputSources: [InputSource]? = nil
    ) -> (String) -> String {
        let inputSources = inputSources ?? InputSource.sources
        let persistentKeys = Set(inputSources.map(\.persistentIdentifier))
        var targetByLegacyKey = [String: String]()

        for inputSource in inputSources {
            guard inputSource.persistentIdentifier != inputSource.id else { continue }

            // If the source id is still a current persistent key, keep it bound to
            // that source instead of migrating it to one of the mode-specific rows.
            if !persistentKeys.contains(inputSource.id), targetByLegacyKey[inputSource.id] == nil {
                targetByLegacyKey[inputSource.id] = inputSource.persistentIdentifier
            }

            if let inputModeID = inputSource.inputModeID,
               !persistentKeys.contains(inputModeID),
               targetByLegacyKey[inputModeID] == nil
            {
                targetByLegacyKey[inputModeID] = inputSource.persistentIdentifier
            }
        }

        return { key in
            if persistentKeys.contains(key) {
                return key
            }

            return targetByLegacyKey[key] ?? key
        }
    }

    static func normalizedInputSourceShortcutMapping<Value>(
        _ mapping: [String: Value],
        normalizeKey: (String) -> String
    ) -> [String: Value] {
        mapping.reduce(into: [:]) { result, entry in
            let normalizedKey = normalizeKey(entry.key)

            if result[normalizedKey] == nil || normalizedKey == entry.key {
                result[normalizedKey] = entry.value
            }
        }
    }

    func migrateShortcutPreferencesIfNeed(inputSources: [InputSource]? = nil) {
        let inputSources = inputSources ?? InputSource.sources
        let normalizeKey = Self.inputSourceShortcutPreferenceKeyNormalizer(for: inputSources)
        migrateKeyboardShortcutNames(for: inputSources, normalizeKey: normalizeKey)

        let current = SettingsBackupPreferences(preferences)
        var migrated = current
        migrated.normalizeInputSourceMappings(using: normalizeKey)
        guard migrated != current else { return }
        update(undoable: false) { preferences in
            preferences.shortcutModeInputSourceMapping = migrated.shortcutModeInputSourceMapping
            preferences.singleModifierTriggerInputSourceMapping = migrated.singleModifierTriggerInputSourceMapping
            preferences.singleModifierInputSourceMapping = migrated.singleModifierInputSourceMapping
        }
    }

    private func migrateKeyboardShortcutNames(for inputSources: [InputSource], normalizeKey: (String) -> String) {
        let persistentKeys = Set(inputSources.map(\.persistentIdentifier))
        let legacyKeys = Set(inputSources.map(\.id) + inputSources.compactMap(\.inputModeID)).subtracting(persistentKeys)

        for legacyKey in legacyKeys {
            let targetKey = normalizeKey(legacyKey)
            guard targetKey != legacyKey else { continue }

            let legacyName = KeyboardShortcuts.Name(legacyKey)
            let targetName = KeyboardShortcuts.Name(targetKey)

            guard let legacyShortcut = KeyboardShortcuts.getShortcut(for: legacyName)
            else { continue }

            if KeyboardShortcuts.getShortcut(for: targetName) == nil {
                KeyboardShortcuts.setShortcut(legacyShortcut, for: targetName)
                settingsSync.didMigrateShortcut(from: legacyKey, to: targetKey)
            }
            KeyboardShortcuts.setShortcut(nil, for: legacyName)
        }
    }

    func shortcutMode(for inputSource: InputSource) -> ShortcutTriggerMode {
        let modes = preferences.shortcutModeInputSourceMapping ?? [:]

        if let mode = modes[shortcutPreferenceKey(for: inputSource)] {
            return mode
        }

        if let legacyKey = legacyShortcutPreferenceKey(for: inputSource),
           let mode = modes[legacyKey]
        {
            return mode
        }

        return preferences.shortcutTriggerMode ?? .keyboardShortcut
    }

    func shortcutMode(for group: HotKeyGroup) -> ShortcutTriggerMode {
        guard let id = group.id else { return .keyboardShortcut }

        if let mode = (preferences.shortcutModeGroupMapping ?? [:])[id] {
            return mode
        }

        return preferences.shortcutTriggerMode ?? .keyboardShortcut
    }

    func singleModifierTrigger(for inputSource: InputSource) -> SingleModifierTrigger {
        let triggers = preferences.singleModifierTriggerInputSourceMapping ?? [:]

        if let trigger = triggers[shortcutPreferenceKey(for: inputSource)] {
            return trigger
        }

        if let legacyKey = legacyShortcutPreferenceKey(for: inputSource),
           let trigger = triggers[legacyKey]
        {
            return trigger
        }

        return preferences.singleModifierTrigger ?? .singlePress
    }

    func singleModifierTrigger(for group: HotKeyGroup) -> SingleModifierTrigger {
        guard let id = group.id else { return .singlePress }

        if let trigger = (preferences.singleModifierTriggerGroupMapping ?? [:])[id] {
            return trigger
        }

        return preferences.singleModifierTrigger ?? .singlePress
    }

    func modifierCombo(for inputSource: InputSource) -> ModifierCombo? {
        let mapping = preferences.singleModifierInputSourceMapping ?? [:]

        if let combo = mapping[shortcutPreferenceKey(for: inputSource)] {
            return combo
        }

        if let legacyKey = legacyShortcutPreferenceKey(for: inputSource) {
            return mapping[legacyKey]
        }

        return nil
    }

    func modifierCombo(for group: HotKeyGroup) -> ModifierCombo? {
        guard let id = group.id else { return nil }
        return (preferences.singleModifierGroupMapping ?? [:])[id]
    }

    func updateShortcutMode(_ mode: ShortcutTriggerMode, for inputSource: InputSource) {
        let key = shortcutPreferenceKey(for: inputSource)
        let legacyKey = legacyShortcutPreferenceKey(for: inputSource)

        update { preferences in
            var inputSourceModes = preferences.shortcutModeInputSourceMapping ?? [:]
            inputSourceModes[key] = mode
            if let legacyKey {
                inputSourceModes.removeValue(forKey: legacyKey)
            }
            preferences.shortcutModeInputSourceMapping = inputSourceModes

            if mode != .singleModifier {
                var inputSourceMapping = preferences.singleModifierInputSourceMapping ?? [:]
                inputSourceMapping.removeValue(forKey: key)
                if let legacyKey {
                    inputSourceMapping.removeValue(forKey: legacyKey)
                }
                preferences.singleModifierInputSourceMapping = inputSourceMapping
            }
        }
    }

    func updateShortcutMode(_ mode: ShortcutTriggerMode, for group: HotKeyGroup) {
        guard let id = group.id else { return }

        update { preferences in
            var groupModes = preferences.shortcutModeGroupMapping ?? [:]
            groupModes[id] = mode
            preferences.shortcutModeGroupMapping = groupModes

            if mode != .singleModifier {
                var groupMapping = preferences.singleModifierGroupMapping ?? [:]
                groupMapping.removeValue(forKey: id)
                preferences.singleModifierGroupMapping = groupMapping
            }
        }
    }

    func updateSingleModifierTrigger(_ trigger: SingleModifierTrigger, for inputSource: InputSource) {
        let key = shortcutPreferenceKey(for: inputSource)
        let legacyKey = legacyShortcutPreferenceKey(for: inputSource)

        update { $0.setInputSourceTrigger(trigger, for: key, legacyKey: legacyKey) }
    }

    func updateSingleModifierTrigger(_ trigger: SingleModifierTrigger, for group: HotKeyGroup) {
        guard let id = group.id else { return }

        update { $0.setGroupTrigger(trigger, for: id) }
    }

    func updateModifierCombo(_ combo: ModifierCombo?, for inputSource: InputSource) {
        let key = shortcutPreferenceKey(for: inputSource)
        let legacyKey = legacyShortcutPreferenceKey(for: inputSource)
        let normalizeInputSourceKey = Self.inputSourceShortcutPreferenceKeyNormalizer()

        update { preferences in
            var inputSourceMapping = preferences.singleModifierInputSourceMapping ?? [:]
            var groupMapping = preferences.singleModifierGroupMapping ?? [:]
            let inputSourceModes = preferences.shortcutModeInputSourceMapping ?? [:]
            let normalizedInputSourceModes = Self.normalizedInputSourceShortcutMapping(
                inputSourceModes,
                normalizeKey: normalizeInputSourceKey
            )
            let groupModes = preferences.shortcutModeGroupMapping ?? [:]
            let fallbackMode = preferences.shortcutTriggerMode ?? .keyboardShortcut

            func usesSingleModifierInputSource(_ id: String) -> Bool {
                let normalizedID = normalizeInputSourceKey(id)

                if let mode = normalizedInputSourceModes[normalizedID] {
                    return mode == .singleModifier
                }

                return fallbackMode == .singleModifier
            }

            func usesSingleModifierGroup(_ id: String) -> Bool {
                if let mode = groupModes[id] {
                    return mode == .singleModifier
                }
                return fallbackMode == .singleModifier
            }

            if let combo = combo {
                let duplicateInputSourceKeys = inputSourceMapping
                    .filter { $0.value == combo && usesSingleModifierInputSource($0.key) }
                    .map(\.key)
                let duplicateGroupKeys = groupMapping
                    .filter { $0.value == combo && usesSingleModifierGroup($0.key) }
                    .map(\.key)

                duplicateInputSourceKeys.forEach { inputSourceMapping.removeValue(forKey: $0) }
                duplicateGroupKeys.forEach { groupMapping.removeValue(forKey: $0) }

                inputSourceMapping[key] = combo
                if combo.keys.count > 1 {
                    preferences.setInputSourceTrigger(.singlePress, for: key, legacyKey: legacyKey)
                }
                if let legacyKey {
                    inputSourceMapping.removeValue(forKey: legacyKey)
                }
            } else {
                inputSourceMapping.removeValue(forKey: key)
                if let legacyKey {
                    inputSourceMapping.removeValue(forKey: legacyKey)
                }
            }

            preferences.singleModifierInputSourceMapping = inputSourceMapping
            preferences.singleModifierGroupMapping = groupMapping
        }
    }

    func updateModifierCombo(_ combo: ModifierCombo?, for group: HotKeyGroup) {
        guard let id = group.id else { return }
        let normalizeInputSourceKey = Self.inputSourceShortcutPreferenceKeyNormalizer()

        update { preferences in
            var inputSourceMapping = preferences.singleModifierInputSourceMapping ?? [:]
            var groupMapping = preferences.singleModifierGroupMapping ?? [:]
            let inputSourceModes = preferences.shortcutModeInputSourceMapping ?? [:]
            let normalizedInputSourceModes = Self.normalizedInputSourceShortcutMapping(
                inputSourceModes,
                normalizeKey: normalizeInputSourceKey
            )
            let groupModes = preferences.shortcutModeGroupMapping ?? [:]
            let fallbackMode = preferences.shortcutTriggerMode ?? .keyboardShortcut

            func usesSingleModifierInputSource(_ id: String) -> Bool {
                let normalizedID = normalizeInputSourceKey(id)

                if let mode = normalizedInputSourceModes[normalizedID] {
                    return mode == .singleModifier
                }

                return fallbackMode == .singleModifier
            }

            func usesSingleModifierGroup(_ id: String) -> Bool {
                if let mode = groupModes[id] {
                    return mode == .singleModifier
                }
                return fallbackMode == .singleModifier
            }

            if let combo = combo {
                let duplicateInputSourceKeys = inputSourceMapping
                    .filter { $0.value == combo && usesSingleModifierInputSource($0.key) }
                    .map(\.key)
                let duplicateGroupKeys = groupMapping
                    .filter { $0.value == combo && usesSingleModifierGroup($0.key) }
                    .map(\.key)

                duplicateInputSourceKeys.forEach { inputSourceMapping.removeValue(forKey: $0) }
                duplicateGroupKeys.forEach { groupMapping.removeValue(forKey: $0) }

                groupMapping[id] = combo
                if combo.keys.count > 1 {
                    preferences.setGroupTrigger(.singlePress, for: id)
                }
            } else {
                groupMapping.removeValue(forKey: id)
            }

            preferences.singleModifierInputSourceMapping = inputSourceMapping
            preferences.singleModifierGroupMapping = groupMapping
        }
    }

    func removeShortcutConfig(for group: HotKeyGroup) {
        guard let id = group.id else { return }

        if !id.isEmpty {
            let name = KeyboardShortcuts.Name(id)
            let previous = KeyboardShortcuts.getShortcut(for: name)
            KeyboardShortcuts.setShortcut(nil, for: name)
            registerKeyboardShortcutUndo(for: name, restoring: previous)
        }

        update { preferences in
            var groupModes = preferences.shortcutModeGroupMapping ?? [:]
            var groupTriggers = preferences.singleModifierTriggerGroupMapping ?? [:]
            var groupMapping = preferences.singleModifierGroupMapping ?? [:]

            groupModes.removeValue(forKey: id)
            groupTriggers.removeValue(forKey: id)
            groupMapping.removeValue(forKey: id)

            preferences.shortcutModeGroupMapping = groupModes
            preferences.singleModifierTriggerGroupMapping = groupTriggers
            preferences.singleModifierGroupMapping = groupMapping
        }
    }
}

// MARK: - Function Keys Toggle Shortcut

extension PreferencesVM {
    /// Stable identifier used both for the `KeyboardShortcuts.Recorder`/`KeyboardShortcuts.Name`
    /// and for the `ShortcutBinding` that triggers the function-keys toggle. Deliberately not a
    /// UUID so it never collides with a `HotKeyGroup` id.
    nonisolated static let functionKeysToggleShortcutId = "com.runjuu.isp.toggle-function-keys"

    func functionKeysToggleMode() -> ShortcutTriggerMode {
        preferences.functionKeysToggleShortcutMode ?? .keyboardShortcut
    }

    func functionKeysToggleTrigger() -> SingleModifierTrigger {
        preferences.functionKeysToggleSingleModifierTrigger ?? .singlePress
    }

    func functionKeysToggleCombo() -> ModifierCombo? {
        guard let combo = preferences.functionKeysToggleModifierCombo, !combo.keys.isEmpty
        else { return nil }
        return combo
    }

    func updateFunctionKeysToggleMode(_ mode: ShortcutTriggerMode) {
        update { preferences in
            preferences.functionKeysToggleShortcutMode = mode

            if mode != .singleModifier {
                preferences.functionKeysToggleModifierCombo = ModifierCombo(keys: [])
            }
        }
    }

    func updateFunctionKeysToggleTrigger(_ trigger: SingleModifierTrigger) {
        update { preferences in
            preferences.functionKeysToggleSingleModifierTrigger = trigger
        }
    }

    func updateFunctionKeysToggleCombo(_ combo: ModifierCombo?) {
        update { preferences in
            preferences.functionKeysToggleModifierCombo = combo ?? ModifierCombo(keys: [])
            if let combo, combo.keys.count > 1 {
                preferences.functionKeysToggleSingleModifierTrigger = .singlePress
            }
        }
    }
}

extension PreferencesVM {
    nonisolated static let showCurrentInputSourceShortcutId = "com.runjuu.isp.show-current-input-source"

    func showCurrentInputSourceMode() -> ShortcutTriggerMode {
        preferences.showCurrentInputSourceShortcutMode ?? .keyboardShortcut
    }

    func showCurrentInputSourceTrigger() -> SingleModifierTrigger {
        preferences.showCurrentInputSourceSingleModifierTrigger ?? .singlePress
    }

    func showCurrentInputSourceCombo() -> ModifierCombo? {
        guard let combo = preferences.showCurrentInputSourceModifierCombo, !combo.keys.isEmpty
        else { return nil }
        return combo
    }

    func updateShowCurrentInputSourceMode(_ mode: ShortcutTriggerMode) {
        update { preferences in
            preferences.showCurrentInputSourceShortcutMode = mode

            if mode != .singleModifier {
                preferences.showCurrentInputSourceModifierCombo = ModifierCombo(keys: [])
            }
        }
    }

    func updateShowCurrentInputSourceTrigger(_ trigger: SingleModifierTrigger) {
        update { preferences in
            preferences.showCurrentInputSourceSingleModifierTrigger = trigger
        }
    }

    func updateShowCurrentInputSourceCombo(_ combo: ModifierCombo?) {
        update { preferences in
            preferences.showCurrentInputSourceModifierCombo = combo ?? ModifierCombo(keys: [])
            if let combo, combo.keys.count > 1 {
                preferences.showCurrentInputSourceSingleModifierTrigger = .singlePress
            }
        }
    }
}
