import AppKit
import SwiftUI

extension NSToolbarItem.Identifier {
    static let rulesListTrackingSeparator = NSToolbarItem.Identifier("RulesListTrackingSeparator")
    static let rulesSearch = NSToolbarItem.Identifier("RulesSearch")
    static let rulesSearchButton = NSToolbarItem.Identifier("RulesSearchButton")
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
            .space,
            .rulesSearch,
            .rulesSearchButton,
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

        if itemIdentifier == .rulesSearchButton {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let title = "Find".i18n()
            item.isBordered = true
            item.label = title
            item.paletteLabel = title
            item.target = self
            item.action = #selector(focusRulesSearch(_:))
            rulesSearchButtonItem = item
            updateRulesSearchButtonAppearance(for: navigationVM.selection)
            return item
        }

        if itemIdentifier == .rulesSearch {
            let searchItem = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            searchItem.resignsFirstResponderWithCancel = true
            searchItem.preferredWidthForSearchField = preferredRulesSearchWidth(for: navigationVM.selection)
            searchItem.searchField.delegate = self
            searchItem.searchField.target = self
            searchItem.searchField.action = #selector(clearRulesSearchIfEmpty(_:))
            if Self.supportsNativeCompactSearch {
                configureNativeCompactSearch(searchItem)
            }
            rulesSearchToolbarItem = searchItem
            syncRulesSearchField(for: navigationVM.selection)
            return searchItem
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
                systemSymbolName: "link",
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
            item.toolTip = browserTogglesToolTip()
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
            item.toolTip = terminalTogglesToolTip()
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

    func browserTogglesToolTip() -> String {
        let base = "Supported Browsers".i18n()
        let count = Browser.allCases.filter {
            NSApplication.isBrowserInstalled($0.rawValue) && preferencesVM.isBrowserEnabled($0)
        }.count
        return count > 0 ? "\(base) (\(count))" : base
    }

    func terminalTogglesToolTip() -> String {
        let base = "Supported Terminals".i18n()
        let count = Terminal.allCases.filter {
            $0.isInstalled && preferencesVM.isTerminalEnabled($0)
        }.count
        return count > 0 ? "\(base) (\(count))" : base
    }

    func updateRulesToolbarToolTips() {
        guard let items = window?.toolbar?.items else { return }
        for item in items {
            if item.itemIdentifier == .browserToggles {
                item.toolTip = browserTogglesToolTip()
            } else if item.itemIdentifier == .terminalToggles {
                item.toolTip = terminalTogglesToolTip()
            }
        }
    }

    func presentToolbarPopover(for identifier: NSToolbarItem.Identifier) {
        guard let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == identifier }) else { return }
        if activePopover?.isShown == true, activePopoverIdentifier == identifier {
            return
        }
        switch identifier {
        case .browserToggles:
            toggleBrowserTogglesPopover(item)
        case .terminalToggles:
            toggleTerminalTogglesPopover(item)
        default:
            break
        }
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

extension PreferencesWindowController: NSSearchFieldDelegate {
    private static let setPrefersCompactSearchSelector = NSSelectorFromString("setPrefersCompactRepresentation:")
    private static let setAllowsButtonSearchSelector = NSSelectorFromString("setAllowsButtonRepresentation:")
    private static let setSearchExpandedAnimatedSelector = NSSelectorFromString("_setExpanded:animated:")

    static var supportsNativeCompactSearch: Bool {
        let cls: AnyClass = NSSearchToolbarItem.self
        return cls.instancesRespond(to: setPrefersCompactSearchSelector)
            && cls.instancesRespond(to: setAllowsButtonSearchSelector)
            && cls.instancesRespond(to: setSearchExpandedAnimatedSelector)
    }

    private func configureNativeCompactSearch(_ searchItem: NSSearchToolbarItem) {
        typealias SetBoolFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void

        if searchItem.responds(to: Self.setAllowsButtonSearchSelector),
           let imp = class_getMethodImplementation(type(of: searchItem), Self.setAllowsButtonSearchSelector)
        {
            let fn = unsafeBitCast(imp, to: SetBoolFn.self)
            fn(searchItem, Self.setAllowsButtonSearchSelector, ObjCBool(true))
        }

        if searchItem.responds(to: Self.setPrefersCompactSearchSelector),
           let imp = class_getMethodImplementation(type(of: searchItem), Self.setPrefersCompactSearchSelector)
        {
            let fn = unsafeBitCast(imp, to: SetBoolFn.self)
            fn(searchItem, Self.setPrefersCompactSearchSelector, ObjCBool(true))
        }
    }

    private func setNativeSearchExpanded(_ expanded: Bool, animated: Bool) {
        guard let searchItem = rulesSearchToolbarItem,
              searchItem.responds(to: Self.setSearchExpandedAnimatedSelector),
              let imp = class_getMethodImplementation(type(of: searchItem), Self.setSearchExpandedAnimatedSelector)
        else { return }

        typealias SetExpandedFn = @convention(c) (AnyObject, Selector, ObjCBool, ObjCBool) -> Void
        let fn = unsafeBitCast(imp, to: SetExpandedFn.self)
        fn(searchItem, Self.setSearchExpandedAnimatedSelector, ObjCBool(expanded), ObjCBool(animated))
    }

