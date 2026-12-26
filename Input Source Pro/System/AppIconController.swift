import AppKit

enum AppIconChoice: String, CaseIterable, Codable {
    case original
    case liquidGlass

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .original
    }

    @MainActor
    var image: NSImage? {
        NSImage(named: self == .original ? "AppIcon" : "Input Source Pro")
    }
}

@MainActor
struct AppIconController {
    enum Issue {
        case customFinderIcon
        case updateFailed
    }

    private static let receiptKey = "appliedFinderIconGeneration"
    var bundleURL = Bundle.main.bundleURL
    var defaults = UserDefaults.standard
    var setDockIcon: (NSImage) -> Void = { NSApp.applicationIconImage = $0 }
    var setFinderIcon: (NSImage?, String) -> Bool = { NSWorkspace.shared.setIcon($0, forFile: $1, options: []) }

    func apply(_ choice: AppIconChoice) -> Issue? {
        guard let image = choice.image else { return .updateFailed }
        defer { setDockIcon(image) }

        let installed = defaults.string(forKey: Self.receiptKey)
        if choice == .original && installed == nil { return nil }

        do {
            if let generation = try finderIconGeneration() {
                guard generation == installed else { return .customFinderIcon }
                guard choice == .original else { return nil }
                guard setFinderIcon(nil, bundleURL.path), try finderIconGeneration() == nil else {
                    return .updateFailed
                }
            } else if choice == .liquidGlass {
                _ = try generationIdentifier(for: bundleURL)
                guard setFinderIcon(image, bundleURL.path), let generation = try finderIconGeneration() else {
                    return .updateFailed
                }
                defaults.set(generation, forKey: Self.receiptKey)
                return nil
            }
            defaults.removeObject(forKey: Self.receiptKey)
            return nil
        } catch {
            return .updateFailed
        }
    }

    private func finderIconGeneration() throws -> String? {
        // Finder stores a bundle's custom icon in the resource fork of Icon followed by a carriage return.
        do {
            return try generationIdentifier(for: bundleURL.appendingPathComponent("Icon\r"))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func generationIdentifier(for url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.volumeUUIDStringKey, .generationIdentifierKey])
        guard let volume = values.volumeUUIDString, let generation = values.generationIdentifier as? Data else {
            throw CocoaError(.fileReadUnknown)
        }
        return volume + ":" + generation.base64EncodedString()
    }
}
