import AppKit
import CoreText
import SnapKit

enum IndicatorKind {
    case icon
    case title
    case iconAndTitle
    case alwaysOn
}

enum IndicatorGlassStyle: String, CaseIterable, Codable, Equatable, Identifiable {
    case clear
    case regular

    var id: Self { self }

    var name: String {
        switch self {
        case .clear:
            return "Clear".i18n()
        case .regular:
            return "Regular".i18n()
        }
    }

    @available(macOS 26.0, *)
    var nsStyle: NSGlassEffectView.Style {
        switch self {
        case .clear:
            return .clear
        case .regular:
            return .regular
        }
    }
}

enum IndicatorAnimationStyle: String, CaseIterable, Codable, Equatable, Identifiable {
    case none
    case fade
    case pop
    case slide

    var id: Self { self }

    var name: String {
        switch self {
        case .none:
            return "Animation None".i18n()
        case .fade:
            return "Animation Fade".i18n()
        case .pop:
            return "Animation Pop".i18n()
        case .slide:
            return "Animation Slide".i18n()
        }
    }
}

enum IndicatorCapsLockGlassStyle: String, CaseIterable, Codable, Equatable, Identifiable {
    case connected
    case separated

    var id: Self { self }

    var name: String {
        switch self {
        case .connected:
            return "Connected".i18n()
        case .separated:
            return "Separated".i18n()
        }
    }
}

extension PreferencesVM {
    func indicatorConfig(
        for inputSource: InputSource,
        badge: IndicatorViewConfig.Badge? = nil,
        isCapsLockOn: Bool = false
    ) -> IndicatorViewConfig {
        IndicatorViewConfig(
            inputSource: inputSource,
            kind: preferences.indicatorKind,
            size: preferences.indicatorSize ?? .medium,
            bgColor: badge == nil ? getBgNSColor(inputSource) : defaultIndicatorBgNSColor,
            textColor: badge == nil ? getTextNSColor(inputSource) : defaultIndicatorTextNSColor,
            badge: badge,
            showsCapsLock: badge == nil && preferences.isShowCapsLockStatus && isCapsLockOn,
            appearanceMode: preferences.isAutoAppearanceMode ? nil : preferences.appearanceMode,
            customSize: CGFloat(preferences.effectiveIndicatorSizeHeight),
            opacity: preferences.indicatorOpacity,
            glassStyle: preferences.indicatorGlassStyle ?? .clear,
            glassTint: preferences.indicatorGlassTint,
            glassCornerRoundness: preferences.effectiveIndicatorGlassCornerRoundness,
            alwaysActiveGlass: preferences.isIndicatorAlwaysActiveGlass,
            capsLockGlassStyle: preferences.indicatorCapsLockGlassStyle ?? .connected,
            animationStyle: preferences.indicatorAnimationStyle ?? .pop
        )
    }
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
    var customSize: CGFloat? = nil
    var opacity: Double = 1.0
    var glassStyle: IndicatorGlassStyle = .clear
    var glassTint: Double = 0.5
    var glassCornerRoundness: Double = 0.5
    var alwaysActiveGlass: Bool = true
    var capsLockGlassStyle: IndicatorCapsLockGlassStyle = .connected
    var animationStyle: IndicatorAnimationStyle = .pop

    var appearance: NSAppearance? {
        appearanceMode.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
    }

    private var resolvedAlpha: CGFloat {
        CGFloat(min(max(opacity, 0.1), 1.0))
    }

    private func scaledMetric(small: CGFloat, medium: CGFloat, large: CGFloat) -> CGFloat {
        guard let customSize else {
            switch size {
            case .small: return small
            case .medium: return medium
            case .large: return large
            }
        }
        let clampedSize = min(max(customSize, 12), 64)
        if clampedSize <= 24 {
            let t = (clampedSize - 18) / (24 - 18)
            return small + (medium - small) * t
        } else {
            let t = (clampedSize - 24) / (36 - 24)
            return medium + (large - medium) * t
        }
    }

