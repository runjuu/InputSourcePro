import Foundation

@propertyWrapper
final class CodableUserDefault<T: Codable> {
    var wrappedValue: T? {
        get {
            guard let data = userDefaults.data(forKey: key) else { return nil }
            if let cached = cacheLock.withLock({ cache }), cached.data == data {
                return cached.value
            }

            let value = try? JSONDecoder().decode(T.self, from: data)
            cacheLock.withLock { cache = (data, value) }
            return value
        }

        set {
            do {
                let data = try JSONEncoder().encode(newValue)
                userDefaults.setValue(data, forKey: key)
            } catch {
                print("Unable to Encode (\(error))")
            }
        }
    }

    private let key: String
    private let userDefaults: UserDefaults
    private let cacheLock = NSLock()
    private var cache: (data: Data, value: T?)?

    init(wrappedValue defaultValue: T, _ key: String, userDefaults: UserDefaults = .standard) {
        self.key = key
        self.userDefaults = userDefaults

        do {
            try userDefaults.register(defaults: [key: JSONEncoder().encode(defaultValue)])
        } catch {
            print("Unable to register (\(error))")
        }
    }
}
