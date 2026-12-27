import AppKit
import CoreData
import Foundation
import os

@MainActor
class AppKeyboardCache {
    struct Key: Hashable {
        enum Rule: Hashable {
            case terminal(UUID, program: String)
            case browser(NSManagedObjectID)
        }

        let id: String
        let bundleId: String
        let rule: Rule?

        @MainActor
        init?(_ kind: AppKind) {
            guard let id = kind.getId(), let bundleId = kind.getApp().bundleId() else { return nil }
            self.id = id
            self.bundleId = bundleId
            if let rule = kind.getTerminalInfo()?.rule {
                self.rule = .terminal(rule.id, program: rule.normalizedProgram)
            } else if let rule = kind.getBrowserInfo()?.rule {
                self.rule = .browser(rule.objectID)
            } else {
                rule = nil
            }
        }
    }

    private var cache = [Key: String]()

    let logger = ISPLogger(category: String(describing: AppKeyboardCache.self))

    func remove(_ kind: AppKind) {
        if let key = Key(kind), cache.removeValue(forKey: key) != nil {
            logger.debug { "Remove #\(key.id)" }
        }
    }

    func save(_ kind: AppKind, keyboard: InputSource?) {
        guard let key = Key(kind) else { return }

        if let keyboardId = keyboard?.persistentIdentifier {
            logger.debug { "Save \(key.id)#\(keyboardId)" }
            cache[key] = keyboardId
        }
    }

    func retrieve(_ kind: AppKind) -> InputSource? {
        guard let key = Key(kind),
              let keyboardId = cache[key]
        else { return nil }

        logger.debug { "Retrieve \(key.id)#\(keyboardId)" }

        return InputSource.resolvePersistedIdentifier(keyboardId)
    }

    func clear(keeping shouldKeep: (Key) -> Bool = { _ in false }) {
        cache = cache.filter { shouldKeep($0.key) }
    }

    func remove(byBundleId bundleId: String) {
        clear { $0.bundleId != bundleId }
    }
}
