import AppKit
import Carbon
import Combine
import XCTest
@testable import Input_Source_Pro

@MainActor
final class ShortcutTriggerManagerTests: XCTestCase {
    func testModifierShortcutFollowsPermissionChangesAndEditsWhileRevoked() throws {
        let permissions = PermissionsVM()
        permissions.isAccessibilityEnabled = true
        permissions.isInputMonitoringEnabled = true
        let manager = ShortcutTriggerManager(preferencesVM: PreferencesVM(permissionsVM: permissions))
        var triggered: [SingleModifierKey] = []

        func bind(_ key: SingleModifierKey) {
            manager.updateBindings([
                ShortcutBinding(
                    id: "modifier",
                    mode: .singleModifier,
                    modifierCombo: ModifierCombo(keys: [key]),
                    singleModifierTrigger: .singlePress,
                    onTrigger: { triggered.append(key) }
                ),
            ])
        }

        func tap(_ key: SingleModifierKey, at time: TimeInterval) throws {
            for (offset, flags) in [(0.0, key.modifierFlag), (0.1, NSEvent.ModifierFlags())] {
                let event = try XCTUnwrap(NSEvent.keyEvent(
                    with: .flagsChanged, location: .zero, modifierFlags: flags,
                    timestamp: time + offset, windowNumber: 0, context: nil,
                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.keyCode
                ))
                NSApp.sendEvent(event)
            }
        }

        defer { manager.updateBindings([]) }
        bind(.leftShift)
        try tap(.leftShift, at: 1)
        XCTAssertEqual(triggered, [.leftShift])
        permissions.isAccessibilityEnabled = false
        try tap(.leftShift, at: 2)
        XCTAssertEqual(triggered, [.leftShift])
        bind(.leftOption)
        permissions.isAccessibilityEnabled = true
        try tap(.leftOption, at: 3)
        XCTAssertEqual(triggered, [.leftShift, .leftOption])
        permissions.isInputMonitoringEnabled = false
        try tap(.leftOption, at: 4)
        XCTAssertEqual(triggered, [.leftShift, .leftOption])
        permissions.isInputMonitoringEnabled = true
        try tap(.leftOption, at: 5)
        XCTAssertEqual(triggered, [.leftShift, .leftOption, .leftOption])
    }

    func testShortcutsRefreshOnceAfterEnabledInputSourcesChange() async {
        let notificationCenter = NotificationCenter()
        let manual = PassthroughSubject<Void, Never>()
        let refreshed = expectation(description: "Shortcuts refreshed")
        var count = 0
        let subscription = IndicatorVM.shortcutRefreshes(manual: manual, notificationCenter: notificationCenter)
            .sink {
                count += 1
                if count == 2 { refreshed.fulfill() }
            }
        defer { subscription.cancel() }

        manual.send(())
        XCTAssertEqual(count, 1)

        for _ in 0..<3 {
            notificationCenter.post(
                name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil
            )
        }
        XCTAssertEqual(count, 1)
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(count, 2)
    }

    func testManagerCanBeReleased() {
        let preferencesVM = PreferencesVM(permissionsVM: PermissionsVM())
        var manager: ShortcutTriggerManager? = ShortcutTriggerManager(preferencesVM: preferencesVM)
        manager?.updateBindings([
            ShortcutBinding(
                id: "command-shift",
                mode: .singleModifier,
                modifierCombo: ModifierCombo(keys: [.leftShift, .leftCommand]),
                singleModifierTrigger: .singlePress,
                onTrigger: {}
            ),
        ])
        weak var releasedManager = manager

        manager = nil

        XCTAssertNil(releasedManager)
    }
}
