import AppKit
import Carbon
import Combine
import IOKit
import os

@MainActor
class PunctuationService: ObservableObject {
    private let logger = ISPLogger(category: String(describing: PunctuationService.self))
    
    private var tap: PunctuationTap?
    private var isEnabled: Bool { tap != nil }
    private weak var preferencesVM: PreferencesVM?
    private let tapSystem: PunctuationTap.System
    private let readIsCJKVR: @MainActor () -> Bool
    
    init(
        preferencesVM: PreferencesVM,
        tapSystem: PunctuationTap.System = .live,
        readIsCJKVR: @escaping @MainActor () -> Bool = { InputSource.getCurrentInputSource().isCJKVR }
    ) {
        self.preferencesVM = preferencesVM
        self.tapSystem = tapSystem
        self.readIsCJKVR = readIsCJKVR
    }

    deinit {
        // Ensure cleanup happens regardless of disable() being called
        tap?.stop()
    }

    /// Text Input Sources calls belong on the main thread, so the tap thread only sees this copy.
    func refreshInputSource() {
        tap?.setCJKVR(readIsCJKVR())
    }
    
    func enable() {
        guard !isEnabled else { return }
        
        let hasPermission = PermissionsVM.checkInputMonitoring(prompt: false)
        
        if !hasPermission {
            logger.debug { "Input Monitoring permission check failed, attempting fallback activation" }
            // Try to enable anyway - permission check might be unreliable
            // If it fails, startMonitoring() will handle it gracefully
        } else {
            logger.debug { "Input Monitoring permission verified" }
        }
        
        logger.debug { "Enabling English punctuation service for app-aware switching" }
        let success = startMonitoring()
        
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
    private func startMonitoring() -> Bool {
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
            
            if let tap = PunctuationTap(place: config.place, isCJKVR: readIsCJKVR(), system: tapSystem) {
                self.tap = tap
                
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
        tap.stop()
        self.tap = nil
        logger.debug { "Event tap disabled and invalidated" }
    }

    func shouldEnable(for appKind: AppKind) -> Bool {
        guard let preferencesVM = preferencesVM else { return false }

        if appKind.getBrowserInfo()?.rule?.forceEnglishPunctuation == true {
            return true
        }

        if appKind.getTerminalInfo()?.rule?.forceEnglishPunctuation == true {
            return true
        }

        return preferencesVM.getActiveAppCustomization(app: appKind.getApp())?.shouldForceEnglishPunctuation == true
    }
    
    /// Check current service status and log detailed information for debugging
    func checkServiceStatus() {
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
        var create: (CGEventTapPlacement, @escaping CGEventTapCallBack, UnsafeMutableRawPointer) -> CFMachPort?
        var setEnabled: (CFMachPort, Bool) -> Void

        static let live = System(
            create: { place, callback, refcon in
                CGEvent.tapCreate(
                    tap: .cgSessionEventTap,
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

    private let logger = ISPLogger(category: String(describing: PunctuationTap.self))
    private let system: System
    private let lock = NSLock()
    private var isStopped = false
    private var isCJKVR: Bool
    // Written only during `init`, before the first callback can run.
    private var port: CFMachPort!
    private var runLoop: CFRunLoop!

    init?(place: CGEventTapPlacement, isCJKVR: Bool, system: System) {
        self.isCJKVR = isCJKVR
        self.system = system

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon = refcon else {
                return Unmanaged.passUnretained(event)
            }

            let tap = Unmanaged<PunctuationTap>.fromOpaque(refcon).takeUnretainedValue()
            // A plain CFRunLoop thread has no autorelease pool of its own.
            return autoreleasepool { tap.handleKeyEvent(type: type, event: event) }
        }
        guard let port = system.create(place, callback, Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        self.port = port

        let started = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0), .commonModes)
            started.signal()
            CFRunLoopRun()
            CFMachPortInvalidate(port)
        }
        thread.name = "Input Source Pro punctuation tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        started.wait()
        system.setEnabled(port, true)
    }

    func setCJKVR(_ value: Bool) {
        lock.withLock { isCJKVR = value }
    }

    /// Keys pass through unchanged from here on; the thread then invalidates the port and exits.
    func stop() {
        lock.withLock { isStopped = true }
        system.setEnabled(port, false)
        // Queued as a block because CFRunLoopStop is lost if the loop has not started running yet.
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
        CFRunLoopWakeUp(runLoop)
    }

    private func handleKeyEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent> {
        let isEnabled = lock.withLock { !isStopped }

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if isEnabled {
                system.setEnabled(port, true)
                // `stop()` may have disabled the tap between the check and the call above.
                if lock.withLock({ isStopped }) { system.setEnabled(port, false) }
                logger.debug { "Re-enabled punctuation event tap after system disable (\(type.rawValue))" }
            }
            return Unmanaged.passUnretained(event)
        }

        // Handle event tap being disabled (can happen if permissions are revoked)
        guard isEnabled else {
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
        
        // Check if we're in a Chinese/CJKV input method
        guard lock.withLock({ isCJKVR }) else {
            // Already in English/ASCII input method, no need to intercept
            return Unmanaged.passUnretained(event)
        }
        
        logger.debug { "🎯 Intercepting punctuation key: \(keyCode) ('\(englishReplacement)') in CJKV input method" }
        
        // Create a new event with English replacement
        if let newEvent = createEnglishPunctuationEvent(originalEvent: event, keyCode: keyCode, replacement: englishReplacement) {
            logger.debug { "✅ Successfully created replacement event, returning new event" }
            return Unmanaged.passRetained(newEvent)
        } else {
            logger.debug { "❌ Failed to create replacement event, passing through original" }
            return Unmanaged.passUnretained(event)
        }
    }
    
    private func createEnglishPunctuationEvent(originalEvent: CGEvent, keyCode: CGKeyCode, replacement: String) -> CGEvent? {
        // Use the original keyCode but with English character replacement
        let originalKeyCode = keyCode
        
        // Create a new keyboard event using the original key code with privateState to avoid modifier pollution
        guard let source = CGEventSource(stateID: .privateState),
              let newEvent = CGEvent(keyboardEventSource: source, virtualKey: originalKeyCode, keyDown: true)
        else { 
            logger.debug { "Failed to create CGEventSource or CGEvent with keyCode: \(originalKeyCode)" }
            return nil 
        }
        
        // Set the Unicode string for the replacement character
        let unicodeString = Array(replacement.utf16)
        newEvent.keyboardSetUnicodeString(stringLength: unicodeString.count, unicodeString: unicodeString)
        
        // Copy relevant properties from the original event (but not flags to avoid modifier conflicts)
        newEvent.timestamp = originalEvent.timestamp
        
        // Explicitly set flags to none to ensure clean character input
        newEvent.flags = []
        
        logger.debug { "Created ASCII replacement event for: '\(replacement)' using original keyCode: \(originalKeyCode)" }
        
        return newEvent
    }
    
    private func shouldReplacePunctuation(for flags: CGEventFlags) -> Bool {
        let shortcutModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]
        return flags.intersection(shortcutModifiers).isEmpty
    }
}
