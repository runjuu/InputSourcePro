import AppKit
import CoreText
import SwiftUI

struct PickerItem: Equatable, Identifiable {
    static var mixed: PickerItem { PickerItem(id: "mixed", title: "Mixed".i18n(), toolTip: nil) }
    static var empty: PickerItem { PickerItem(id: "", title: "None".i18n(), toolTip: nil) }

    let id: String
    let title: String
    let toolTip: String?
}

struct PopUpButtonPicker<Item: Equatable>: NSViewRepresentable {
    final class Coordinator: NSObject {
        var parent: PopUpButtonPicker
        var lastWidth: CGFloat?
        var hasWidthConstraint = false
        var lastItems: [Item] = []
        var lastTitles: [String] = []
        var lastEnabledStates: [Bool] = []
        var lastToolTips: [String?] = []
        var lastImages: [NSImage?] = []

        init(parent: PopUpButtonPicker) {
            self.parent = parent
        }

        @IBAction
        func selectItem(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard lastItems.indices.contains(index) else { return }
            parent.onSelect(lastItems[index])
        }
    }

    let accessibilityLabel: String
    let items: [Item]
    var width: CGFloat? = nil
    var allowCompression: Bool = true
    var isItemEnabled: (Item) -> Bool = { _ in true }
    let isItemSelected: (Item) -> Bool
    let getTitle: (Item) -> String
    var getImage: (Item) -> NSImage? = { _ in nil }
    let getToolTip: (Item) -> String?
    let onSelect: (Item) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Self.Context) -> NSPopUpButton {
        let popUpButton = NSPopUpButton(frame: .zero, pullsDown: false)
        popUpButton.cell = SpacedPopUpButtonCell(textCell: "", pullsDown: false)
        popUpButton.autoenablesItems = false
        popUpButton.isEnabled = context.environment.isEnabled
        popUpButton.target = context.coordinator
        popUpButton.action = #selector(Coordinator.selectItem(_:))

        popUpButton.setContentHuggingPriority(.required, for: .vertical)

        if let width = width {
            context.coordinator.lastWidth = width
            context.coordinator.hasWidthConstraint = true
            popUpButton.snp.makeConstraints { make in
                make.width.equalTo(width)
            }
        } else if allowCompression {
            popUpButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            popUpButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
            popUpButton.lineBreakMode = .byTruncatingTail
        } else {
            popUpButton.setContentCompressionResistancePriority(.required, for: .horizontal)
            popUpButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }

        return popUpButton
    }

    func updateNSView(_ popUpButton: NSPopUpButton, context: Self.Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        popUpButton.isEnabled = context.environment.isEnabled
        popUpButton.cell?.setAccessibilityLabel(accessibilityLabel)

        if coordinator.lastWidth != width {
            coordinator.lastWidth = width
            if let width = width {
                coordinator.hasWidthConstraint = true
                popUpButton.snp.remakeConstraints { make in
                    make.width.equalTo(width)
                }
            } else if coordinator.hasWidthConstraint {
                coordinator.hasWidthConstraint = false
                popUpButton.snp.removeConstraints()
            }
        }

        let titles = items.map(getTitle)
        let enabledStates = items.map(isItemEnabled)
        let toolTips = items.map(getToolTip)
        let images = items.map(getImage)

        let imagesUnchanged = images.count == coordinator.lastImages.count
            && zip(images, coordinator.lastImages).allSatisfy { $0 === $1 }

        let needsMenuRebuild = coordinator.lastItems != items
            || coordinator.lastTitles != titles
            || coordinator.lastEnabledStates != enabledStates
            || coordinator.lastToolTips != toolTips
            || !imagesUnchanged

        if needsMenuRebuild {
            coordinator.lastItems = items
            coordinator.lastTitles = titles
            coordinator.lastEnabledStates = enabledStates
            coordinator.lastToolTips = toolTips
            coordinator.lastImages = images

            popUpButton.removeAllItems()

            for index in items.indices {
                let menuItem = NSMenuItem()

                // in order for this to work, autoenablesItems must be set to false
                menuItem.isEnabled = enabledStates[index]
                menuItem.title = titles[index]
                menuItem.image = images[index]
                if #available(macOS 26.0, *),
                   menuItem.image != nil,
                   menuItem.responds(to: NSSelectorFromString("setPreferredImageVisibility:"))
                {
                    menuItem.setValue(1, forKey: "preferredImageVisibility")
                }
                menuItem.toolTip = toolTips[index]

                popUpButton.menu?.addItem(menuItem)
            }
        }

        if let selectedIndex = items.firstIndex(where: isItemSelected),
           popUpButton.indexOfSelectedItem != selectedIndex
        {
            popUpButton.selectItem(at: selectedIndex)
        }
    }
}

