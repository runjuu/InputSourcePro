import AppKit
import Carbon
import Combine
import IOKit
import os

@MainActor
class PunctuationService: ObservableObject {
    private let logger = ISPLogger(category: String(describing: PunctuationService.self))
    
    private var tap: PunctuationTap?
    private var selectionSubscription: AnyCancellable?
    private var layoutRevision: UInt = 0
    private var isEnabled: Bool { tap != nil }
    private weak var preferencesVM: PreferencesVM?
    private let tapSystem: PunctuationTap.System
    private let directActivationInProgress: @MainActor () -> Bool
    private let readCJKVRSource: @MainActor () -> String?
    private var layout: (source: String, keys: PunctuationTap.Keys)?
    
    init(
        preferencesVM: PreferencesVM,
        tapSystem: PunctuationTap.System = .live,
        directActivationInProgress: @escaping @MainActor () -> Bool = { InputSourceSwitcher.isDirectActivationInProgress },
        readCJKVRSource: @escaping @MainActor () -> String? = {
            let source = InputSource.getCurrentInputSource()
            return source.isCJKVR ? source.persistentIdentifier : nil
        }
    ) {
        self.preferencesVM = preferencesVM
        self.tapSystem = tapSystem
        self.directActivationInProgress = directActivationInProgress
        self.readCJKVRSource = readCJKVRSource
    }

    deinit {
        // Ensure cleanup happens regardless of disable() being called
        tap?.stop()
    }

    /// Text Input Sources calls belong on the main thread, so the tap thread only sees this copy.
    func refreshInputSource() {
        guard let tap else { return }
        layoutRevision &+= 1
        let revision = layoutRevision
        // A synchronous read can spend the remaining activation deadline. While
        // waiting for a direct selection, let keys through without asking TIS.
        let started = tapSystem.now()
        let source = directActivationInProgress() ? nil : readCJKVRSource()
        guard revision == layoutRevision else { return }
        guard let source else {
            layout = nil
            tap.setLayout(nil)
            return
        }
        // Only translate the mapped keys on a layout change. Neither TIS nor
        // AppKit may be consulted by the event tap while the main thread is busy.
        if layout?.source != source {
            layout = nil
            tap.setLayout(nil)
            let keys = tapSystem.readKeys()
            // AppKit may have translated keys for a newly selected source
            // before its notification reaches the main run loop.
            guard revision == layoutRevision, !directActivationInProgress(),
                  readCJKVRSource() == source, revision == layoutRevision else { return }
            layout = (source, keys)
        }
        tap.setLayout(layout?.keys, validUntil: started + PunctuationTap.sourceLifetime)
    }

    struct Decision {
        let app: NSRunningApplication
        let isOn: Bool
        let awaitingPage: Bool
    }

    func apply(_ decision: Decision) {
        let pid = decision.app.processIdentifier
        if decision.isOn {
            enable(for: pid)
        } else if decision.awaitingPage, let tap, tap.pid == pid {
            // Keep this process's tap alive across same-page focus changes.
            tap.setAwaitingPage(true)
        } else {
            disable()
        }
    }

    func enable(for pid: pid_t) {
        guard pid > 0 else {
            disable()
            return
        }
        if let tap, tap.pid == pid {
            tap.setAwaitingPage(false)
            return
        }
        
        let hasPermission = PermissionsVM.checkInputMonitoring(prompt: false)
        
        if !hasPermission {
            logger.debug { "Input Monitoring permission check failed, attempting fallback activation" }
            // Try to enable anyway - permission check might be unreliable
            // If it fails, startMonitoring() will handle it gracefully
        } else {
            logger.debug { "Input Monitoring permission verified" }
        }
        
        logger.debug { "Enabling English punctuation service for app-aware switching" }
        let success = startMonitoring(pid: pid)
        
        if success {
            logger.debug { "English punctuation service started successfully" }
        } else {
            logger.debug { "Failed to start English punctuation service - Input Monitoring permission required" }
            // Service will remain disabled until next enable() call or permission state change
        }
    }
    
