import IOKit
import IOKit.hid
import Foundation

/// How to draw the glyph inside an indicator badge: either an SF Symbol or a
/// literal piece of text (e.g. the "fn" key label).
enum BadgeGlyph: Equatable {
    case symbol(String)
    case text(String)
}

enum FKeyMode: String, CaseIterable, Identifiable {
    case mediaKeys
    case functionKeys

    var id: String { rawValue }

    var ioKitValue: Int {
        switch self {
        case .mediaKeys:
            return 0
        case .functionKeys:
            return 1
        }
    }

    var isFunctionKeysEnabled: Bool {
        self == .functionKeys
    }

    /// Glyph shown in the indicator badge for this mode.
    var badgeGlyph: BadgeGlyph {
        switch self {
        case .functionKeys:
            return .text("fn")
        case .mediaKeys:
            return .symbol("sun.max.fill")
        }
    }

    /// Short localized label for this mode (e.g. "Function Keys" / "Media Keys").
    var displayName: String {
        switch self {
        case .functionKeys:
            return "Function Keys".i18n()
        case .mediaKeys:
            return "Media Keys".i18n()
        }
    }

    init(isFunctionKeysEnabled: Bool) {
        self = isFunctionKeysEnabled ? .functionKeys : .mediaKeys
    }

    init?(ioKitValue: Int) {
        switch ioKitValue {
        case 0:
            self = .mediaKeys
        case 1:
            self = .functionKeys
        default:
            return nil
        }
    }

    static func defaultIsFunctionKeysEnabled() -> Bool {
        switch FKeyManager.getCurrentFKeyMode() {
        case let .success(mode):
            return mode.isFunctionKeysEnabled
        case .failure:
            return false
        }
    }
}

enum FKeyManager {
    typealias FKeyManagerResult = Result<FKeyMode, Error>

    enum FKeyManagerError: LocalizedError {
        case cannotCreateMasterPort
        case cannotOpenService
        case cannotSetParameter
        case cannotGetParameter

        case otherError

        var errorDescription: String? {
            switch self {
            case .cannotCreateMasterPort:
                return "Master port creation failed (E1)"
            case .cannotOpenService:
                return "Service opening failed (E2)"
            case .cannotSetParameter:
                return "Parameter set not possible (E3)"
            case .cannotGetParameter:
                return "Parameter read not possible (E4)"
            default:
                return "Unknown error (E99)"
            }
        }
    }

    static func setCurrentFKeyMode(_ mode: FKeyMode) throws {
        let connect = try FKeyManager.getServiceConnect()
        defer { IOServiceClose(connect) }
        let value = mode.ioKitValue as CFNumber

        guard IOHIDSetCFTypeParameter(connect, kIOHIDFKeyModeKey as CFString, value) == KERN_SUCCESS else {
            throw FKeyManagerError.cannotSetParameter
        }
    }

    static func getCurrentFKeyMode() -> FKeyManagerResult {
        FKeyManagerResult {
            let registry = try self.getIORegistry()
            defer { IOObjectRelease(registry) }

            guard let entry = IORegistryEntryCreateCFProperty(
                registry,
                "HIDParameters" as CFString,
                kCFAllocatorDefault,
                0
            ) else {
                throw FKeyManagerError.cannotGetParameter
            }

            guard let dict = entry.takeRetainedValue() as? NSDictionary,
                  let mode = dict.value(forKey: "HIDFKeyMode") as? Int,
                  let currentMode = FKeyMode(ioKitValue: mode)
            else {
                throw FKeyManagerError.cannotGetParameter
            }

            return currentMode
        }
    }

    private static func getIORegistry() throws -> io_registry_entry_t {
        let masterPort: mach_port_t
        if #available(macOS 12.0, *) {
            masterPort = kIOMainPortDefault
        } else {
            var port: mach_port_t = .zero
            guard IOMasterPort(bootstrap_port, &port) == KERN_SUCCESS else {
                throw FKeyManagerError.cannotCreateMasterPort
            }
            masterPort = port
        }

        defer {
            if masterPort != MACH_PORT_NULL {
                mach_port_deallocate(mach_task_self_, masterPort)
            }
        }

        let registry = IORegistryEntryFromPath(masterPort, "IOService:/IOResources/IOHIDSystem")
        guard registry != IO_OBJECT_NULL else {
            throw FKeyManagerError.cannotOpenService
        }
        return registry
    }

    private static func getIOHandle() throws -> io_service_t {
        try self.getIORegistry() as io_service_t
    }

    private static func getServiceConnect() throws -> io_connect_t {
        var service: io_connect_t = .zero
        let handle = try self.getIOHandle()
        defer { IOObjectRelease(handle) }

        guard IOServiceOpen(handle, mach_task_self_, UInt32(kIOHIDParamConnectType), &service) == KERN_SUCCESS else {
            throw FKeyManagerError.cannotOpenService
        }

        return service
    }
}
