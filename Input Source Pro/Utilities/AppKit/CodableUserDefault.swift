import Cocoa

@propertyWrapper
final class CodableUserDefault<T: Codable>: NSObject {
    var wrappedValue: T? {
        get {
            return cachedValue
        }

        set {
            do {
                let data = try JSONEncoder().encode(newValue)
                cachedValue = newValue
                userDefaults.setValue(data, forKey: key)
            } catch {
                print("Unable to Encode (\(error))")
            }
        }
    }

    private let key: String
    private let userDefaults: UserDefaults
    private var observerContext = 0
    private var cachedValue: T?
    private var isObserving = false

    init(wrappedValue defaultValue: T, _ key: String, userDefaults: UserDefaults = .standard) {
        self.key = key
        self.userDefaults = userDefaults

        super.init()

        do {
            try userDefaults.register(defaults: [key: JSONEncoder().encode(defaultValue)])
            // This fulfills requirement 4. Some implementations use NSUserDefaultsDidChangeNotification
            // but that is sent every time any value is updated in UserDefaults.
            userDefaults.addObserver(self, forKeyPath: key, options: .new, context: &observerContext)
            isObserving = true
        } catch {
            print("Unable to register (\(error))")
        }

        cachedValue = decodeFromDefaults() ?? defaultValue
    }

    private func decodeFromDefaults() -> T? {
        guard let data = userDefaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if context == &observerContext {
            cachedValue = decodeFromDefaults()
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    deinit {
        if isObserving {
            userDefaults.removeObserver(self, forKeyPath: key, context: &observerContext)
        }
    }
}
