import AppKit
import Combine
import XCTest
@testable import Input_Source_Pro

@MainActor
final class PunctuationRuleTests: XCTestCase {
    private let app = PassthroughSubject<NSRunningApplication, Never>()
    private let isEnhancedModeEnabled = CurrentValueSubject<Bool, Never>(true)
    private var hasRule = true

    func testTurningEnhancedModeOffStopsPunctuationInTheCurrentApp() {
        var states: [Bool] = []
        let subscription = observe { states.append($0) }
        defer { subscription.cancel() }

        app.send(.current)
        isEnhancedModeEnabled.send(false)
        isEnhancedModeEnabled.send(true)

        XCTAssertEqual(states, [true, false, true])
    }

    func testSwitchingToARuledAppWithoutEnhancedModeKeepsPunctuationOff() {
        var states: [Bool] = []
        isEnhancedModeEnabled.send(false)
        let subscription = observe { states.append($0) }
        defer { subscription.cancel() }

        app.send(.current)

        XCTAssertEqual(states, [false])
    }

    func testEnhancedModeAloneDoesNotForcePunctuation() {
        var states: [Bool] = []
        hasRule = false
        let subscription = observe { states.append($0) }
        defer { subscription.cancel() }

        app.send(.current)

        XCTAssertEqual(states, [false])
    }

    private func observe(_ receive: @escaping (Bool) -> Void) -> AnyCancellable {
        IndicatorVM.englishPunctuationPublisher(
            app: app.eraseToAnyPublisher(),
            isEnhancedModeEnabled: isEnhancedModeEnabled.eraseToAnyPublisher(),
            hasRule: { [unowned self] _ in hasRule }
        )
        .sink { receive($0.isOn) }
    }
}
