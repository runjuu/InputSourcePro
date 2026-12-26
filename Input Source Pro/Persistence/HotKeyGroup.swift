import Cocoa

extension HotKeyGroup {
    static let persistedIdentifierSeparator = "∆"

    var persistedInputSourceIdentifiers: [String] {
        return inputSourceIds?
            .components(separatedBy: Self.persistedIdentifierSeparator)
            .filter { !$0.isEmpty } ?? []
    }

    func updatePersistedInputSourceIdentifiers(_ identifiers: [String]) {
        inputSourceIds = identifiers.joined(separator: Self.persistedIdentifierSeparator)
    }

    func inputSourceIdentifiers(
        selecting selection: [String],
        resolve: (String) -> String?
    ) -> [String] {
        let selected = Set(selection)
        var additions = selected
        let retained = persistedInputSourceIdentifiers.filter { stored in
            let current = selected.contains(stored) ? stored : resolve(stored)
            guard let current else { return true }
            additions.remove(current)
            return selected.contains(current)
        }
        return retained + selection.filter { additions.remove($0) != nil }
    }

    @MainActor
    var inputSources: [InputSource] {
        get {
            return InputSource.resolvePersistedIdentifiers(persistedInputSourceIdentifiers)
        }
        set {
            updatePersistedInputSourceIdentifiers(newValue.map { $0.persistentIdentifier })
        }
    }
}
