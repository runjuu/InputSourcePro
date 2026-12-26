import AppKit
import SnapKit

@MainActor
class IndicatorViewController: NSViewController {
    enum Layout {
        case floatingWindow, preview
    }

    enum DisplayMode {
        case normal, alwaysOn
    }

    private let layout: Layout
    private var displayMode: DisplayMode = .normal
    private var caretContentOffset = CGPoint.zero
    private lazy var sizingView: NSView = {
        let container = NSView()
        container.isHidden = true
        view.addSubview(container)
        return container
    }()

    private enum CapsLockTransition {
        case merge
        case merging(at: CGPoint?)
        case separate
    }

    private var capsLockTransition: CapsLockTransition?

    private final class PreviewView: NSViewHoverable {
        override var intrinsicContentSize: NSSize {
            guard let content = subviews.first else { return .zero }
            return CGRect(origin: .zero, size: content.fittingSize).integral.size
        }

        override func layout() {
            super.layout()
            guard !bounds.isEmpty else { return }
            subviews.first?.frame.size.width = bounds.width
        }
    }

    let hoverableView: NSViewHoverable

    var glassWindowInset: CGFloat {
        if #available(macOS 26.0, *), layout == .floatingWindow {
            return 4
        }
        return 0
    }

    private(set) var config: IndicatorViewConfig? = nil {
        didSet {
            nextAlwaysOnView = (layout == .floatingWindow) ? config?.renderAlwaysOn() : nil
            nextNormalView = config?.render()

            capsLockTransition = nil
            if #available(macOS 26.0, *),
               let oldConfig = oldValue,
               let newConfig = config,
               oldConfig.showsCapsLock != newConfig.showsCapsLock,
               oldConfig.inputSource == newConfig.inputSource,
               oldConfig.kind == newConfig.kind,
               oldConfig.capsLockGlassStyle == newConfig.capsLockGlassStyle,
               oldConfig.badge == nil, newConfig.badge == nil,
               layout == .preview || newConfig.animationStyle != .none,
               !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            {
                capsLockTransition = newConfig.showsCapsLock ? .separate : .merge
            }

            if normalView == nil || (layout == .floatingWindow && alwaysOnView == nil) {
                refresh()
            } else if layout == .floatingWindow {
                nextNormalView?.translatesAutoresizingMaskIntoConstraints = false
                sizingView.subviews = [nextNormalView].compactMap { $0 }
            }
        }
    }

    var fittingSize: CGSize? {
        nextNormalView?.fittingSize ?? normalView?.fittingSize
    }

    private(set) var nextNormalView: NSView? = nil
    private(set) var nextAlwaysOnView: NSView? = nil

    private(set) var normalView: NSView? = nil {
        didSet {
            oldValue?.removeFromSuperview()

            if let normalView = normalView {
                switch layout {
                case .floatingWindow:
                    view.addSubview(normalView)
                    normalView.snp.makeConstraints { make in
                        make.left.equalToSuperview().inset(glassWindowInset)
                        make.bottom.equalToSuperview().inset(glassWindowInset)
                        make.size.equalTo(normalView.fittingSize).priority(.high)
                    }
                case .preview:
                    normalView.frame = CGRect(origin: .zero, size: normalView.fittingSize).integral
                    view.addSubview(normalView)
                    view.invalidateIntrinsicContentSize()
                    view.needsLayout = true
                }
            }
        }
    }

    private(set) var alwaysOnView: NSView? = nil {
        didSet {
            oldValue?.removeFromSuperview()

            if let alwaysOnView = alwaysOnView {
                alwaysOnView.alphaValue = 0
                view.addSubview(alwaysOnView)

                alwaysOnView.snp.makeConstraints { make in
                    make.left.equalToSuperview().offset(caretContentOffset.x + glassWindowInset)
                    make.bottom.equalToSuperview().offset(-(caretContentOffset.y + glassWindowInset))
                }
            }
        }
    }

    init(layout: Layout = .floatingWindow) {
        self.layout = layout
        hoverableView = layout == .preview ? PreviewView(frame: .zero) : NSViewHoverable(frame: .zero)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func prepare(config: IndicatorViewConfig) {
        IndicatorDiagnostics.record("view.prepare source=\(config.inputSource.persistentIdentifier) capsLock=\(config.showsCapsLock) badge=\(config.badge != nil) before=\(view.frame)")
        self.config = config
        IndicatorDiagnostics.record("view.prepared fitting=\(String(describing: fittingSize))")
    }

    func refresh() {
        guard !mergeCapsLockIfNeeded(at: nil) else { return }
        applyPendingViews()
    }

    private func mergeCapsLockIfNeeded(at point: CGPoint?) -> Bool {
        guard #available(macOS 26.0, *), displayMode == .normal,
              let groupView = normalView as? LiquidGlassIndicatorGroupView else { return false }

        switch capsLockTransition {
        case .merge:
            if let point, let window = view.window, let size = fittingSize {
                let origin = CGPoint(x: point.x.rounded(), y: point.y.rounded())
                let current = window.frame.insetBy(dx: glassWindowInset, dy: glassWindowInset)
                guard current.contains(CGRect(origin: origin, size: size)) else { return false }
            }
            capsLockTransition = .merging(at: point)
            groupView.animateMergeCapsLockOut { [weak self, weak groupView] in
                guard let self, self.normalView === groupView,
                      case let .merging(destination) = self.capsLockTransition else { return }
                self.capsLockTransition = nil
                if let destination {
                    self.refresh(at: destination, displayMode: self.displayMode)
                } else {
                    self.refresh()
                }
            }
        case let .merging(previous):
            return point == previous
        default:
            return false
        }
        return true
    }

    private func applyPendingViews() {
        IndicatorDiagnostics.record("view.refresh normalPending=\(nextNormalView != nil) alwaysOnPending=\(nextAlwaysOnView != nil) frame=\(view.frame)")
        let transition = capsLockTransition
        capsLockTransition = nil
        if let nextNormalView {
            normalView = nextNormalView
            self.nextNormalView = nil
            if #available(macOS 26.0, *), displayMode == .normal,
               case .separate = transition,
               let groupView = normalView as? LiquidGlassIndicatorGroupView
            {
                view.layoutSubtreeIfNeeded()
                groupView.animateSeparateCapsLockIn()
            }
        }

        if let nextAlwaysOnView = nextAlwaysOnView {
            alwaysOnView = nextAlwaysOnView
            self.nextAlwaysOnView = nil
        }
        applyDisplayMode()
    }

    func moveOrigin(to point: CGPoint) {
        guard let window = view.window else { return }
        if nextNormalView != nil || nextAlwaysOnView != nil || displayMode != .normal {
            refresh(at: point, displayMode: .normal)
            return
        }
        window.setFrameOrigin(CGPoint(x: point.x - glassWindowInset, y: point.y - glassWindowInset))
    }

    /// Keep the displayed content unchanged while an asynchronous position query
    /// runs, then commit its replacement and frame in the same AppKit transaction.
    func refresh(at point: CGPoint, displayMode: DisplayMode = .normal) {
        guard let window = view.window else { return }
        if window.isVisible, displayMode == .normal, mergeCapsLockIfNeeded(at: point) { return }
        guard let contentSize = fittingSize else { return }
        let size = CGSize(
            width: contentSize.width + glassWindowInset * 2,
            height: contentSize.height + glassWindowInset * 2
        )
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            self.displayMode = displayMode
            applyPendingViews()
            view.layoutSubtreeIfNeeded()
            let origin = CGPoint(x: point.x - glassWindowInset, y: point.y - glassWindowInset)
            var frame = CGRect(origin: origin, size: CGSize(width: ceil(size.width), height: ceil(size.height)))
            caretContentOffset = .zero
            if displayMode == .alwaysOn, config?.badge == nil, let alwaysOnView = alwaysOnView {
                let layout = PixelAlignedWindowLayout(
                    caret: point, compactSize: alwaysOnView.fittingSize,
                    glassWindowInset: glassWindowInset, minimumContentSize: contentSize
                )
                frame = layout.frame
                caretContentOffset = layout.contentOffset
            }
            alwaysOnView?.snp.updateConstraints {
                $0.left.equalToSuperview().offset(caretContentOffset.x + glassWindowInset)
                $0.bottom.equalToSuperview().offset(-(caretContentOffset.y + glassWindowInset))
            }
            window.setFrame(frame, display: true)
            view.layoutSubtreeIfNeeded()
        }
    }

    func showAlwaysOnView() {
        displayMode = .alwaysOn
        applyDisplayMode()
    }

    func showNormalView() {
        displayMode = .normal
        applyDisplayMode()
    }

    private func applyDisplayMode() {
        // Status badges retain their glyph and title even at the caret.
        let showsAlwaysOn = displayMode == .alwaysOn && config?.badge == nil
        let targetAlpha = CGFloat(min(max(config?.opacity ?? 1.0, 0.1), 1.0))
        IndicatorDiagnostics.record("view.mode requested=\(displayMode) compact=\(showsAlwaysOn)")

        if #available(macOS 26.0, *), let normalView, Self.containsGlassEffectView(normalView) {
            normalView.alphaValue = showsAlwaysOn ? 0 : 1
            normalView.isHidden = showsAlwaysOn
        } else {
            normalView?.alphaValue = showsAlwaysOn ? 0 : targetAlpha
        }

        if #available(macOS 26.0, *), let alwaysOnView, Self.containsGlassEffectView(alwaysOnView) {
            alwaysOnView.alphaValue = showsAlwaysOn ? 1 : 0
            alwaysOnView.isHidden = !showsAlwaysOn
        } else {
            alwaysOnView?.alphaValue = showsAlwaysOn ? targetAlpha : 0
        }
    }

    @available(macOS 26.0, *)
    private static func containsGlassEffectView(_ view: NSView) -> Bool {
        view is NSGlassEffectView
            || view is NSGlassEffectContainerView
            || view.subviews.contains(where: { containsGlassEffectView($0) })
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        IndicatorDiagnostics.record("view.layout frame=\(view.frame) window=\(String(describing: view.window?.frame)) normal=\(String(describing: normalView?.frame)) normalAlpha=\(normalView?.alphaValue ?? -1) alwaysOn=\(String(describing: alwaysOnView?.frame)) alwaysOnAlpha=\(alwaysOnView?.alphaValue ?? -1)")
    }

    override func loadView() {
        view = hoverableView
    }
}
