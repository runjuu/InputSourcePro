import Carbon
import XCTest
@testable import Input_Source_Pro

@MainActor
final class PunctuationServiceTests: XCTestCase {
    func testBusyMainThreadDoesNotDelayPunctuation() throws {
        let fake = FakeTapSystem()
        let service = try makeService(fake) { true }
        service.enable()
        defer { service.disable() }

        // `send` blocks this, the main, thread until the key has been handled.
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()), "The key waited for the main thread")
        XCTAssertEqual(fake.handledOnMainThread, [false])
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [","])
    }

    func testKeysFollowTheInputSourceReadOnEnableAndRefresh() throws {
        let fake = FakeTapSystem()
        var isCJKVR = false
        let service = try makeService(fake) { isCJKVR }
        service.enable()
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))

        isCJKVR = true
        service.refreshInputSource()
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        service.disable()

        isCJKVR = false
        service.enable()
        defer { service.disable() }
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, [nil, ",", nil])
    }

    func testShiftAndShortcutsKeepTheirMeaning() throws {
        let fake = FakeTapSystem()
        let service = try makeService(fake) { true }
        service.enable()
        defer { service.disable() }

        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_4, flags: .maskShift)))
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(kVK_ANSI_4)))
        XCTAssertTrue(fake.send(.keyDown, try makeEvent(flags: .maskCommand)))
        XCTAssertEqual(fake.converted.map { $0.map(text) }, ["$", nil, nil])
    }

    func testSystemDisabledTapIsReenabled() throws {
        let fake = FakeTapSystem()
        let service = try makeService(fake) { true }
        service.enable()
        XCTAssertTrue(fake.send(.tapDisabledByTimeout, try makeEvent()))
        XCTAssertTrue(fake.send(.tapDisabledByUserInput, try makeEvent()))
        XCTAssertEqual(fake.enabledCalls, [true, true, true])

        service.disable()
        XCTAssertEqual(fake.enabledCalls, [true, true, true, false])
    }

    func testStoppingWhileTheTapIsBeingReenabledLeavesItDisabled() throws {
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            let fake = FakeTapSystem()
            waitForThreadsAfterTest(fake)
            let tap = try XCTUnwrap(PunctuationTap(place: .headInsertEventTap, isCJKVR: true, system: fake.system))
            fake.beforeEnabling = { tap.stop() }
            XCTAssertTrue(fake.send(type, try makeEvent()))
            XCTAssertEqual(fake.enabledCalls, [true, false, true, false])
        }
    }

    func testRepeatedEnableAndDisableEndsEveryThreadAndPort() throws {
        let cycles = 20
        let fake = FakeTapSystem()
        let service = try makeService(fake) { true }
        let exits = expectTapThreadExits(cycles)

        for cycle in 1 ... cycles {
            service.enable()
            service.enable()
            XCTAssertEqual(fake.ports.count, cycle, "Enabling twice must not create a second tap")
            // Every other cycle stops at once, possibly before the run loop is running.
            if cycle.isMultiple(of: 2) { XCTAssertTrue(fake.send(.keyDown, try makeEvent())) }
            service.disable()
            service.disable()
        }

        wait(for: [exits], timeout: 5)
        XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
    }

    func testReleasingAnEnabledServiceEndsItsThreadAndPort() throws {
        let fake = FakeTapSystem()
        let exits = expectTapThreadExits(1)
        var service: PunctuationService? = try makeService(fake) { true }
        service?.enable()
        XCTAssertTrue(fake.send(.keyDown, try makeEvent()))

        service = nil

        wait(for: [exits], timeout: 5)
        XCTAssertFalse(fake.ports.contains(where: CFMachPortIsValid))
    }

    private func makeService(_ fake: FakeTapSystem, isCJKVR: @escaping @MainActor () -> Bool) throws -> PunctuationService {
        waitForThreadsAfterTest(fake)
        return PunctuationService(
            preferencesVM: try ApplicationVMTerminalTests.inMemoryPreferencesVM(),
            tapSystem: fake.system,
            readIsCJKVR: isCJKVR
        )
    }

    /// A tap thread that outlives its test would be counted by the next one.
    private func waitForThreadsAfterTest(_ fake: FakeTapSystem) {
        addTeardownBlock { @MainActor in
            for _ in 0 ..< 500 where fake.ports.contains(where: CFMachPortIsValid) {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            // Invalidating the port is the last thing the thread does before it exits.
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func expectTapThreadExits(_ count: Int) -> XCTestExpectation {
        let exits = expectation(description: "Every tap thread exited")
        exits.expectedFulfillmentCount = count
        let observer = NotificationCenter.default.addObserver(forName: .NSThreadWillExit, object: nil, queue: nil) { _ in
            if Thread.current.name == "Input Source Pro punctuation tap" { exits.fulfill() }
        }
        addTeardownBlock { NotificationCenter.default.removeObserver(observer) }
        return exits
    }

    private func text(_ event: CGEvent) -> String {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &characters)
        return String(utf16CodeUnits: characters, count: length)
    }

    private func makeEvent(_ key: Int = kVK_ANSI_Comma, flags: CGEventFlags = []) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true))
        event.flags = flags
        return event
    }
}

