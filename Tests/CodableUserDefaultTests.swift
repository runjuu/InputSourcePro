import XCTest
@testable import Input_Source_Pro

final class CodableUserDefaultTests: XCTestCase {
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
