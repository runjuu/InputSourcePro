import AppKit
import Combine
import SnapKit

@MainActor
final class AlwaysOnIndicatorWindowController: FloatWindowController {
    private var cancelBag = CancelBag()
    private(set) var indicatorView: NSView?
    @Published private(set) var indicatorHeight: CGFloat?

    private var glassWindowInset: CGFloat = 0

    var position: CGPoint? {
        didSet { updateVisibility() }
    }

    var isDefaultIndicatorVisible = false {
        didSet { updateVisibility() }
    }

    func observe(
        configs: AnyPublisher<IndicatorViewConfig, Never>,
        positions: AnyPublisher<CGPoint?, Never>
    ) {
        cancelBag.cancel()

        configs
            .sink { [weak self] in self?.update(config: $0) }
            .store(in: cancelBag)

        positions
            .sink { [weak self] in self?.position = $0 }
            .store(in: cancelBag)
    }

    func update(config: IndicatorViewConfig) {
        IndicatorDiagnostics.record("alwaysOn.content source=\(config.inputSource.persistentIdentifier) capsLock=\(config.showsCapsLock)")
        window?.appearance = config.appearance
        (window as? FloatWindow)?.forcesActiveGlassAppearance = config.alwaysActiveGlass
        guard let view = config.renderAlwaysOn() else { return }

        let inset: CGFloat
        if #available(macOS 26.0, *), view is NSGlassEffectView {
            inset = 4
        } else {
            inset = 0
        }
        glassWindowInset = inset

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            let size = view.fittingSize
            let totalSize = CGSize(width: size.width + inset * 2, height: size.height + inset * 2)
            let container = NSView()
            container.addSubview(view)
            view.snp.makeConstraints {
                $0.leading.bottom.equalToSuperview().inset(inset)
            }
            indicatorView = view
            window?.contentView = container
            window?.setContentSize(totalSize)
            indicatorHeight = size.height
            updateVisibility()
        }
    }

    func reorderOnActiveSpace() {
        guard position != nil, !isDefaultIndicatorVisible else { return }

        active()
    }

    private func updateVisibility() {
        IndicatorDiagnostics.record("alwaysOn.visibility point=\(String(describing: position)) defaultVisible=\(isDefaultIndicatorVisible) frame=\(String(describing: window?.frame))")
        guard let position = position,
              let window = window,
              let indicatorView = indicatorView
        else {
            deactive()
            return
        }

        let layout = PixelAlignedWindowLayout(
            caret: position, compactSize: indicatorView.fittingSize, glassWindowInset: glassWindowInset
        )
        indicatorView.snp.updateConstraints {
            $0.leading.equalToSuperview().offset(glassWindowInset + layout.contentOffset.x)
            $0.bottom.equalToSuperview().offset(-(glassWindowInset + layout.contentOffset.y))
        }
        window.setFrame(layout.frame, display: true)
        window.contentView?.layoutSubtreeIfNeeded()

        if isDefaultIndicatorVisible {
            IndicatorDiagnostics.record("alwaysOn.hidden reason=default-visible")
            deactive()
        } else if !window.isVisible {
            active()
        }
    }
}
