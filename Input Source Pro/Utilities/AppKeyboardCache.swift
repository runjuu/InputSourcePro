import AppKit
import Foundation
import os

@MainActor
class AppKeyboardCache {
    private var cache = [String: (kind: AppKind, keyboardId: String)]()

    let logger = ISPLogger(category: String(describing: AppKeyboardCache.self))

    func remove(_ kind: AppKind) {
        if let id = kind.getId(), cache[id] != nil {
            logger.debug { "Remove #\(id)" }
            cache[id] = nil
        }
    }

    func save(_ kind: AppKind, keyboard: InputSource?) {
        guard let id = kind.getId() else { return }

        if let keyboardId = keyboard?.persistentIdentifier {
            logger.debug { "Save \(id)#\(keyboardId)" }
            cache[id] = (kind, keyboardId)
        }
    }

    func retrieve(_ kind: AppKind) -> InputSource? {
        guard let id = kind.getId(),
              let keyboardId = cache[id]?.keyboardId
        else { return nil }

        logger.debug { "Retrieve \(id)#\(keyboardId)" }

        return InputSource.resolvePersistedIdentifier(keyboardId)
    }

    func clear() {
        logger.debug { "Clear All" }
        cache.removeAll()
    }

    func removeAll(where shouldRemove: (AppKind) -> Bool) {
        cache = cache.filter { !shouldRemove($0.value.kind) }
    }

    func remove(byBundleId bundleId: String) {
        for key in cache.keys {
            if key == bundleId || key.starts(with: "\(bundleId)_") {
                logger.debug { "Remove \(bundleId)#\(key)" }
                cache[key] = nil
            }
        }
    }
}