extension PopUpButtonPicker where Item == PickerItem {
    init(
        accessibilityLabel: String, inputSourceIDs: [String?],
        width: CGFloat? = nil, onSelect: @escaping (PickerItem) -> Void
    ) {
        let sources = InputSource.sources
        let empty = PickerItem.empty
        let mixed = PickerItem.mixed
        let resolvedIDs = Set(inputSourceIDs.map { id in
            guard let id, !id.isEmpty else { return empty.id }
            return InputSource.resolvePersistedIdentifier(id, in: sources)?.persistentIdentifier ?? empty.id
        })
        let selectedID = resolvedIDs.count > 1 ? mixed.id : resolvedIDs.first ?? empty.id
        let items = (resolvedIDs.count > 1 ? [mixed, empty] : [empty]) + sources.map {
            PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
        }

        self.init(
            accessibilityLabel: accessibilityLabel,
            items: items,
            width: width,
            isItemEnabled: { $0.id != mixed.id },
            isItemSelected: { $0.id == selectedID },
            getTitle: { $0.title },
            getImage: { InputSource.menuIconImage(forPersistentId: $0.id, in: sources) },
            getToolTip: { $0.toolTip },
            onSelect: onSelect
        )
    }
}

extension InputSource {
    @MainActor
    private static var menuIconCache: [String: NSImage] = [:]

