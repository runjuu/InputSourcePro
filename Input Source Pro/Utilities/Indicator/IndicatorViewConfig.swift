import AppKit

enum IndicatorKind {
    case icon
    case title
    case iconAndTitle
    case alwaysOn
}

@MainActor
struct IndicatorViewConfig {
    /// A generic icon + title badge that isn't backed by an `InputSource`
    /// (e.g. the Function Keys / Media Keys mode indicator).
    struct Badge {
        let glyph: BadgeGlyph
        let title: String
    }

    let inputSource: InputSource
    let kind: IndicatorKind
    let size: IndicatorSize
    let bgColor: NSColor?
    let textColor: NSColor?

    /// When set, the indicator renders this glyph (SF Symbol or text) + title
    /// instead of the input source. Lets the same pill machinery show
    /// non-input-source state.
    var badge: Badge? = nil
    var showsCapsLock = false
    var appearanceMode: Preferences.AppearanceMode? = nil

    func render() -> NSView? {
        switch kind {
        case .iconAndTitle:
            if let badge {
                return renderBadgeWithLabel(badge)
            }
            return renderWithLabel()
        case .icon:
            if let badge {
                return renderBadgeWithoutLabel(badge)
            }
            return renderWithoutLabel()
        case .title:
            if let badge {
                return renderBadgeOnlyLabel(badge)
            }
            return renderOnlyLabel()
        case .alwaysOn:
            return renderAlwaysOn()
        }
    }

    func renderAlwaysOn() -> NSView? {
        if let marker = capsLockMarker() {
            var config = self
            config.showsCapsLock = false
            return config.renderIconPill(leading: marker)
        }

        let containerView = getContainerView()

        containerView.layer?.cornerRadius = 8

        containerView.snp.makeConstraints {
            $0.width.height.equalTo(8)
        }

        return containerView
    }

    private func renderBadgeWithLabel(_ badge: Badge) -> NSView? {
        renderLabeledPill(
            leading: getGlyphBadgeView(badge.glyph),
            label: NSTextField(labelWithString: badge.title)
        )
    }

    private func renderBadgeWithoutLabel(_ badge: Badge) -> NSView? {
        guard let badgeView = getGlyphBadgeView(badge.glyph)
        else { return renderBadgeOnlyLabel(badge) }

        return renderIconPill(leading: badgeView)
    }

    private func renderBadgeOnlyLabel(_ badge: Badge) -> NSView? {
        renderLabeledPill(
            leading: nil,
            label: NSTextField(labelWithString: badge.title)
        )
    }

    /// Shared layout for the labeled-pill indicator variants (glyph/icon + title,
    /// or title only): the container, stack, per-size metrics, and label styling are
    /// identical across them — only the leading content view differs.
    private func renderLabeledPill(leading: NSView?, label: NSTextField) -> NSView {
        let stackView = NSStackView(views: withCapsLockPrefix([leading, label].compactMap { $0 }))

        let cornerRadius: CGFloat
        let insets: NSEdgeInsets

        switch size {
        case .small:
            cornerRadius = labeledPillCornerRadius(legacy: 3, glass: 8.5)
            label.font = .systemFont(ofSize: 10)
            insets = labeledPillInsets(legacy: 3, glass: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 6))
        case .medium:
            cornerRadius = labeledPillCornerRadius(legacy: 4, glass: 10.5)
            label.font = .systemFont(ofSize: 12.6)
            insets = labeledPillInsets(legacy: 4, glass: NSEdgeInsets(top: 5, left: 5, bottom: 5, right: 8))
        case .large:
            cornerRadius = labeledPillCornerRadius(legacy: 6, glass: 14.5)
            label.font = .systemFont(ofSize: 20)
            insets = labeledPillInsets(legacy: 6, glass: NSEdgeInsets(top: 7, left: 7, bottom: 7, right: 11))
        }

        label.textColor = textColor
        stackView.spacing = contentSpacing
        stackView.alignment = .centerY

