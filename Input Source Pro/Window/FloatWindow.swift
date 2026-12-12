import AppKit

class FloatWindow: NSPanel {
    private let _canBecomeKey: Bool

    var forcesActiveGlassAppearance: Bool = false {
        didSet {
            guard forcesActiveGlassAppearance != oldValue else { return }
            invalidateShadow()
            contentView?.needsLayout = true
            contentView?.needsDisplay = true
        }
    }

    override var canBecomeKey: Bool {
        return _canBecomeKey
    }

    @objc var _hasActiveAppearance: Bool {
        if forcesActiveGlassAppearance {
            return true
        }
        return isKeyWindow || isMainWindow
    }

    init(
        canBecomeKey: Bool,
        contentRect: CGRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        _canBecomeKey = canBecomeKey

        super.init(
            contentRect: contentRect,
            styleMask: style,
            backing: backingStoreType,
            defer: flag
        )

        level = .screenSaver

        isFloatingPanel = true
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        hidesOnDeactivate = false

        titleVisibility = .hidden
        titlebarAppearsTransparent = true

        styleMask.insert(.nonactivatingPanel)

        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]
    }
}