    func render() -> NSView? {
        let baseView: NSView?
        switch kind {
        case .iconAndTitle:
            if let badge {
                return renderBadgeWithLabel(badge)
            }
            baseView = renderWithLabel()
        case .icon:
            if let badge {
                return renderBadgeWithoutLabel(badge)
            }
            baseView = renderWithoutLabel()
        case .title:
            if let badge {
                return renderBadgeOnlyLabel(badge)
            }
            baseView = renderOnlyLabel()
        case .alwaysOn:
            return renderAlwaysOn()
        }

        guard let baseView else { return nil }
        if #available(macOS 26.0, *) {
            return withTrailingCapsLockPill(baseView)
        }
        return baseView
    }

    func renderAlwaysOn() -> NSView? {
        if #available(macOS 26.0, *),
           showsCapsLock, badge == nil,
           let pill = makeCircularCapsLockPill(diameter: scaledMetric(small: 18, medium: 24, large: 36))
        {
            return pill
        }

        if let marker = capsLockMarker() {
            var config = self
            config.showsCapsLock = false
            return config.renderIconPill(leading: marker)
        }

        let containerView = getContainerView()
        containerView.alphaValue = resolvedAlpha

        containerView.layer?.cornerRadius = 8

        containerView.snp.makeConstraints {
            $0.width.height.equalTo(8)
        }

        return containerView
    }

    private func renderBadgeWithLabel(_ badge: Badge) -> NSView? {
        if #available(macOS 26.0, *) {
            let leading: NSView?
            switch badge.glyph {
            case let .symbol(name):
                let pointSize = scaledMetric(small: 9.5, medium: 11.5, large: 16.5)
                let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
                if let symbolImage = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(configuration)
                {
                    leading = makeModernIconBadge(glyphImage: symbolImage)
                } else {
                    leading = nil
                }
            case let .text(text):
                leading = makeModernIconBadge(text)
            }
            return renderLabeledPill(
                leading: leading,
                label: NSTextField(labelWithString: badge.title)
            )
        }

        return renderLabeledPill(
            leading: getGlyphBadgeView(badge.glyph),
            label: NSTextField(labelWithString: badge.title)
        )
    }

    private func renderBadgeWithoutLabel(_ badge: Badge) -> NSView? {
        if #available(macOS 26.0, *) {
            let pillHeight = scaledMetric(small: 18, medium: 24, large: 36)
            let glyphView: NSView
            switch badge.glyph {
            case let .symbol(name):
                let pointSize = scaledMetric(small: 10.5, medium: 13.5, large: 20)
                let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
                guard let symbolImage = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(configuration)
                else { return renderBadgeOnlyLabel(badge) }
                let imageView = NSImageView(image: symbolImage)
                imageView.contentTintColor = textColor
                glyphView = imageView
            case let .text(text):
                let fontSize = text.count > 1
                    ? scaledMetric(small: 9.5, medium: 11.5, large: 17)
                    : scaledMetric(small: 11, medium: 14, large: 21)
                let labelView = NSTextField(labelWithString: text)
                labelView.font = .systemFont(ofSize: fontSize, weight: .medium)
                labelView.textColor = textColor
                labelView.alignment = .center
                glyphView = labelView
            }

            let wrapper = NSView()
            wrapper.addSubview(glyphView)
            wrapper.snp.makeConstraints { make in
                make.size.equalTo(CGSize(width: pillHeight, height: pillHeight))
            }
            glyphView.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }

            return makeIndicatorContainer(
                cornerRadius: resolvedGlassCornerRadius(
                    compact: scaledMetric(small: 4, medium: 5.5, large: 8),
                    standard: scaledMetric(small: 6.5, medium: 8.5, large: 12.5),
                    capsule: pillHeight / 2
                ),
                content: wrapper,
                insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            )
        }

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

        let cornerRadius = labeledPillCornerRadius(
            legacy: scaledMetric(small: 3, medium: 4, large: 6),
            compact: scaledMetric(small: 4, medium: 5.5, large: 8),
            standard: scaledMetric(small: 8.5, medium: 10.5, large: 14.5),
            capsule: scaledMetric(small: 12.5, medium: 15.5, large: 22)
        )
        label.font = .systemFont(ofSize: scaledMetric(small: 10, medium: 12.6, large: 20))
        let insets = labeledPillInsets(
            legacy: scaledMetric(small: 3, medium: 4, large: 6),
            glass: NSEdgeInsets(
                top: scaledMetric(small: 4, medium: 5, large: 7),
                left: scaledMetric(small: 4, medium: 5, large: 7),
                bottom: scaledMetric(small: 4, medium: 5, large: 7),
                right: scaledMetric(small: 6, medium: 8, large: 11)
            )
        )

        label.textColor = textColor
        label.lineBreakMode = .byTruncatingTail
        stackView.spacing = contentSpacing
        stackView.alignment = .centerY

        return makeIndicatorContainer(cornerRadius: cornerRadius, content: stackView, insets: insets)
    }

    private func renderIconPill(leading: NSView) -> NSView {
        let stackView = NSStackView(views: withCapsLockPrefix([leading]))
        stackView.spacing = contentSpacing
        stackView.alignment = .centerY

        let cornerRadius = labeledPillCornerRadius(
            legacy: 4,
            compact: 4,
            standard: scaledMetric(small: 6, medium: 8, large: 11),
            capsule: scaledMetric(small: 9, medium: 12, large: 18)
        )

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

    private func labeledPillCornerRadius(
        legacy: CGFloat,
        compact: CGFloat,
        standard: CGFloat,
        capsule: CGFloat
    ) -> CGFloat {
        if #available(macOS 26.0, *) {
            return resolvedGlassCornerRadius(compact: compact, standard: standard, capsule: capsule)
        } else {
            return legacy
        }
    }

    private func resolvedGlassCornerRadius(
        compact: CGFloat,
        standard: CGFloat,
        capsule: CGFloat
    ) -> CGFloat {
        let roundness = CGFloat(min(max(glassCornerRoundness, 0.0), 1.0))
        if roundness <= 0.5 {
            let t = roundness / 0.5
            return compact + (standard - compact) * t
        } else {
            let t = (roundness - 0.5) / 0.5
            return standard + (capsule - standard) * t
        }
    }

    private var contentSpacing: CGFloat {
        scaledMetric(small: 3, medium: 5, large: 8)
    }

    private func withCapsLockPrefix(_ content: [NSView]) -> [NSView] {
        if #available(macOS 26.0, *) {
            return content
        }
        guard let marker = capsLockMarker() else { return content }

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = textColor?.cgColor
        divider.setAccessibilityElement(false)
        divider.alphaValue = 0.15
        divider.snp.makeConstraints {
            $0.width.equalTo(0.5)
            $0.height.equalTo(leadingIconWidth * 0.75)
        }
        return [marker, divider] + content
    }

    @available(macOS 26.0, *)
    private func withTrailingCapsLockPill(_ mainView: NSView) -> NSView {
        guard showsCapsLock, badge == nil else { return mainView }
        let mainHeight = mainView.fittingSize.height
        let diameter = mainHeight > 0 ? mainHeight : scaledMetric(small: 18, medium: 24, large: 36)
        guard let capsLockPill = makeCircularCapsLockPill(diameter: diameter) else { return mainView }

        return LiquidGlassIndicatorGroupView(
            mainPill: mainView,
            capsLockPill: capsLockPill,
            spacing: scaledMetric(small: 4, medium: 5, large: 7),
            capsLockDiameter: diameter,
            capsLockGlassStyle: capsLockGlassStyle,
            contentAlpha: resolvedAlpha
        )
    }

    @available(macOS 26.0, *)
    private func makeCircularCapsLockPill(diameter: CGFloat) -> NSView? {
        let pointSize = scaledMetric(small: 10.5, medium: 13.5, large: 20)
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        guard let image = NSImage(
            systemSymbolName: "capslock",
            accessibilityDescription: "Caps Lock On".i18n()
        )?.withSymbolConfiguration(configuration)
        else { return nil }

        let imageView = NSImageView(image: image)
        imageView.contentTintColor = textColor
        imageView.setAccessibilityLabel("Caps Lock On".i18n())

        let wrapper = NSView()
        wrapper.addSubview(imageView)
        wrapper.snp.makeConstraints { make in
            make.size.equalTo(CGSize(width: diameter, height: diameter))
        }
        imageView.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }

        return makeIndicatorContainer(
            cornerRadius: resolvedGlassCornerRadius(
                compact: scaledMetric(small: 4, medium: 5.5, large: 8),
                standard: scaledMetric(small: 6.5, medium: 8.5, large: 12.5),
                capsule: diameter / 2
            ),
            content: wrapper,
            insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        )
    }

    /// A filled dark mini-badge (foreground color) holding the glyph in the
    /// background color. It uses the same leading-icon size as input-source icons
    /// so icon-only badge rows stay aligned with input-source rows.
    private func getGlyphBadgeView(_ glyph: BadgeGlyph) -> NSView? {
        let badgeSize = CGSize(width: leadingIconWidth, height: leadingIconWidth)
        let pointSize = scaledMetric(small: 8, medium: 10, large: 16)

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
        if #available(macOS 26.0, *) {
            if let labelName = inputSource.getSystemLabelName() {
                return renderLabeledPill(
                    leading: makeModernIconBadge(labelName),
                    label: NSTextField(labelWithString: inputSource.name)
                )
            }
            if let cutoutGlyph = inputSource.extractedBadgeGlyph {
                return renderLabeledPill(
                    leading: makeModernIconBadge(glyphImage: cutoutGlyph),
                    label: NSTextField(labelWithString: inputSource.name)
                )
            }
        }

        guard let imageView = getImageView(inputSource)
        else { return renderOnlyLabel() }

        return renderLabeledPill(
            leading: imageView,
            label: NSTextField(labelWithString: inputSource.name)
        )
    }

    private func renderWithoutLabel() -> NSView? {
        if #available(macOS 26.0, *) {
            if let labelName = inputSource.getSystemLabelName() {
                return renderCapsuleGlyphPill(labelName)
            }
            if let cutoutGlyph = inputSource.extractedBadgeGlyph {
                return renderCapsuleImagePill(cutoutGlyph)
            }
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
            let width: CGFloat
            let height: CGFloat
            if ratio > 1 {
                height = leadingIconWidth
                width = leadingIconWidth / ratio
            } else {
                width = leadingIconWidth
                height = ratio * width
            }

            make.size.equalTo(CGSize(width: width, height: height))
        }

        return imageView
    }

    private var leadingIconWidth: CGFloat {
        scaledMetric(small: 12, medium: 16, large: 24)
    }

    private var leadingIconCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return resolvedGlassCornerRadius(
                compact: scaledMetric(small: 3, medium: 3.5, large: 5),
                standard: scaledMetric(small: 4.5, medium: 5.5, large: 7.5),
                capsule: scaledMetric(small: 7, medium: 8.5, large: 12)
            )
        }
        return scaledMetric(small: 2, medium: 3, large: 4)
    }

    @available(macOS 26.0, *)
    func renderCapsuleGlyphPill(_ labelName: String) -> NSView {
        let fontSize: CGFloat
        let fontWidth: NSFont.Width
        if labelName.count >= 3 {
            fontSize = scaledMetric(small: 8.5, medium: 10.5, large: 15.5)
            fontWidth = .compressed
        } else if labelName.count == 2 && labelName.condensedHorizontalScale == 1.0 {
            fontSize = scaledMetric(small: 10.5, medium: 13.5, large: 20)
            fontWidth = .condensed
        } else if labelName.count > 1 {
            fontSize = scaledMetric(small: 9.5, medium: 12, large: 17.5)
            fontWidth = .condensed
        } else {
            fontSize = scaledMetric(small: 11, medium: 14, large: 21)
            fontWidth = .standard
        }

        let glyphView = OpticalGlyphView(
            text: labelName,
            font: .systemFont(ofSize: fontSize, weight: .medium, width: fontWidth),
            textColor: textColor ?? .labelColor,
            horizontalScale: labelName.condensedHorizontalScale
        )

        return renderCapsulePill(glyphView: glyphView)
    }

    @available(macOS 26.0, *)
    func renderCapsuleImagePill(_ glyphImage: NSImage) -> NSView {
        let maxHeight = scaledMetric(small: 10.5, medium: 13.5, large: 20)
        let maxWidth = scaledMetric(small: 15, medium: 20, large: 30)
        let fittedSize = Self.aspectFitSize(glyphImage.size, maxSize: CGSize(width: maxWidth, height: maxHeight))

        let imageView = NSImageView(image: glyphImage)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.contentTintColor = textColor
        imageView.snp.makeConstraints { make in
            make.size.equalTo(fittedSize)
        }

        return renderCapsulePill(glyphView: imageView)
    }

    @available(macOS 26.0, *)
    private func renderCapsulePill(glyphView: NSView) -> NSView {
        let pillHeight = scaledMetric(small: 18, medium: 24, large: 36)
        let minWidth = scaledMetric(small: 24, medium: 32, large: 48)
        let horizontalInset = scaledMetric(small: 4, medium: 5, large: 7)

        let content: NSView
        if showsCapsLock {
            let stackView = NSStackView(views: withCapsLockPrefix([glyphView]))
            stackView.spacing = contentSpacing
            stackView.alignment = .centerY
            content = stackView
        } else {
            content = glyphView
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
            cornerRadius: resolvedGlassCornerRadius(
                compact: scaledMetric(small: 4, medium: 5.5, large: 8),
                standard: scaledMetric(small: 6.5, medium: 8.5, large: 12.5),
                capsule: pillHeight / 2
            ),
            content: wrapper,
            insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        )
    }

    @available(macOS 26.0, *)
    private func makeModernIconBadge(_ labelName: String) -> NSView {
        let badgeSize = modernIconBadgeSize
        let fontSize: CGFloat
        if labelName.count == 1 {
            fontSize = scaledMetric(small: 10, medium: 12, large: 17)
        } else if labelName.count == 2 && labelName.condensedHorizontalScale == 1.0 {
            fontSize = scaledMetric(small: 9.5, medium: 11.5, large: 16.5)
        } else {
            fontSize = scaledMetric(small: 8.5, medium: 10, large: 14)
        }

        let fontWidth: NSFont.Width = labelName.count >= 3
            ? .compressed
            : (labelName.count > 1 ? .condensed : .standard)

        let badgeView = CutoutGlyphBadgeView(
            text: labelName,
            font: .systemFont(ofSize: fontSize, weight: .semibold, width: fontWidth),
            horizontalScale: labelName.condensedHorizontalScale,
            fillColor: textColor ?? .labelColor,
            cornerRadius: leadingIconCornerRadius
        )

        badgeView.snp.makeConstraints { make in
            make.size.equalTo(badgeSize)
        }

        return badgeView
    }

    @available(macOS 26.0, *)
    func makeModernIconBadge(glyphImage: NSImage) -> NSView {
        let badgeSize = modernIconBadgeSize
        let badgeView = CutoutGlyphBadgeView(
            image: glyphImage,
            fillColor: textColor ?? .labelColor,
            cornerRadius: leadingIconCornerRadius
        )

        badgeView.snp.makeConstraints { make in
            make.size.equalTo(badgeSize)
        }

        return badgeView
    }

    private var modernIconBadgeSize: CGSize {
        CGSize(
            width: scaledMetric(small: 19, medium: 23, large: 32),
            height: scaledMetric(small: 14, medium: 17, large: 24)
        )
    }

    private static func aspectFitSize(_ size: CGSize, maxSize: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else {
            let side = min(maxSize.width, maxSize.height)
            return CGSize(width: side, height: side)
        }
        let scale = min(maxSize.width / size.width, maxSize.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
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
            let glassView = IndicatorGlassView()
            glassView.style = glassStyle.nsStyle
            glassView.cornerRadius = cornerRadius
            glassView.appearance = appearance
            glassView.resolveTint = resolvedGlassTintColor
            if glassView.responds(to: NSSelectorFromString("set_subduedState:")) {
                glassView.setValue(alwaysActiveGlass ? 0 : 1, forKey: "_subduedState")
            }
            // Keep NSGlassEffectView opaque at the view-layer level so optical refraction
            // never alpha-composites a second unrefracted background layer through it.
            glassView.alphaValue = 1.0

            let contentContainer = NSView()
            contentContainer.alphaValue = resolvedAlpha
            contentContainer.addSubview(content)
            content.snp.makeConstraints { make in
                make.edges.equalToSuperview().inset(insets)
            }

            glassView.contentView = contentContainer
            return glassView
        }

        let containerView = getContainerView()
        containerView.alphaValue = resolvedAlpha
        containerView.layer?.cornerRadius = cornerRadius
        containerView.addSubview(content)
        content.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(insets)
        }
        return containerView
    }

    @available(macOS 26.0, *)
    private func resolvedGlassTintColor(for targetAppearance: NSAppearance) -> NSColor? {
        let tintStrength = CGFloat(min(max(glassTint, 0.0), 1.0))
        let color = bgColor
        var resolvedTint: NSColor?
        targetAppearance.performAsCurrentDrawingAppearance {
            let isDark = targetAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let defaultColor = NSColor(isDark ? IndicatorColor.background.dark : IndicatorColor.background.light)

            let srgbColor = color?.usingColorSpace(.sRGB)
            let matchesDefault: Bool
            if let srgbColor, let target = defaultColor.usingColorSpace(.sRGB) {
                matchesDefault = abs(srgbColor.redComponent - target.redComponent) < 0.02
                    && abs(srgbColor.greenComponent - target.greenComponent) < 0.02
                    && abs(srgbColor.blueComponent - target.blueComponent) < 0.02
                    && abs(srgbColor.alphaComponent - target.alphaComponent) < 0.5 / 255
            } else {
                matchesDefault = color == nil
            }

            if matchesDefault {
                guard tintStrength > 0.005 else {
                    resolvedTint = nil
                    return
                }
                let neutralTint = defaultColor.usingColorSpace(.sRGB) ?? defaultColor
                resolvedTint = neutralTint.withAlphaComponent(tintStrength * 0.65 * resolvedAlpha)
                return
            }

            if let tint = srgbColor ?? color {
                let tintAlpha = (0.18 + tintStrength * 0.60) * min(tint.alphaComponent, 1.0) * resolvedAlpha
                resolvedTint = tint.withAlphaComponent(tintAlpha)
            }
        }

        return resolvedTint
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

@available(macOS 26.0, *)
private final class IndicatorGlassView: NSGlassEffectView {
    var resolveTint: ((NSAppearance) -> NSColor?)? {
        didSet { tintColor = resolveTint?(effectiveAppearance) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tintColor = resolveTint?(effectiveAppearance)
    }
}

private final class CutoutGlyphBadgeView: NSView {
    private enum Content {
        case text(String, NSFont, CGFloat)
        case image(NSImage)
    }

    private let content: Content
    private let fillColor: NSColor
    private let cornerRadius: CGFloat

    init(text: String, font: NSFont, horizontalScale: CGFloat = 1.0, fillColor: NSColor, cornerRadius: CGFloat) {
        self.content = .text(text, font, horizontalScale)
        self.fillColor = fillColor
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
    }

    init(image: NSImage, fillColor: NSColor, cornerRadius: CGFloat) {
        self.content = .image(image)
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
        guard bounds.width > 0, bounds.height > 0,
              let context = NSGraphicsContext.current?.cgContext
        else { return }

        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)

        let radius = min(max(cornerRadius, 0), min(bounds.width, bounds.height) / 2)
        let path = CGPath(
            roundedRect: bounds,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
        context.addPath(path)
        context.setFillColor(fillColor.cgColor)
        context.fillPath()

        context.setBlendMode(.destinationOut)

        switch content {
        case let .text(text, font, horizontalScale):
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black,
            ]
            context.textMatrix = .identity
            var attrString = NSAttributedString(string: text, attributes: attributes)
            var line = CTLineCreateWithAttributedString(attrString)
            var imageBounds = CTLineGetImageBounds(line, context)
            let maxWidth = bounds.width * 0.84
            let renderedWidth = imageBounds.width * horizontalScale
            if !imageBounds.isEmpty, renderedWidth > maxWidth {
                let scaledSize = max(5, font.pointSize * (maxWidth / renderedWidth))
                let scaledFont = NSFont(descriptor: font.fontDescriptor, size: scaledSize)
                    ?? NSFont.systemFont(ofSize: scaledSize, weight: .semibold)
                attrString = NSAttributedString(
                    string: text,
                    attributes: [
                        .font: scaledFont,
                        .foregroundColor: NSColor.black,
                    ]
                )
                line = CTLineCreateWithAttributedString(attrString)
                imageBounds = CTLineGetImageBounds(line, context)
            }
            let drawOrigin: CGPoint
            if !imageBounds.isEmpty {
                drawOrigin = CGPoint(
                    x: bounds.midX - imageBounds.midX,
                    y: bounds.midY - imageBounds.midY
                )
            } else {
                let textSize = attrString.size()
                drawOrigin = CGPoint(
                    x: (bounds.width - textSize.width) / 2,
                    y: (bounds.height - textSize.height) / 2
                )
            }
            context.saveGState()
            if horizontalScale != 1.0 {
                context.translateBy(x: bounds.midX, y: 0)
                context.scaleBy(x: horizontalScale, y: 1.0)
                context.translateBy(x: -bounds.midX, y: 0)
            }
            context.textMatrix = .identity
            context.textPosition = drawOrigin
            CTLineDraw(line, context)
            context.restoreGState()
        case let .image(image):
            let maxWidth = bounds.width * 0.68
            let maxHeight = bounds.height * 0.68
            let imgSize = image.size
            let targetSize: CGSize
            if imgSize.width > 0, imgSize.height > 0 {
                let scale = min(maxWidth / imgSize.width, maxHeight / imgSize.height)
                targetSize = CGSize(width: imgSize.width * scale, height: imgSize.height * scale)
            } else {
                let side = min(maxWidth, maxHeight)
                targetSize = CGSize(width: side, height: side)
            }
            let targetRect = CGRect(
                x: (bounds.width - targetSize.width) / 2,
                y: (bounds.height - targetSize.height) / 2,
                width: targetSize.width,
                height: targetSize.height
            )
            image.draw(in: targetRect, from: .zero, operation: .destinationOut, fraction: 1.0)
        }

        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// Draws text optically centered using CoreText ink bounds, eliminating the
/// descender offset and extra horizontal padding introduced by `NSTextField`.
private final class OpticalGlyphView: NSView {
    private let text: String
    private let font: NSFont
    private let textColor: NSColor
    private let horizontalScale: CGFloat

    init(text: String, font: NSFont, textColor: NSColor, horizontalScale: CGFloat = 1.0) {
        self.text = text
        self.font = font
        self.textColor = textColor
        self.horizontalScale = horizontalScale
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override var intrinsicContentSize: NSSize {
        let attrString = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
            ]
        )
        let line = CTLineCreateWithAttributedString(attrString)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        if !glyphBounds.isEmpty {
            return NSSize(width: ceil(glyphBounds.width * horizontalScale), height: ceil(glyphBounds.height))
        }
        let fallback = attrString.size()
        return NSSize(width: ceil(fallback.width * horizontalScale), height: ceil(fallback.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0,
              let context = NSGraphicsContext.current?.cgContext
        else { return }

        let attrString = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
            ]
        )
        let line = CTLineCreateWithAttributedString(attrString)
        context.textMatrix = .identity
        let imageBounds = CTLineGetImageBounds(line, context)
        let drawOrigin: CGPoint
        if !imageBounds.isEmpty {
            drawOrigin = CGPoint(
                x: bounds.midX - imageBounds.midX,
                y: bounds.midY - imageBounds.midY
            )
        } else {
            let textSize = attrString.size()
            drawOrigin = CGPoint(
                x: (bounds.width - textSize.width) / 2,
                y: (bounds.height - textSize.height) / 2
            )
        }

        context.saveGState()
        if horizontalScale != 1.0 {
            context.translateBy(x: bounds.midX, y: 0)
            context.scaleBy(x: horizontalScale, y: 1.0)
            context.translateBy(x: -bounds.midX, y: 0)
        }
        context.textMatrix = .identity
        context.textPosition = drawOrigin
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

@available(macOS 26.0, *)
final class LiquidGlassIndicatorGroupView: NSView {
    let glassContainer = NSGlassEffectContainerView()
    let mainPill: NSView
    let capsLockPill: NSView

    private var capsLockLeadingConstraint: NSLayoutConstraint!
    private let pillSpacing: CGFloat
    private let capsLockDiameter: CGFloat
    private let restingContainerSpacing: CGFloat
    private let mergeContainerSpacing: CGFloat
    private let contentAlpha: CGFloat
    private(set) var isCapsLockMerged = false

    init(
        mainPill: NSView,
        capsLockPill: NSView,
        spacing: CGFloat,
        capsLockDiameter: CGFloat,
        capsLockGlassStyle: IndicatorCapsLockGlassStyle,
        contentAlpha: CGFloat = 1.0
    ) {
        self.mainPill = mainPill
        self.capsLockPill = capsLockPill
        self.pillSpacing = spacing
        self.capsLockDiameter = capsLockDiameter
        self.contentAlpha = contentAlpha
        let mergeSpacing = max(16, capsLockDiameter * 0.75)
        self.mergeContainerSpacing = mergeSpacing
        self.restingContainerSpacing = capsLockGlassStyle == .connected ? mergeSpacing : 0
        super.init(frame: .zero)

        glassContainer.spacing = restingContainerSpacing

        let contentView = NSView()
        contentView.addSubview(capsLockPill)
        contentView.addSubview(mainPill)

        mainPill.translatesAutoresizingMaskIntoConstraints = false
        capsLockPill.translatesAutoresizingMaskIntoConstraints = false

        capsLockLeadingConstraint = capsLockPill.leadingAnchor.constraint(
            equalTo: mainPill.trailingAnchor,
            constant: spacing
        )

        NSLayoutConstraint.activate([
            mainPill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mainPill.topAnchor.constraint(equalTo: contentView.topAnchor),
            mainPill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            mainPill.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),

            capsLockPill.centerYAnchor.constraint(equalTo: mainPill.centerYAnchor),
            capsLockLeadingConstraint,
            capsLockPill.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
        ])

        glassContainer.contentView = contentView
        addSubview(glassContainer)
        glassContainer.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override var fittingSize: NSSize {
        let mainSize = mainPill.fittingSize
        let capsSize = capsLockPill.fittingSize
        let width = mainSize.width + pillSpacing + capsSize.width
        let height = max(mainSize.height, capsSize.height)
        return NSSize(width: width, height: height)
    }

    func animateSeparateCapsLockIn() {
        isCapsLockMerged = false
        if glassContainer.spacing < mergeContainerSpacing {
            glassContainer.spacing = mergeContainerSpacing
        }
        capsLockPill.isHidden = false
        capsLockLeadingConstraint.constant = -capsLockDiameter
        (capsLockPill as? NSGlassEffectView)?.contentView?.alphaValue = 0
        layoutSubtreeIfNeeded()

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            context.allowsImplicitAnimation = true
            self.capsLockLeadingConstraint.animator().constant = self.pillSpacing
            (self.capsLockPill as? NSGlassEffectView)?.contentView?.animator().alphaValue = self.contentAlpha
        }, completionHandler: { [weak self] in
            guard let self else { return }
            if self.glassContainer.spacing != self.restingContainerSpacing {
                self.glassContainer.spacing = self.restingContainerSpacing
            }
        })
    }

    func animateMergeCapsLockOut(completion: @escaping () -> Void) {
        guard !isCapsLockMerged else {
            completion()
            return
        }
        isCapsLockMerged = true
        if glassContainer.spacing < mergeContainerSpacing {
            glassContainer.spacing = mergeContainerSpacing
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)
            context.allowsImplicitAnimation = true
            self.capsLockLeadingConstraint.animator().constant = -self.capsLockDiameter
            (self.capsLockPill as? NSGlassEffectView)?.contentView?.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.capsLockPill.isHidden = true
            completion()
        })
    }
}
