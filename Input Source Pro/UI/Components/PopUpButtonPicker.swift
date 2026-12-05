import AppKit
import SwiftUI

struct PickerItem: Equatable, Identifiable {
    static let mixed = PickerItem(id: "mixed", title: "Mixed", toolTip: nil)
    static var empty: PickerItem { PickerItem(id: "", title: "None".i18n(), toolTip: nil) }

    let id: String
    let title: String
    let toolTip: String?
}

struct PopUpButtonPicker<Item: Equatable>: NSViewRepresentable {
    final class Coordinator: NSObject {
        private let parent: PopUpButtonPicker

        init(parent: PopUpButtonPicker) {
            self.parent = parent
        }

        @IBAction
        func selectItem(_ sender: NSPopUpButton) {
            parent.onSelect(sender.indexOfSelectedItem)
        }
    }

    let items: [Item]
    var width: CGFloat? = nil
    var allowCompression: Bool = true
    var isItemEnabled: (Item) -> Bool = { _ in true }
    let isItemSelected: (Item) -> Bool
    let getTitle: (Item) -> String
    var getImage: (Item) -> NSImage? = { _ in nil }
    let getToolTip: (Item) -> String?
    let onSelect: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Self.Context) -> NSPopUpButton {
        let popUpButton = NSPopUpButton(frame: .zero, pullsDown: false)
        popUpButton.autoenablesItems = false
        popUpButton.target = context.coordinator
        popUpButton.action = #selector(Coordinator.selectItem(_:))

        popUpButton.setContentHuggingPriority(.required, for: .vertical)

        if let width = width {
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

    func updateNSView(_ popUpButton: NSPopUpButton, context _: Self.Context) {
        if let width = width {
            popUpButton.snp.remakeConstraints { make in
                make.width.equalTo(width)
            }
        }

        popUpButton.removeAllItems()

        for item in items {
            let menuItem = NSMenuItem()

            // in order for this to work, autoenablesItems must be set to false
            menuItem.isEnabled = isItemEnabled(item)
            menuItem.title = getTitle(item)
            menuItem.image = getImage(item)
            if menuItem.image != nil,
               menuItem.responds(to: NSSelectorFromString("setPreferredImageVisibility:"))
            {
                menuItem.setValue(1, forKey: "preferredImageVisibility")
            }
            menuItem.toolTip = getToolTip(item)

            popUpButton.menu?.addItem(menuItem)
        }

        if let selectedIndex = items.firstIndex(where: isItemSelected) {
            popUpButton.selectItem(at: selectedIndex)
        }
    }
}

extension InputSource {
    @MainActor
    static func menuIconImage(forPersistentId id: String?, height: CGFloat = 14) -> NSImage? {
        guard let id, !id.isEmpty, id != PickerItem.mixed.id,
              let source = sources.first(where: { $0.persistentIdentifier == id || $0.id == id })
        else { return nil }

        if #available(macOS 26.0, *),
           let label = source.getSystemLabelName()
        {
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

                let fontSize = label.count > 1 ? height * 0.58 : height * 0.7
                let attrString = NSAttributedString(
                    string: label,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                        .foregroundColor: NSColor.black,
                    ]
                )
                let textSize = attrString.size()
                attrString.draw(at: NSPoint(
                    x: (bounds.width - textSize.width) / 2,
                    y: (bounds.height - textSize.height) / 2
                ))

                context.endTransparencyLayer()
                context.restoreGState()
                return true
            }
            image.isTemplate = true
            return image
        }

        guard let icon = source.icon else { return nil }
        let resized = NSImage(size: NSSize(width: height, height: height))
        resized.lockFocus()
        icon.draw(
            in: NSRect(origin: .zero, size: NSSize(width: height, height: height)),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        resized.unlockFocus()
        resized.isTemplate = icon.isTemplate
        return resized
    }
}