    func disable() {
        guard isEnabled else { return }
        
        logger.debug { "Disabling English punctuation service" }
        stopMonitoring()
    }
    
    @discardableResult
    private func startMonitoring(pid: pid_t) -> Bool {
        stopMonitoring()
        
        // Skip unreliable preflight checks - directly attempt event tap creation
        // We've already verified permissions through IOHIDCheckAccess
        logger.debug { "Starting event tap creation (skipping preflight checks)" }
        
        // Try different event tap configurations for better compatibility
        // IMPORTANT: We must NOT use `.listenOnly` here because we need to
        // modify/replace key events. `.listenOnly` ignores returned events.
        let configurations: [(place: CGEventTapPlacement, description: String)] = [
            (.headInsertEventTap, "Default + Head insertion"),
            (.tailAppendEventTap, "Default + Tail insertion")
        ]
        
        for config in configurations {
            logger.debug { "Attempting event tap creation - \(config.description)" }
            
            if let tap = PunctuationTap(pid: pid, place: config.place, system: tapSystem) {
                self.tap = tap
                // Layout changes made outside ISP notify the main run loop.
                // Renew the snapshot while the tap is active, leaving one
                // tick of slack without extending the old 500 ms cache limit.
                selectionSubscription = InputSourceSwitcher.layoutUpdates
                    .merge(with: Timer.interval(seconds: PunctuationTap.sourceLifetime / 2).map { _ in .refresh })
                    .sink { [weak self] update in
                        guard let self else { return }
                        switch update {
                        case .invalidate:
                            self.layoutRevision &+= 1
                            self.layout = nil
                            self.tap?.setLayout(nil)
                        case .refresh:
                            self.refreshInputSource()
                        }
                    }
                // Subscribe before the first TIS read so a change during startup
                // invalidates that sample just like any later refresh.
                refreshInputSource()

                logger.debug { "✅ Event tap created successfully using \(config.description)" }
                return true
            } else {
                logger.debug { "❌ Failed: \(config.description) - trying next configuration" }
            }
        }
        
        // If all configurations failed, provide detailed diagnostic info
        logger.debug { "❌ All event tap configurations failed. Diagnostic info:" }
        #if DEBUG
        checkServiceStatus()
        #endif
        
        return false
    }
    
    private func stopMonitoring() {
        guard let tap = tap else { return }
        selectionSubscription = nil
        layoutRevision &+= 1
        layout = nil
        tap.stop()
        self.tap = nil
        logger.debug { "Requested punctuation tap shutdown" }
    }

    func shouldEnableForApp(_ app: NSRunningApplication) -> Bool {
        preferencesVM?.getActiveAppCustomization(app: app)?.shouldForceEnglishPunctuation == true
    }

    func shouldEnable(for target: (app: NSRunningApplication, context: AppKind?)) -> Bool {
        if let context = target.context { return shouldEnable(for: context) }
        return shouldEnableForApp(target.app)
    }

    func shouldEnable(for appKind: AppKind) -> Bool {
        guard preferencesVM != nil else { return false }

        return appKind.getBrowserInfo()?.rule?.forceEnglishPunctuation == true
            || appKind.getTerminalInfo()?.rule?.forceEnglishPunctuation == true
            || shouldEnableForApp(appKind.getApp())
    }

    /// Check current service status and log detailed information for debugging
    func checkServiceStatus() {
        guard !directActivationInProgress() else { return }
        let permissionViaIOHID = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        let permissionViaCGEvent = PermissionsVM.checkInputMonitoring(prompt: false)
        let accessibilityEnabled = PermissionsVM.checkAccessibility(prompt: false)
        let currentInputSource = InputSource.getCurrentInputSource()

        logger.debug { """
            🔍 English Punctuation Service Diagnostic:
            - Service Enabled: \(isEnabled)
            - Event Tap Active: \(tap != nil)
            - IOHIDCheckAccess (Input Monitoring): \(permissionViaIOHID ? "✅ Granted" : "❌ Denied")
            - CGEvent Permission Check: \(permissionViaCGEvent ? "✅ Passed" : "❌ Failed")
            - Accessibility Permission: \(accessibilityEnabled ? "✅ Granted" : "❌ Denied")
            - Current Input Source: \(currentInputSource.name) (CJKV: \(currentInputSource.isCJKVR))
            - Monitored Keys: \(PunctuationTap.cjkvToEnglishPunctuationMap.map { "\($0.key)→'\($0.value.normal ?? "pass")'/'\($0.value.shifted ?? "pass")'" }.joined(separator: ", "))
            """ }
    }
}

