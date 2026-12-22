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
    private var isAnimatingCapsLockMerge = false
    private var shouldAnimateCapsLockSeparate = false
    private var lastRefreshPoint: CGPoint?
    let hoverableView = NSViewHoverable(frame: .zero)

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

            if #available(macOS 26.0, *),
               let oldConfig = oldValue,
               let newConfig = config,
               oldConfig.inputSource == newConfig.inputSource,
               oldConfig.kind == newConfig.kind,
               oldConfig.capsLockGlassStyle == newConfig.capsLockGlassStyle,
               oldConfig.badge == nil, newConfig.badge == nil
            {
                if oldConfig.showsCapsLock, !newConfig.showsCapsLock,
                   let groupView = normalView as? LiquidGlassIndicatorGroupView,
                   !groupView.isCapsLockMerged
                {
                    isAnimatingCapsLockMerge = true
                    groupView.animateMergeCapsLockOut { [weak self] in
                        guard let self else { return }
                        self.isAnimatingCapsLockMerge = false
                        if self.config?.showsCapsLock == false {
                            if let lastRefreshPoint = self.lastRefreshPoint {
                                self.refresh(at: lastRefreshPoint, displayMode: self.displayMode)
                            } else {
                                self.refresh()
                            }
                        }
                    }
                    return
                }

                if !oldConfig.showsCapsLock, newConfig.showsCapsLock, normalView != nil {
                    shouldAnimateCapsLockSeparate = true
                }
            }

            if normalView == nil || (layout == .floatingWindow && alwaysOnView == nil) {
                refresh()
            }
        }
    }

    var fittingSize: CGSize? {
        let baseView = isAnimatingCapsLockMerge ? (normalView ?? nextNormalView) : (nextNormalView ?? normalView)
        guard let base = baseView?.fittingSize else { return nil }
        return CGSize(width: base.width + glassWindowInset * 2, height: base.height + glassWindowInset * 2)
    }

    private(set) var nextNormalView: NSView? = nil
    private(set) var nextAlwaysOnView: NSView? = nil

    private(set) var normalView: NSView? = nil {
        didSet {
            oldValue?.removeFromSuperview()

            if let normalView = normalView {
                view.addSubview(normalView)

                normalView.snp.makeConstraints { make in
                    let size = normalView.fittingSize

                    switch layout {
                    case .floatingWindow:
                        make.leading.equalToSuperview().inset(glassWindowInset)
                        make.bottom.equalToSuperview().inset(glassWindowInset)
                    case .preview:
                        // SwiftUI needs the full content bounds to size and align previews.
                        make.edges.equalToSuperview()
                    }
                    make.width.equalTo(size.width)
                    make.height.equalTo(size.height)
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
                    make.leading.equalToSuperview().offset(caretContentOffset.x + glassWindowInset)
                    make.bottom.equalToSuperview().offset(-(caretContentOffset.y + glassWindowInset))
                }
            }
        }
    }

    init(layout: Layout = .floatingWindow) {
        self.layout = layout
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
        IndicatorDiagnostics.record("view.refresh normalPending=\(nextNormalView != nil) alwaysOnPending=\(nextAlwaysOnView != nil) frame=\(view.frame)")
        if !isAnimatingCapsLockMerge, let nextNormalView = nextNormalView {
            normalView = nextNormalView
            self.nextNormalView = nil
            if #available(macOS 26.0, *),
               shouldAnimateCapsLockSeparate,
               let groupView = normalView as? LiquidGlassIndicatorGroupView
            {
                shouldAnimateCapsLockSeparate = false
                view.layoutSubtreeIfNeeded()
                groupView.animateSeparateCapsLockIn()
            } else {
                shouldAnimateCapsLockSeparate = false
            }
        }

        if let nextAlwaysOnView = nextAlwaysOnView {
            alwaysOnView = nextAlwaysOnView
            self.nextAlwaysOnView = nil
        }
        applyDisplayMode()
    }

    /// Moves the indicator window origin without triggering full layout when
    /// no view replacement or display-mode transition is pending.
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
        lastRefreshPoint = point
        guard let window = view.window, let size = fittingSize else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            self.displayMode = displayMode
            refresh()
            view.layoutSubtreeIfNeeded()
            var origin = CGPoint(x: point.x - glassWindowInset, y: point.y - glassWindowInset)
            var frame = CGRect(origin: origin, size: CGSize(width: ceil(size.width), height: ceil(size.height)))
            caretContentOffset = .zero
            if displayMode == .alwaysOn, config?.badge == nil, let alwaysOnView = alwaysOnView {
                let compactBase = alwaysOnView.fittingSize
                let compactSize = CGSize(
                    width: compactBase.width + glassWindowInset * 2,
                    height: compactBase.height + glassWindowInset * 2
                )
                origin.x -= compactBase.width / 2
                let layout = PixelAlignedWindowLayout(
                    origin: NSScreen.pixelAlignedOrigin(origin, near: point),
                    size: CGSize(width: max(size.width, compactSize.width), height: max(size.height, compactSize.height))
                )
                frame = layout.frame
                caretContentOffset = layout.contentOffset
            }
            alwaysOnView?.snp.updateConstraints {
                $0.leading.equalToSuperview().offset(caretContentOffset.x + glassWindowInset)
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