    @MainActor
    static func menuIconImage(forPersistentId id: String?, in sources: [InputSource]? = nil, height: CGFloat = 14) -> NSImage? {
        guard let id, !id.isEmpty, id != PickerItem.mixed.id,
              let source = (sources ?? Self.sources).first(where: { $0.persistentIdentifier == id || $0.id == id })
        else { return nil }

        if #available(macOS 26.0, *),
           let label = source.getSystemLabelName()
        {
            let cacheKey = "v26|\(id)|\(Int(round(height * 10)))|\(label)"
            if let cached = menuIconCache[cacheKey] {
                return cached
            }
            let size = NSSize(width: round(height * 1.35), height: height)
            let image = NSImage(size: size, flipped: false) { bounds in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.saveGState()
                context.beginTransparencyLayer(auxiliaryInfo: nil)

                let path = CGPath(
                    roundedRect: bounds,
                    cornerWidth: height * 0.32,
                    cornerHeight: height * 0.32,
                    transform: nil
                )
                context.addPath(path)
                context.setFillColor(NSColor.black.cgColor)
                context.fillPath()

                context.setBlendMode(.destinationOut)

                var fontSize: CGFloat
                if label.count == 1 {
                    fontSize = height * 0.7
                } else if label.count == 2 && label.condensedHorizontalScale == 1.0 {
                    fontSize = height * 0.68
                } else {
                    fontSize = height * 0.58
                }
                let fontWidth: NSFont.Width = label.count >= 3
                    ? .compressed
                    : (label.count > 1 ? .condensed : .standard)
                let horizontalScale = label.condensedHorizontalScale
                context.textMatrix = .identity
                var attrString = NSAttributedString(
                    string: label,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold, width: fontWidth),
                        .foregroundColor: NSColor.black,
                    ]
                )
                var line = CTLineCreateWithAttributedString(attrString)
                var imageBounds = CTLineGetImageBounds(line, context)
                let maxWidth = bounds.width * 0.84
                let renderedWidth = imageBounds.width * horizontalScale
                if !imageBounds.isEmpty, renderedWidth > maxWidth {
                    fontSize = max(5, fontSize * (maxWidth / renderedWidth))
                    attrString = NSAttributedString(
                        string: label,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold, width: fontWidth),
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

                context.endTransparencyLayer()
                context.restoreGState()
                return true
            }
            image.isTemplate = true
            menuIconCache[cacheKey] = image
            return image
        } else if #available(macOS 26.0, *),
                  let cutoutGlyph = source.extractedBadgeGlyph
        {
            let cacheKey = "v26-glyph|\(id)|\(Int(round(height * 10)))"
            if let cached = menuIconCache[cacheKey] {
                return cached
            }
            let size = NSSize(width: round(height * 1.35), height: height)
            let image = NSImage(size: size, flipped: false) { bounds in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.saveGState()
                context.beginTransparencyLayer(auxiliaryInfo: nil)

                let path = CGPath(
                    roundedRect: bounds,
                    cornerWidth: height * 0.32,
                    cornerHeight: height * 0.32,
                    transform: nil
                )
                context.addPath(path)
                context.setFillColor(NSColor.black.cgColor)
                context.fillPath()

                let maxWidth = bounds.width * 0.68
                let maxHeight = bounds.height * 0.68
                let glyphSize = cutoutGlyph.size
                let targetSize: NSSize
                if glyphSize.width > 0, glyphSize.height > 0 {
                    let scale = min(maxWidth / glyphSize.width, maxHeight / glyphSize.height)
                    targetSize = NSSize(width: glyphSize.width * scale, height: glyphSize.height * scale)
                } else {
                    let side = min(maxWidth, maxHeight)
                    targetSize = NSSize(width: side, height: side)
                }
                let targetRect = NSRect(
                    x: (bounds.width - targetSize.width) / 2,
                    y: (bounds.height - targetSize.height) / 2,
                    width: targetSize.width,
                    height: targetSize.height
                )
                cutoutGlyph.draw(in: targetRect, from: .zero, operation: .destinationOut, fraction: 1.0)

                context.endTransparencyLayer()
                context.restoreGState()
                return true
            }
            image.isTemplate = true
            menuIconCache[cacheKey] = image
            return image
        }

        guard let icon = source.icon else { return nil }
        let cacheKey = "legacy|\(id)|\(Int(round(height * 10)))"
        if let cached = menuIconCache[cacheKey] {
            return cached
        }
        let targetSize = NSSize(width: height, height: height)
        let resized = NSImage(size: targetSize, flipped: false) { bounds in
            icon.draw(
                in: bounds,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            return true
        }
        resized.isTemplate = icon.isTemplate
        menuIconCache[cacheKey] = resized
        return resized
    }
}

private final class SpacedPopUpButtonCell: NSPopUpButtonCell {
    private let extraImageTitleSpacing: CGFloat = 3.5

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        guard image != nil else {
            return super.drawTitle(title, withFrame: frame, in: controlView)
        }
        var adjustedFrame = frame
        adjustedFrame.origin.x += extraImageTitleSpacing
        let maxAvailableWidth = max(0, controlView.bounds.maxX - adjustedFrame.origin.x - 24)
        adjustedFrame.size.width = min(frame.width, maxAvailableWidth)
        return super.drawTitle(title, withFrame: adjustedFrame, in: controlView)
    }

    override func cellSize(forBounds rect: NSRect) -> NSSize {
        var size = super.cellSize(forBounds: rect)
        if image != nil {
            size.width += extraImageTitleSpacing
        }
        return size
    }
}
