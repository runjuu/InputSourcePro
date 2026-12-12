import XCTest
@testable import Input_Source_Pro

final class CodableUserDefaultTests: XCTestCase {
    func testReadsAReplacedOrRemovedDefaultsDomainImmediately() throws {
        let suite = "CodableUserDefaultTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = CodableUserDefault(wrappedValue: "default", "name", userDefaults: defaults)
        preference.wrappedValue = "before"
        XCTAssertEqual(preference.wrappedValue, "before")

        defaults.setPersistentDomain(["name": try JSONEncoder().encode("after")], forName: suite)
        XCTAssertEqual(preference.wrappedValue, "after")
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(preference.wrappedValue, "default")
    }

    func testExplicitNilSurvivesRecreationAndTracksExternalChanges() throws {
        let suite = "CodableUserDefaultTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "testValue"
        let original = CodableUserDefault(wrappedValue: "default", key, userDefaults: defaults)
        XCTAssertEqual(original.wrappedValue, "default")

        original.wrappedValue = nil
        XCTAssertNil(original.wrappedValue)
        let restored = CodableUserDefault(wrappedValue: "default", key, userDefaults: defaults)
        XCTAssertNil(restored.wrappedValue)

        original.wrappedValue = "changed"
        XCTAssertEqual(restored.wrappedValue, "changed")
        original.wrappedValue = nil
        XCTAssertNil(restored.wrappedValue)
        defaults.removeObject(forKey: key)
        XCTAssertEqual(restored.wrappedValue, "default")
    }
}