/// Stands in for the window server: a plain mach port wakes the tap's run loop, which then
/// runs the tap callback the way a real event tap would. No event tap is created.
private final class FakeTapSystem: @unchecked Sendable {
    private let lock = NSLock()
    private let handled = DispatchSemaphore(value: 0)
    private var callback: CGEventTapCallBack?
    private var refcon: UnsafeMutableRawPointer?
    private var pending: (type: CGEventType, event: CGEvent)?
    /// Runs once, on the tap thread, right before the tap is enabled again.
    var beforeEnabling: (() -> Void)?
    private var state = (ports: [CFMachPort](), enabled: [Bool](), onMain: [Bool](), converted: [CGEvent?]())

    var ports: [CFMachPort] { lock.withLock { state.ports } }
    var enabledCalls: [Bool] { lock.withLock { state.enabled } }
    var handledOnMainThread: [Bool] { lock.withLock { state.onMain } }
    /// The replacement for each handled event, nil when it passed through unchanged.
    var converted: [CGEvent?] { lock.withLock { state.converted } }

    var system: PunctuationTap.System {
        .init(create: { [self] _, callback, refcon in
            var context = CFMachPortContext()
            context.info = Unmanaged.passUnretained(self).toOpaque()
            let port = CFMachPortCreate(nil, { _, _, _, info in
                Unmanaged<FakeTapSystem>.fromOpaque(info!).takeUnretainedValue().handle()
            }, &context, nil)!
            lock.withLock {
                self.callback = callback
                self.refcon = refcon
                state.ports.append(port)
            }
            return port
        }, setEnabled: { [self] _, enabled in
            if enabled, let hook = beforeEnabling {
                beforeEnabling = nil
                hook()
            }
            lock.withLock { state.enabled.append(enabled) }
        })
    }

    /// Blocks the calling thread. False when the event was not handled in time.
    func send(_ type: CGEventType, _ event: CGEvent) -> Bool {
        lock.withLock { pending = (type, event) }
        var message = mach_msg_header_t()
        message.msgh_bits = mach_msg_bits_t(MACH_MSG_TYPE_MAKE_SEND)
        message.msgh_size = mach_msg_size_t(MemoryLayout<mach_msg_header_t>.size)
        message.msgh_remote_port = CFMachPortGetPort(ports.last)
        guard mach_msg_send(&message) == KERN_SUCCESS else { return false }
        return handled.wait(timeout: .now() + 2) == .success
    }

    private func handle() {
        let (pending, callback, refcon) = lock.withLock { (self.pending, self.callback, self.refcon) }
        guard let pending, let callback else { return }
        let result = callback(OpaquePointer(bitPattern: 1)!, pending.type, pending.event, refcon)
        let isOriginal = result?.toOpaque() == Unmanaged.passUnretained(pending.event).toOpaque()
        let replacement = isOriginal ? nil : result?.takeRetainedValue()
        lock.withLock {
            state.onMain.append(Thread.isMainThread)
            state.converted.append(replacement)
        }
        handled.signal()
    }
}