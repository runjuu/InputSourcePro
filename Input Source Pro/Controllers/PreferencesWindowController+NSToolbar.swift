import AppKit
import SwiftUI

extension NSToolbarItem.Identifier {
    static let rulesListTrackingSeparator = NSToolbarItem.Identifier("RulesListTrackingSeparator")
    static let browserAddressBarKeyboard = NSToolbarItem.Identifier("BrowserAddressBarKeyboard")
    static let browserToggles = NSToolbarItem.Identifier("BrowserToggles")
    static let terminalToggles = NSToolbarItem.Identifier("TerminalToggles")
    static let terminalControlHelp = NSToolbarItem.Identifier("TerminalControlHelp")
}

extension PreferencesWindowController: NSSharingServicePickerToolbarItemDelegate {
    func items(for _: NSSharingServicePickerToolbarItem) -> [Any] {
        // Compose an array of items that are sharable such as text, URLs, etc.
        // depending on the context of your application (i.e. what the user
        // current has selected in the app and/or they tab they're in).
        let sharableItems = [URL(string: "https://inputsource.pro/")!] as [Any]

        return sharableItems
    }
}

extension PreferencesWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        if #available(macOS 11.0, *) {
            return [.sidebarTrackingSeparator]
        }
        return []
    }

    func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        var ids: [NSToolbarItem.Identifier] = [
            .flexibleSpace,
            .browserAddressBarKeyboard,
            .browserToggles,
            .terminalToggles,
            .terminalControlHelp,
            .toolbarShareButtonItem,
        ]
        if #available(macOS 11.0, *) {
            ids.insert(.sidebarTrackingSeparator, at: 0)
            ids.insert(.rulesListTrackingSeparator, at: 1)
        }
        return ids
    }

    func toolbar(
        _: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar _: Bool
    ) -> NSToolbarItem? {
        if #available(macOS 11.0, *), itemIdentifier == .rulesListTrackingSeparator {
            return NSTrackingSeparatorToolbarItem(
                identifier: itemIdentifier,
                splitView: splitViewController.splitView,
                dividerIndex: 1
            )
        }

        if itemIdentifier == NSToolbarItem.Identifier.toolbarShareButtonItem {
            let shareItem = NSSharingServicePickerToolbarItem(itemIdentifier: itemIdentifier)

            shareItem.label = "Share".i18n()
            shareItem.paletteLabel = "Share".i18n()
            shareItem.toolTip = "Share".i18n()
            shareItem.delegate = self

            if #available(macOS 11.0, *) {
                shareItem.menuFormRepresentation?.image = NSImage(
                    systemSymbolName: "square.and.arrow.up",
                    accessibilityDescription: "Share".i18n()
                )
            }

            return shareItem
        }

        if itemIdentifier == .browserAddressBarKeyboard {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let title = "Default Keyboard for Address Bar".i18n()
            item.isBordered = true
            item.label = title
            item.paletteLabel = title
            item.image = NSImage(
                systemSymbolName: "keyboard",
                accessibilityDescription: title
            )
            item.toolTip = title
            item.target = self
            item.action = #selector(toggleBrowserAddressBarPopover(_:))
            return item
        }

        if itemIdentifier == .browserToggles {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let title = "Supported Browsers".i18n()
            item.isBordered = true
            item.label = title
            item.paletteLabel = title
            item.image = NSImage(
                systemSymbolName: "safari",
                accessibilityDescription: title
            )
            item.toolTip = title
            item.target = self
            item.action = #selector(toggleBrowserTogglesPopover(_:))
            return item
        }

        if itemIdentifier == .terminalToggles {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let title = "Supported Terminals".i18n()
            item.isBordered = true
            item.label = title
            item.paletteLabel = title
            item.image = NSImage(
                systemSymbolName: "terminal",
                accessibilityDescription: title
            )
            item.toolTip = title
            item.target = self
            item.action = #selector(toggleTerminalTogglesPopover(_:))
            return item
        }

        if itemIdentifier == .terminalControlHelp {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let title = "Terminal Control Help".i18n()
            item.isBordered = true
            item.label = title
            item.paletteLabel = title
            item.image = NSImage(
                systemSymbolName: "questionmark.circle",
                accessibilityDescription: title
            )
            item.toolTip = title
            item.target = self
            item.action = #selector(toggleTerminalHelpPopover(_:))
            return item
        }

        return nil
    }

    @objc private func toggleBrowserAddressBarPopover(_ sender: NSToolbarItem) {
        togglePopover(
            for: sender,
            identifier: .browserAddressBarKeyboard,
            content: BrowserAddressBarPopoverView()
                .environmentObject(preferencesVM)
                .environmentObject(permissionsVM)
        )
    }

    @objc private func toggleBrowserTogglesPopover(_ sender: NSToolbarItem) {
        togglePopover(
            for: sender,
            identifier: .browserToggles,
            content: BrowserTogglesPopoverView()
                .environmentObject(preferencesVM)
                .environmentObject(permissionsVM)
                .environmentObject(rulesSelection)
        )
    }

    @objc private func toggleTerminalTogglesPopover(_ sender: NSToolbarItem) {
        togglePopover(
            for: sender,
            identifier: .terminalToggles,
            content: TerminalTogglesPopoverView()
                .environmentObject(preferencesVM)
        )
    }

    @objc private func toggleTerminalHelpPopover(_ sender: NSToolbarItem) {
        togglePopover(
            for: sender,
            identifier: .terminalControlHelp,
            content: TerminalProgramControlHelpView()
        )
    }

    private func togglePopover<Content: View>(
        for item: NSToolbarItem,
        identifier: NSToolbarItem.Identifier,
        content: Content
    ) {
        if activePopover?.isShown == true, activePopoverIdentifier == identifier {
            activePopover?.performClose(nil)
            return
        }

        activePopover?.performClose(nil)

        let hostingController = NSHostingController(rootView: content)
        let popover = NSPopover()
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = .preferredContentSize
        } else {
            popover.contentSize = hostingController.view.fittingSize
        }

        popover.animates = true
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = hostingController
        activePopover = popover
        activePopoverIdentifier = identifier

        if #available(macOS 14.0, *) {
            popover.show(relativeTo: item)
        } else if let contentView = window?.contentView {
            popover.show(
                relativeTo: NSRect(x: contentView.bounds.maxX - 40, y: contentView.bounds.maxY - 4, width: 1, height: 1),
                of: contentView,
                preferredEdge: .minY
            )
        }
    }
}

extension PreferencesWindowController: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === activePopover else { return }
        activePopover = nil
        activePopoverIdentifier = nil
    }
}

extension PreferencesWindowController: NSToolbarItemValidation {
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case .toolbarShareButtonItem,
             .browserAddressBarKeyboard,
             .browserToggles,
             .terminalToggles,
             .terminalControlHelp:
            return true
        default:
            return false
        }
    }
}
