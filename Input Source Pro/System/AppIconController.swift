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

    var bundleURL = Bundle.main.bundleURL
    var defaults = UserDefaults.standard
    var setDockIcon: (NSImage) -> Void = { NSApp.applicationIconImage = $0 }
    var setFinderIcon: (NSImage?, String) -> Bool = { NSWorkspace.shared.setIcon($0, forFile: $1, options: []) }

    func restore(_ choice: AppIconChoice) -> Issue? {
        if choice == .original {
            guard let receiptKey, defaults.data(forKey: receiptKey) != nil else { return nil }
        }
        return apply(choice)
    }

    func apply(_ choice: AppIconChoice) -> Issue? {
        guard let image = choice.image else { return .updateFailed }
        defer { setDockIcon(image) }

        guard let receiptKey else { return .updateFailed }
        let installed = defaults.data(forKey: receiptKey)
        if choice == .original && installed == nil { return nil }

        do {
            if let current = try finderIconGeneration() {
                guard current == installed else { return .customFinderIcon }
                guard choice == .original else { return nil }
            }

            switch choice {
            case .original:
                // Finder can remove the icon file before it clears the bundle's custom icon flag.
                guard setFinderIcon(nil, bundleURL.path), try finderIconGeneration() == nil else {
                    return .updateFailed
                }
                defaults.removeObject(forKey: receiptKey)
            case .liquidGlass:
                guard setFinderIcon(image, bundleURL.path), let generation = try finderIconGeneration() else {
                    return .updateFailed
                }
                defaults.set(generation, forKey: receiptKey)
            }
            return nil
        } catch {
            return .updateFailed
        }
    }

    private var receiptKey: String? {
        guard let values = try? bundleURL.resourceValues(forKeys: [.volumeUUIDStringKey, .generationIdentifierKey]),
              let volume = values.volumeUUIDString, values.generationIdentifier is Data,
              let attributes = try? FileManager.default.attributesOfItem(atPath: bundleURL.path),
              let number = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return "appliedFinderIconGeneration.\(volume).\(number)"
    }

    private func finderIconGeneration() throws -> Data? {
        // Finder stores a bundle's custom icon in the resource fork of Icon followed by a carriage return.
        let file = bundleURL.appendingPathComponent("Icon\r")
        do {
            let values = try file.resourceValues(forKeys: [.generationIdentifierKey])
            guard let generation = values.generationIdentifier as? Data else { throw CocoaError(.fileReadUnknown) }
            return generation
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }
}