        return makeIndicatorContainer(cornerRadius: cornerRadius, content: stackView, insets: insets)
    }

    private func renderIconPill(leading: NSView) -> NSView {
        let stackView = NSStackView(views: withCapsLockPrefix([leading]))
        stackView.spacing = contentSpacing
        stackView.alignment = .centerY

        let cornerRadius: CGFloat
        switch size {
        case .small:
            cornerRadius = labeledPillCornerRadius(legacy: 4, glass: 6)
        case .medium:
            cornerRadius = labeledPillCornerRadius(legacy: 4, glass: 8)
        case .large:
            cornerRadius = labeledPillCornerRadius(legacy: 4, glass: 11)
        }

        return makeIndicatorContainer(
            cornerRadius: cornerRadius,
            content: stackView,
            insets: NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        )
    }

    private func labeledPillInsets(legacy: CGFloat, glass: NSEdgeInsets) -> NSEdgeInsets {
        if #available(macOS 26.0, *) {
            return glass
        } else {
            return NSEdgeInsets(top: legacy, left: legacy, bottom: legacy, right: legacy)
        }
    }

    private func labeledPillCornerRadius(legacy: CGFloat, glass: CGFloat) -> CGFloat {
        if #available(macOS 26.0, *) {
            return glass
        } else {
            return legacy
        }
    }

    private var contentSpacing: CGFloat {
        switch size {
        case .small: return 3
        case .medium: return 5
        case .large: return 8
        }
    }

    private func withCapsLockPrefix(_ content: [NSView]) -> [NSView] {
        guard let marker = capsLockMarker() else { return content }

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = textColor?.cgColor
        divider.alphaValue = 0.15
        divider.setAccessibilityElement(false)
        divider.snp.makeConstraints {
            $0.width.equalTo(0.5)
            $0.height.equalTo(leadingIconWidth * 0.75)
        }

        return [marker, divider] + content
    }

    /// A filled dark mini-badge (foreground color) holding the glyph in the
    /// background color. It uses the same leading-icon size as input-source icons
    /// so icon-only badge rows stay aligned with input-source rows.
    private func getGlyphBadgeView(_ glyph: BadgeGlyph) -> NSView? {
        let badgeSize = CGSize(width: leadingIconWidth, height: leadingIconWidth)
        let pointSize: CGFloat

        switch size {
        case .small:
            pointSize = 8
        case .medium:
            pointSize = 10
        case .large:
            pointSize = 16
        }

        let glyphView: NSView

        switch glyph {
        case let .symbol(name):
            let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)

            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            else { return nil }

            let imageView = NSImageView(image: image)
            imageView.contentTintColor = bgColor
            glyphView = imageView
        case let .text(text):
            let labelView = NSTextField(labelWithString: text)
            let fontScale: CGFloat = text.count > 1 ? 0.55 : 0.7
            labelView.font = .systemFont(ofSize: leadingIconWidth * fontScale, weight: .regular)
            labelView.textColor = bgColor
            labelView.alignment = .center
            glyphView = labelView
        }

        let badgeView = NSView()
        badgeView.wantsLayer = true
        badgeView.setValue(textColor, forKey: "backgroundColor")
        badgeView.layer?.cornerRadius = leadingIconCornerRadius
        badgeView.layer?.masksToBounds = true
        badgeView.addSubview(glyphView)

        glyphView.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }

        badgeView.snp.makeConstraints { make in
            make.size.equalTo(badgeSize)
        }

        return badgeView
    }

    private func renderWithLabel() -> NSView? {
        if #available(macOS 26.0, *),
           let labelName = inputSource.getSystemLabelName()
        {
            return renderLabeledPill(
                leading: makeModernIconBadge(labelName),
                label: NSTextField(labelWithString: inputSource.name)
            )
        }

        guard let imageView = getImageView(inputSource)
        else { return renderOnlyLabel() }

        return renderLabeledPill(
            leading: imageView,
            label: NSTextField(labelWithString: inputSource.name)
        )
    }

    private func renderWithoutLabel() -> NSView? {
        if #available(macOS 26.0, *),
           let labelName = inputSource.getSystemLabelName()
        {
            return renderCapsuleGlyphPill(labelName)
        }

        guard let imageView = getImageView(inputSource)
        else { return renderOnlyLabel() }

        return renderIconPill(leading: imageView)
    }

    private func renderOnlyLabel() -> NSView? {
        renderLabeledPill(
            leading: nil,
            label: NSTextField(labelWithString: inputSource.name)
        )
    }

    private func getImageView(_ inputSource: InputSource) -> NSView? {
//    if let textImage = getTextImageView(inputSource) { return textImage }

        guard let image = inputSource.icon
        else { return nil }

        let imageView = NSImageView(image: image)

        imageView.contentTintColor = textColor

        imageView.snp.makeConstraints { make in
            let size = imageView.image?.size ?? .zero
            let ratio = size.width > 0 ? size.height / size.width : 1
            let width = leadingIconWidth
            let height = ratio * width

            make.size.equalTo(CGSize(width: width, height: height))
        }

        return imageView
    }

    private var leadingIconWidth: CGFloat {
        switch size {
        case .small:
            return 12
        case .medium:
            return 16
        case .large:
            return 24
        }
    }

    private var leadingIconCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            switch size {
            case .small:
                return 4.5
            case .medium:
                return 5.5
            case .large:
                return 7.5
            }
        }
        switch size {
        case .small:
            return 2
        case .medium:
            return 3
        case .large:
            return 4
        }
    }

    /// macOS 26+ standalone icon-only capsule popup: crisp glyph directly inside the
    /// Liquid Glass capsule without an inner icon box or extra border.
    @available(macOS 26.0, *)
    private func renderCapsuleGlyphPill(_ labelName: String) -> NSView {
        let pillHeight: CGFloat
        let minWidth: CGFloat
        let horizontalInset: CGFloat
        let fontSize: CGFloat

        switch size {
        case .small:
            pillHeight = 18
            minWidth = 24
            horizontalInset = 6
            fontSize = labelName.count > 1 ? 9.5 : 11
        case .medium:
            pillHeight = 24
            minWidth = 32
            horizontalInset = 8
            fontSize = labelName.count > 1 ? 11.5 : 14
        case .large:
            pillHeight = 36
            minWidth = 48
            horizontalInset = 12
            fontSize = labelName.count > 1 ? 17 : 21
        }

        let labelView = NSTextField(labelWithString: labelName)
        labelView.font = .systemFont(ofSize: fontSize, weight: .medium)
        labelView.textColor = textColor
        labelView.alignment = .center

        let content: NSView
        if showsCapsLock {
            let stackView = NSStackView(views: withCapsLockPrefix([labelView]))
            stackView.spacing = contentSpacing
            stackView.alignment = .centerY
            content = stackView
        } else {
            content = labelView
        }

        let wrapper = NSView()
        wrapper.addSubview(content)
        wrapper.snp.makeConstraints { make in
            make.height.equalTo(pillHeight)
            make.width.greaterThanOrEqualTo(minWidth)
        }
        content.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview().inset(horizontalInset)
            make.trailing.lessThanOrEqualToSuperview().inset(horizontalInset)
            make.centerX.equalToSuperview()
        }

        return makeIndicatorContainer(
            cornerRadius: pillHeight / 2,
            content: wrapper,
            insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        )
    }

    /// macOS 26+ horizontal squircle badge for Icon + Title mode, matching the
    /// system input-source switcher glyph badge and concentric with outer glass radius.
    @available(macOS 26.0, *)
    private func makeModernIconBadge(_ labelName: String) -> NSView {
        let badgeSize: CGSize
        let fontSize: CGFloat

        switch size {
        case .small:
            badgeSize = CGSize(width: 19, height: 14)
            fontSize = labelName.count > 1 ? 8.5 : 10
        case .medium:
            badgeSize = CGSize(width: 23, height: 17)
            fontSize = labelName.count > 1 ? 10 : 12
        case .large:
            badgeSize = CGSize(width: 32, height: 24)
            fontSize = labelName.count > 1 ? 14 : 17
        }

        let badgeView = CutoutGlyphBadgeView(
            text: labelName,
            font: .systemFont(ofSize: fontSize, weight: .semibold),
            fillColor: textColor ?? .labelColor,
            cornerRadius: leadingIconCornerRadius
        )

        badgeView.snp.makeConstraints { make in
            make.size.equalTo(badgeSize)
        }

        return badgeView
    }

    private func getTextImageView(_ inputSource: InputSource) -> NSView? {
        guard let labelName = inputSource.getSystemLabelName()
        else { return nil }

        let labelView = NSTextField(labelWithString: labelName)
        let view = NSView()

        view.addSubview(labelView)
        view.wantsLayer = true
        view.layer?.backgroundColor = textColor?.cgColor
        view.layer?.cornerRadius = 2

        labelView.snp.makeConstraints {
            $0.center.equalTo(view)
        }

        view.snp.makeConstraints {
//      $0.width.equalTo(22)
            $0.width.height.equalTo(16)
        }

        labelView.textColor = bgColor
        labelView.font = .systemFont(ofSize: labelName.count > 1 ? 10 : 11, weight: .regular)

        return view
    }

    private func capsLockMarker() -> NSView? {
        guard showsCapsLock, badge == nil else { return nil }
        let marker = getGlyphBadgeView(.symbol("capslock.fill"))
        marker?.setAccessibilityLabel("Caps Lock On".i18n())
        return marker
    }

    private func makeIndicatorContainer(cornerRadius: CGFloat, content: NSView, insets: NSEdgeInsets) -> NSView {
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView()
            glassView.style = .regular
            glassView.cornerRadius = cornerRadius
            glassView.tintColor = resolvedGlassTintColor(for: bgColor)

            let contentContainer = NSView()
            contentContainer.addSubview(content)
            content.snp.makeConstraints { make in
                make.edges.equalToSuperview().inset(insets)
            }

            glassView.contentView = contentContainer
            return glassView
        }

        let containerView = getContainerView()
        containerView.layer?.cornerRadius = cornerRadius
        containerView.addSubview(content)
        content.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(insets)
        }
        return containerView
    }

    /// Returns `nil` for default neutral or transparent backgrounds so `NSGlassEffectView`
    /// renders pure clear system Liquid Glass rather than a milky opaque tint.
    @available(macOS 26.0, *)
    private func resolvedGlassTintColor(for color: NSColor?) -> NSColor? {
        guard let color, color.alphaComponent > 0.01 else { return nil }
        guard let srgb = color.usingColorSpace(.sRGB) else {
            return color.withAlphaComponent(min(color.alphaComponent, 0.72))
        }

        let defaults: [NSColor]
        switch appearanceMode {
        case .light?:
            defaults = [NSColor(IndicatorColor.background.light).usingColorSpace(.sRGB)].compactMap { $0 }
        case .dark?:
            defaults = [NSColor(IndicatorColor.background.dark).usingColorSpace(.sRGB)].compactMap { $0 }
        case nil:
            defaults = [
                NSColor(IndicatorColor.background.light).usingColorSpace(.sRGB),
                NSColor(IndicatorColor.background.dark).usingColorSpace(.sRGB),
            ].compactMap { $0 }
        }

        let matchesDefault = defaults.contains { target in
            abs(srgb.redComponent - target.redComponent) < 0.02
                && abs(srgb.greenComponent - target.greenComponent) < 0.02
                && abs(srgb.blueComponent - target.blueComponent) < 0.02
        }

        if matchesDefault {
            return nil
        }

        return color.withAlphaComponent(min(color.alphaComponent, 0.72))
    }

    private func getContainerView() -> NSView {
        let containerView = NSView()

        containerView.wantsLayer = true
        containerView.setValue(bgColor, forKey: "backgroundColor")

        containerView.layer?.borderWidth = 1
        containerView.layer?.borderColor = NSColor.black.withAlphaComponent(0.1 * (bgColor?.alphaComponent ?? 1)).cgColor

        return containerView
    }
}

/// Draws a squircle icon badge and punches out its centered glyph using
/// `.destinationOut` so the character stays truly transparent over Liquid Glass.
private final class CutoutGlyphBadgeView: NSView {
    private let text: String
    private let font: NSFont
    private let fillColor: NSColor
    private let cornerRadius: CGFloat

    init(text: String, font: NSFont, fillColor: NSColor, cornerRadius: CGFloat) {
        self.text = text
        self.font = font
        self.fillColor = fillColor
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)

        let path = CGPath(
            roundedRect: bounds,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
        context.addPath(path)
        context.setFillColor(fillColor.cgColor)
        context.fillPath()

        context.setBlendMode(.destinationOut)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
        ]
        let attrString = NSAttributedString(string: text, attributes: attributes)
        let textSize = attrString.size()
        let drawOrigin = CGPoint(
            x: (bounds.width - textSize.width) / 2,
            y: (bounds.height - textSize.height) / 2
        )
        attrString.draw(at: drawOrigin)

        context.endTransparencyLayer()
        context.restoreGState()
    }
}
