import AppKit
import Combine
import SwiftUI

final class PreferencesSplitViewController: NSSplitViewController {
    var onRulesListWidthChanged: ((CGFloat) -> Void)?

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard splitViewItems.count == 3, splitView.arrangedSubviews.count == 3 else { return }
        onRulesListWidthChanged?(splitView.arrangedSubviews[1].frame.width)
    }

    func restoreRulesListWidth(_ targetWidth: CGFloat) -> CGFloat {
        splitView.layoutSubtreeIfNeeded()
        let list = splitView.arrangedSubviews[1]
        let leadingOffset = splitView.userInterfaceLayoutDirection == .rightToLeft
            ? splitView.bounds.maxX - list.frame.maxX
            : list.frame.minX - splitView.bounds.minX
        splitView.setPosition(leadingOffset + targetWidth, ofDividerAt: 1)
        return list.frame.width
    }
}

@MainActor
class PreferencesWindowController: NSWindowController {
    static let frameAutosaveName = "PreferencesWindow"
    private static let rulesListWidthDefaultsKey = "PreferencesRulesListWidth"

    static func hasSavedWindowFrame(in defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: "NSWindow Frame \(frameAutosaveName)") != nil
    }

    let navigationVM: NavigationVM
    let permissionsVM: PermissionsVM
    let preferencesVM: PreferencesVM
    let indicatorVM: IndicatorVM
    let feedbackVM: FeedbackVM
    let inputSourceVM: InputSourceVM
    let rulesSelection = RulesSelectionState()
    let rulesLayout = RulesLayoutState()
    private let sidebarWidth: CGFloat

    let splitViewController = PreferencesSplitViewController()
    private let sidebarItem: NSSplitViewItem
    private let detailItem: NSSplitViewItem
    private let rulesListItem: NSSplitViewItem
    private let rulesDetailItem: NSSplitViewItem

    var activePopover: NSPopover?
    var activePopoverIdentifier: NSToolbarItem.Identifier?
    var rulesSearchToolbarItem: NSSearchToolbarItem?
    var rulesSearchButtonItem: NSToolbarItem?
    var isRulesSearchActive = false

    private var isUpdatingLayout = false
    private var cancelBag = CancelBag()

    init(
        navigationVM: NavigationVM,
        permissionsVM: PermissionsVM,
        preferencesVM: PreferencesVM,
        indicatorVM: IndicatorVM,
        feedbackVM: FeedbackVM,
        inputSourceVM: InputSourceVM
    ) {
        self.navigationVM = navigationVM
        self.permissionsVM = permissionsVM
        self.preferencesVM = preferencesVM
        self.indicatorVM = indicatorVM
        self.feedbackVM = feedbackVM
        self.inputSourceVM = inputSourceVM

        let sidebarHC = NSHostingController(
            rootView: PreferencesSidebarView()
                .environmentObject(navigationVM)
                .environmentObject(preferencesVM)
                .environmentObject(indicatorVM)
                .environmentObject(permissionsVM)
                .environmentObject(feedbackVM)
                .environmentObject(inputSourceVM)
        )
        let sidebarWidth = Self.preferredSidebarWidth(
            versionText: "\(preferencesVM.versionStr) (\(preferencesVM.buildStr))"
        )
        self.sidebarWidth = sidebarWidth
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHC)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = sidebarWidth
        sidebarItem.maximumThickness = sidebarWidth

        let detailHC = NSHostingController(
            rootView: PreferencesDetailView()
                .environmentObject(navigationVM)
                .environmentObject(preferencesVM)
                .environmentObject(indicatorVM)
                .environmentObject(permissionsVM)
                .environmentObject(feedbackVM)
                .environmentObject(inputSourceVM)
        )
        detailItem = NSSplitViewItem(viewController: detailHC)
        detailItem.minimumThickness = 520

        let rulesListHC = NSHostingController(
            rootView: RulesListColumnView()
                .environmentObject(navigationVM)
                .environmentObject(preferencesVM)
                .environmentObject(indicatorVM)
                .environmentObject(permissionsVM)
                .environmentObject(feedbackVM)
                .environmentObject(inputSourceVM)
                .environmentObject(rulesSelection)
                .environmentObject(rulesLayout)
        )
        rulesListItem = NSSplitViewItem(contentListWithViewController: rulesListHC)
        rulesListItem.canCollapse = false

        let rulesDetailHC = NSHostingController(
            rootView: RulesDetailColumnView()
                .environmentObject(navigationVM)
                .environmentObject(preferencesVM)
                .environmentObject(indicatorVM)
                .environmentObject(permissionsVM)
                .environmentObject(feedbackVM)
                .environmentObject(inputSourceVM)
                .environmentObject(rulesSelection)
        )
        rulesDetailItem = NSSplitViewItem(viewController: rulesDetailHC)

        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(detailItem)

        let window = NSWindow(contentViewController: splitViewController)

        super.init(window: window)

        window.delegate = self

        splitViewController.onRulesListWidthChanged = { [weak self] width in
            guard let self, !self.isUpdatingLayout, width > 0 else { return }
            if abs(self.rulesLayout.rulesListWidth - width) > 0.5 {
                self.rulesLayout.rulesListWidth = width
                UserDefaults.standard.set(Double(width), forKey: Self.rulesListWidthDefaultsKey)
                if self.isRulesSearchActive {
                    self.updateRulesSearchPreferredWidth()
                }
            }
        }

        configureWindow()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func observeRuleTextEdits() {
        var previousValue: String?
        Publishers.Merge(
            NotificationCenter.default.publisher(for: NSControl.textDidBeginEditingNotification),
            NotificationCenter.default.publisher(for: NSControl.textDidChangeNotification)
        )
        .sink { [weak self] note in
            guard let self,
                  self.navigationVM.selection == .browserRules || self.navigationVM.selection == .terminalRules,
                  let field = note.object as? NSTextField,
                  !(field is NSSearchField),
                  field.window?.undoManager === self.preferencesVM.undoManager,
                  let editor = field.currentEditor() as? NSTextView,
                  let fieldHistory = editor.undoManager, fieldHistory !== self.preferencesVM.undoManager
            else { return }

            let began = note.name == NSControl.textDidBeginEditingNotification
            guard began || !editor.hasMarkedText() else { return }
            let text = editor.string
            let saved: String
            if self.navigationVM.selection == .terminalRules {
                let ids = self.rulesSelection.selectedTerminalRuleIds
                guard let rule = self.preferencesVM.terminalRules.first(where: { ids.contains($0.id) }) else { return }
                // AppKit can report typing before the SwiftUI binding saves it and an Undo after the model changes.
                saved = began || text == rule.program
                    ? rule.program : text.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                saved = text
            }
            defer { previousValue = saved }
            guard !began, previousValue != saved else { return }

            // Replaying the field editor’s copy would add a new edit to the window’s Undo history.
            if fieldHistory.isUndoing || fieldHistory.isRedoing {
                DispatchQueue.main.async { [weak field] in
                    guard let editor = field?.currentEditor() as? NSTextView,
                          editor.undoManager === fieldHistory, editor.string == text, !editor.hasMarkedText()
                    else { return }
                    fieldHistory.removeAllActions()
                }
            } else {
                fieldHistory.removeAllActions()
            }
        }
        .store(in: cancelBag)
    }

    private func configureWindow() {
        observeRuleTextEdits()
        window?.title = "Input Source Pro"
        window?.styleMask.insert(.fullSizeContentView)

        let toolbar = NSToolbar(identifier: "PreferencesToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window?.toolbar = toolbar
        window?.toolbarStyle = .unified
        window?.titlebarSeparatorStyle = .automatic

        let requiredMinWidth = sidebarWidth + RuleSplitMetrics.rulesListMinWidth + Self.unifiedRulesDetailMinWidth + 4
        let windowWidth = max(840, ceil(requiredMinWidth))

        window?.minSize = NSSize(width: windowWidth, height: 580)
        window?.maxSize = NSSize(width: windowWidth, height: CGFloat.greatestFiniteMagnitude)
        window?.setContentSize(NSSize(width: windowWidth, height: 640))
        window?.setFrameAutosaveName(Self.frameAutosaveName)

        navigationVM.$selection
            .handleEvents(receiveOutput: { [weak self] nav in
                guard let self else { return }
                let previous = self.navigationVM.selection
                guard previous != nav else { return }
                self.rulesSearchToolbarItem = nil
                guard previous == .browserRules || previous == .terminalRules else { return }
                RuleListEditor.commitMarkedText(in: self.window)
            })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] nav in
                self?.window?.title = nav.displayName
                self?.window?.subtitle = "Input Source Pro"
                self?.updateLayout(for: nav)
                self?.syncRulesSearchField(for: nav)
            }
            .store(in: cancelBag)

        Publishers.Merge3(
            rulesSelection.$appSearchQuery.map { _ in () },
            rulesSelection.$browserSearchQuery.map { _ in () },
            rulesSelection.$terminalSearchQuery.map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self else { return }
            self.syncRulesSearchField(for: self.navigationVM.selection)
            self.updateRulesSearchButtonAppearance(for: self.navigationVM.selection)
        }
        .store(in: cancelBag)

        rulesSelection.$pendingBrowserPermission
            .compactMap { $0 }
            .sink { [weak self] _ in
                self?.activePopover?.performClose(nil)
            }
            .store(in: cancelBag)

        rulesSelection.$openBrowserTogglesNonce
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.presentToolbarPopover(for: .browserToggles)
            }
            .store(in: cancelBag)

        rulesSelection.$openTerminalTogglesNonce
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.presentToolbarPopover(for: .terminalToggles)
            }
            .store(in: cancelBag)

        preferencesVM.$preferences
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateRulesToolbarToolTips()
            }
            .store(in: cancelBag)
    }

    private func updateLayout(for nav: NavigationVM.Nav) {
        activePopover?.performClose(nil)
        isRulesSearchActive = false
        rulesSearchToolbarItem = nil

        let isRulesTab = (nav == .appRules || nav == .browserRules || nav == .terminalRules)

        isUpdatingLayout = true
        defer { isUpdatingLayout = false }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false

            if isRulesTab {
                let listMin = RuleSplitMetrics.rulesListMinWidth
                let detailMin = Self.unifiedRulesDetailMinWidth
                rulesListItem.minimumThickness = listMin
                rulesDetailItem.minimumThickness = detailMin

                let wasTwoColumn = splitViewController.splitViewItems.count == 2
                if wasTwoColumn {
                    splitViewController.removeSplitViewItem(detailItem)
                    splitViewController.addSplitViewItem(rulesListItem)
                    splitViewController.addSplitViewItem(rulesDetailItem)

                    let saved = UserDefaults.standard.double(forKey: Self.rulesListWidthDefaultsKey)
                    let targetWidth = saved > 0 ? CGFloat(saved) : max(listMin, 270)
                    rulesLayout.rulesListWidth = splitViewController.restoreRulesListWidth(targetWidth)
                }

                updateToolbarItems(for: nav)
            } else {
                updateToolbarItems(for: nav)

                if splitViewController.splitViewItems.count == 3 {
                    splitViewController.removeSplitViewItem(rulesDetailItem)
                    splitViewController.removeSplitViewItem(rulesListItem)
                    splitViewController.addSplitViewItem(detailItem)
                }
            }
        }
    }

    func updateToolbarItems(for nav: NavigationVM.Nav) {
        guard let toolbar = window?.toolbar else { return }

        let searchId: NSToolbarItem.Identifier = (Self.supportsNativeCompactSearch || isRulesSearchActive) ? .rulesSearch : .rulesSearchButton
        let desiredIds: [NSToolbarItem.Identifier]
        switch nav {
        case .appRules:
            desiredIds = [.rulesListTrackingSeparator, .flexibleSpace, searchId]
        case .browserRules:
            desiredIds = [.rulesListTrackingSeparator, .flexibleSpace, searchId, .space, .browserAddressBarKeyboard, .browserToggles]
        case .terminalRules:
            desiredIds = [.rulesListTrackingSeparator, .flexibleSpace, searchId, .space, .terminalToggles, .terminalControlHelp]
        default:
            desiredIds = []
        }

        while toolbar.items.count > 1 {
            toolbar.removeItem(at: toolbar.items.count - 1)
        }

        for id in desiredIds {
            toolbar.insertItem(withItemIdentifier: id, at: toolbar.items.count)
        }
    }

    private static let unifiedRulesDetailMinWidth: CGFloat = max(
        RuleSplitMetrics.detailMinWidth(includeBrowserMatchRow: false),
        RuleSplitMetrics.detailMinWidth(includeBrowserMatchRow: true)
    )

    private static func preferredSidebarWidth(versionText: String) -> CGFloat {
        let itemFont = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let versionFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

        let maxItemTextWidth = NavigationVM.Nav.allCases
            .map { ($0.displayName as NSString).size(withAttributes: [.font: itemFont]).width }
            .max() ?? 0
        let rowInsets: CGFloat = 26 + 36
        let itemRequiredWidth = ceil(maxItemTextWidth) + rowInsets
            + PreferencesSidebarView.iconSize + PreferencesSidebarView.iconSpacing

        let maxHeaderWidth = NavigationVM.Nav.grouped
            .filter { !$0.title.isEmpty }
            .map { ($0.title.i18n() as NSString).size(withAttributes: [.font: headerFont]).width }
            .max() ?? 0
        let headerRequiredWidth = ceil(maxHeaderWidth) + 48

        let versionRequiredWidth = ceil(
            (versionText as NSString).size(withAttributes: [.font: versionFont]).width
        ) + 32

        let computed = max(itemRequiredWidth, headerRequiredWidth, versionRequiredWidth)
        return min(max(computed, 168), 260)
    }
}

extension PreferencesWindowController: NSWindowDelegate {
    func windowWillReturnUndoManager(_: NSWindow) -> UndoManager? {
        preferencesVM.undoManager
    }

    func windowWillClose(_: Notification) {
        activePopover?.performClose(nil)
        NSApp.setActivationPolicy(.accessory)
    }
}
