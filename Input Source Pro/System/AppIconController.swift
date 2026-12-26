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

    private static let receiptKey = "appliedFinderIconGenerations"
    var bundleURL = Bundle.main.bundleURL
    var defaults = UserDefaults.standard
    var setDockIcon: (NSImage) -> Void = { NSApp.applicationIconImage = $0 }
    var setFinderIcon: (NSImage?, String) -> Bool = { NSWorkspace.shared.setIcon($0, forFile: $1, options: []) }

    func restore(_ choice: AppIconChoice) -> Issue? {
        guard choice == .liquidGlass || installedIcons[bundleURL.path] != nil else { return nil }
        return apply(choice)
    }

    func apply(_ choice: AppIconChoice) -> Issue? {
        guard let image = choice.image else { return .updateFailed }
        defer { setDockIcon(image) }

        let path = bundleURL.path
        var installed = installedIcons
        if choice == .original && installed.isEmpty { return nil }

        do {
            var installedPath = path
            if let generation = try finderIconGeneration() {
                guard let owner = installed.first(where: { $0.value == generation })?.key else {
                    return .customFinderIcon
                }
                guard choice == .original else { return nil }
                installedPath = owner
            }

            switch choice {
            case .original:
                guard installed[installedPath] != nil else { return nil }
                // Finder can remove the icon file before it clears the bundle's custom icon flag.
                guard setFinderIcon(nil, path), try finderIconGeneration() == nil else {
                    return .updateFailed
                }
                installed[installedPath] = nil
            case .liquidGlass:
                _ = try generationIdentifier(for: bundleURL)
                guard setFinderIcon(image, path), let generation = try finderIconGeneration() else {
                    return .updateFailed
                }
                installed[path] = generation
            }
            defaults.set(installed, forKey: Self.receiptKey)
            return nil
        } catch {
            return .updateFailed
        }
    }

    private var installedIcons: [String: String] {
        defaults.dictionary(forKey: Self.receiptKey) as? [String: String] ?? [:]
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