    @objc func focusRulesSearch(_: Any?) {
        guard isRulesTab(navigationVM.selection) else { return }
        if Self.supportsNativeCompactSearch {
            isRulesSearchActive = true
            updateRulesSearchPreferredWidth()
            setNativeSearchExpanded(true, animated: true)
            DispatchQueue.main.async { [weak self] in
                self?.rulesSearchToolbarItem?.beginSearchInteraction()
            }
            return
        }

        if !isRulesSearchActive {
            isRulesSearchActive = true
            updateToolbarItems(for: navigationVM.selection)
        }
        DispatchQueue.main.async { [weak self] in
            self?.updateRulesSearchPreferredWidth()
            self?.rulesSearchToolbarItem?.beginSearchInteraction()
        }
    }

    func collapseRulesSearchIfNeeded() {
        guard isRulesSearchActive else { return }
        isRulesSearchActive = false
        if Self.supportsNativeCompactSearch {
            rulesSearchToolbarItem?.endSearchInteraction()
            setNativeSearchExpanded(false, animated: true)
            return
        }

        rulesSearchToolbarItem = nil
        updateToolbarItems(for: navigationVM.selection)
    }

    private var isRulesSearchFieldFocused: Bool {
        guard let searchField = rulesSearchToolbarItem?.searchField,
              let firstResponder = window?.firstResponder
        else { return false }

        if firstResponder === searchField {
            return true
        }
        if let editor = searchField.currentEditor(), firstResponder === editor {
            return true
        }
        return false
    }

    func preferredRulesSearchWidth(for nav: NavigationVM.Nav) -> CGFloat {
        let arranged = splitViewController.splitView.arrangedSubviews
        let detailWidth: CGFloat = arranged.count == 3 ? arranged[2].frame.width : 0

        if nav == .appRules {
            if detailWidth > 0 {
                return max(200, ceil(detailWidth))
            }
            return 200
        }

        if detailWidth > 0 {
            return min(200, max(140, floor(detailWidth - 132)))
        }
        return 200
    }

    func updateRulesSearchPreferredWidth() {
        guard let searchItem = rulesSearchToolbarItem else { return }
        searchItem.preferredWidthForSearchField = preferredRulesSearchWidth(for: navigationVM.selection)
    }

    func updateRulesSearchButtonAppearance(for nav: NavigationVM.Nav) {
        guard let item = rulesSearchButtonItem else { return }
        let placeholder: String
        let query: String
        switch nav {
        case .appRules:
            placeholder = "Search Apps".i18n()
            query = rulesSelection.appSearchQuery
        case .browserRules:
            placeholder = "Search Rules".i18n()
            query = rulesSelection.browserSearchQuery
        case .terminalRules:
            placeholder = "Search Rules".i18n()
            query = rulesSelection.terminalSearchQuery
        default:
            return
        }

        let hasActiveQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        item.toolTip = placeholder
        let baseImage = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: placeholder)
        if hasActiveQuery {
            item.image = baseImage?.withSymbolConfiguration(.init(paletteColors: [.controlAccentColor]))
        } else {
            item.image = baseImage
        }
    }

    func syncRulesSearchField(for nav: NavigationVM.Nav) {
        guard let searchField = rulesSearchToolbarItem?.searchField else { return }
        let placeholder: String
        let query: String
        switch nav {
        case .appRules:
            placeholder = "Search Apps".i18n()
            query = rulesSelection.appSearchQuery
        case .browserRules:
            placeholder = "Search Rules".i18n()
            query = rulesSelection.browserSearchQuery
        case .terminalRules:
            placeholder = "Search Rules".i18n()
            query = rulesSelection.terminalSearchQuery
        default:
            return
        }
        searchField.placeholderString = placeholder
        if searchField.stringValue != query {
            searchField.stringValue = query
        }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let searchField = notification.object as? NSSearchField,
              searchField === rulesSearchToolbarItem?.searchField
        else { return }

        isRulesSearchActive = true
        updateRulesSearchPreferredWidth()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let searchField = notification.object as? NSSearchField else { return }
        updateRulesSearchQuery(from: searchField)
    }

    @objc private func clearRulesSearchIfEmpty(_ searchField: NSSearchField) {
        guard searchField.stringValue.isEmpty else { return }
        updateRulesSearchQuery(from: searchField)
    }

    private func updateRulesSearchQuery(from searchField: NSSearchField) {
        guard searchField === rulesSearchToolbarItem?.searchField else { return }

        let text = searchField.stringValue
        switch navigationVM.selection {
        case .appRules:
            if rulesSelection.appSearchQuery != text {
                rulesSelection.appSearchQuery = text
            }
        case .browserRules:
            if rulesSelection.browserSearchQuery != text {
                rulesSelection.browserSearchQuery = text
            }
        case .terminalRules:
            if rulesSelection.terminalSearchQuery != text {
                rulesSelection.terminalSearchQuery = text
            }
        default:
            break
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let searchField = notification.object as? NSSearchField,
              searchField === rulesSearchToolbarItem?.searchField
        else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isRulesSearchFieldFocused else { return }
            self.collapseRulesSearchIfNeeded()
        }
    }

    func control(_ control: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard let searchField = rulesSearchToolbarItem?.searchField,
              control === searchField,
              commandSelector == #selector(NSResponder.cancelOperation(_:)),
              searchField.stringValue.isEmpty
        else { return false }

        window?.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.collapseRulesSearchIfNeeded()
        }
        return true
    }

    private func isRulesTab(_ nav: NavigationVM.Nav) -> Bool {
        nav == .appRules || nav == .browserRules || nav == .terminalRules
    }
}

extension PreferencesWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(focusRulesSearch(_:)) {
            return isRulesTab(navigationVM.selection)
        }
        return true
    }
}

extension PreferencesWindowController: NSToolbarItemValidation {
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case .toolbarShareButtonItem,
             .rulesSearch,
             .rulesSearchButton,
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