/// Owns an event tap and the thread serving it, so a busy main thread cannot hold up typing.
/// The thread retains this object until its run loop ends, so a callback never outlives it.
final class PunctuationTap: @unchecked Sendable {
    /// The window server calls, replaceable so tests never tap real keys.
    struct System {
        var create: (pid_t, CGEventTapPlacement, @escaping CGEventTapCallBack, UnsafeMutableRawPointer) -> CFMachPort?
        var setEnabled: (CFMachPort, Bool) -> Void
        var now: () -> TimeInterval = { CACurrentMediaTime() }
        var readKeys: @MainActor () -> Keys = { PunctuationTap.currentKeys() }

        static let live = System(
            create: { pid, place, callback, refcon in
                // WindowServer routes only this app's events, even if the main thread
                // hasn't processed a change of focus yet.
                CGEvent.tapCreateForPid(
                    pid: pid,
                    place: place,
                    options: .defaultTap,
                    eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                    callback: callback,
                    userInfo: refcon
                )
            },
            setEnabled: { CGEvent.tapEnable(tap: $0, enable: $1) }
        )
    }

    static let cjkvToEnglishPunctuationMap: [UInt16: (normal: String?, shifted: String?)] = [
        UInt16(kVK_ANSI_Grave): ("`", "~"),
        UInt16(kVK_ANSI_4): (nil, "$"),
        UInt16(kVK_ANSI_6): (nil, "^"),
        UInt16(kVK_ANSI_Minus): ("-", "_"),
        UInt16(kVK_ANSI_Comma): (",", "<"),
        UInt16(kVK_ANSI_Period): (".", ">"),
        UInt16(kVK_ANSI_Semicolon): (";", ":"),
        UInt16(kVK_ANSI_Quote): ("'", "\""),
        UInt16(kVK_ANSI_Backslash): ("\\", "|"),
        UInt16(kVK_ANSI_LeftBracket): ("[", "{"),
        UInt16(kVK_ANSI_RightBracket): ("]", "}")
    ]

    typealias Keys = [UInt16: (normal: String?, shifted: String?)]

    @MainActor
    private static func currentKeys() -> Keys {
        var keys = Keys()
        for code in cjkvToEnglishPunctuationMap.keys {
            guard let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code
            ) else { continue }
            keys[code] = (key.characters(byApplyingModifiers: []), key.characters(byApplyingModifiers: .shift))
        }
        return keys
    }

    let pid: pid_t
    private let system: System
    private let lock = NSLock()
    private var isStopped = false
    private var awaitingPage = false
    private var sample: (keys: Keys, validUntil: TimeInterval)?
    // Written only during `init`, before the first callback can run.
    private var port: CFMachPort!
    private var runLoop: CFRunLoop!

    init?(pid: pid_t, place: CGEventTapPlacement, system: System) {
        self.pid = pid
        self.system = system

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon = refcon else {
                return Unmanaged.passUnretained(event)
            }

            let tap = Unmanaged<PunctuationTap>.fromOpaque(refcon).takeUnretainedValue()
            // A plain CFRunLoop thread has no autorelease pool of its own.
            return autoreleasepool { tap.handleKeyEvent(type: type, event: event) }
        }
        guard let port = system.create(pid, place, callback, Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        self.port = port

        let started = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0), .commonModes)
            self.system.setEnabled(port, true)
            started.signal()
            CFRunLoopRun()
            // Serialize the final disable with any in-flight timeout recovery.
            self.system.setEnabled(port, false)
            CFMachPortInvalidate(port)
        }
        thread.name = "Input Source Pro punctuation tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        started.wait()
    }

    func setAwaitingPage(_ value: Bool) {
        lock.withLock { awaitingPage = value }
    }

    static let sourceLifetime: TimeInterval = 0.5

    func setLayout(_ keys: Keys?, validUntil: TimeInterval = 0) {
        lock.withLock { sample = keys.map { ($0, validUntil) } }
    }

    // A switch outside ISP can precede the main run loop's TIS notification.
    // Preserve a conflicting character even when the previous sample is recent.
    private func matchesLayout(_ event: CGEvent, keyCode: UInt16) -> Bool {
        let now = system.now()
        guard let keys = lock.withLock({
            !isStopped && !awaitingPage && now < (sample?.validUntil ?? 0) ? sample?.keys : nil
        }) else { return false }
        guard let key = keys[keyCode],
              let expected = event.flags.contains(.maskShift) ? key.shifted : key.normal
        else { return true }

        var units = [UniChar](repeating: 0, count: 4)
        var count = 0
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &count, unicodeString: &units)
        guard count > 0 else { return true }
        let actual = String(decoding: units.prefix(count), as: UTF16.self)
        return actual == expected || (event.flags.contains(.maskAlphaShift) && actual.lowercased() == expected.lowercased())
    }

    /// Keys pass through unchanged from here on; the thread then invalidates the port and exits.
    func stop() {
        lock.withLock { isStopped = true }
        // Queued as a block because CFRunLoopStop is lost if the loop has not started running yet.
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
        CFRunLoopWakeUp(runLoop)
    }

    private func handleKeyEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent> {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if lock.withLock({ !isStopped }) {
                system.setEnabled(port, true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }
        
        let rawKeyCode = event.getIntegerValueField(.keyboardEventKeycode)
        
        // Check if this is a punctuation key we want to intercept
        guard let keyCode = UInt16(exactly: rawKeyCode),
              let mapping = Self.cjkvToEnglishPunctuationMap[keyCode]
        else {
            // Not a punctuation key we're interested in
            return Unmanaged.passUnretained(event)
        }
        
        guard shouldReplacePunctuation(for: event.flags) else {
            // Preserve shortcuts and system key combinations that use punctuation keys.
            return Unmanaged.passUnretained(event)
        }

        guard let englishReplacement = event.flags.contains(.maskShift) ? mapping.shifted : mapping.normal else {
            return Unmanaged.passUnretained(event)
        }
        
        guard matchesLayout(event, keyCode: keyCode) else {
            return Unmanaged.passUnretained(event)
        }

        // Create a new event with English replacement
        if let newEvent = createEnglishPunctuationEvent(originalEvent: event, keyCode: keyCode, replacement: englishReplacement) {
            return Unmanaged.passRetained(newEvent)
        } else {
            return Unmanaged.passUnretained(event)
        }
    }
    
    private func createEnglishPunctuationEvent(originalEvent: CGEvent, keyCode: CGKeyCode, replacement: String) -> CGEvent? {
        // Use the original keyCode but with English character replacement
        let originalKeyCode = keyCode
        
        // Create a new keyboard event using the original key code with privateState to avoid modifier pollution
        guard let source = CGEventSource(stateID: .privateState),
              let newEvent = CGEvent(keyboardEventSource: source, virtualKey: originalKeyCode, keyDown: true)
        else { return nil }
        
        // Set the Unicode string for the replacement character
        let unicodeString = Array(replacement.utf16)
        newEvent.keyboardSetUnicodeString(stringLength: unicodeString.count, unicodeString: unicodeString)
        
        // Copy relevant properties from the original event (but not flags to avoid modifier conflicts)
        newEvent.timestamp = originalEvent.timestamp
        
        // Explicitly set flags to none to ensure clean character input
        newEvent.flags = []
        
        return newEvent
    }
    
    private func shouldReplacePunctuation(for flags: CGEventFlags) -> Bool {
        let shortcutModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]
        return flags.intersection(shortcutModifiers).isEmpty
    }
}
