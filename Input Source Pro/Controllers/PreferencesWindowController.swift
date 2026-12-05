import AppKit
import SwiftUI

private final class PreferencesSplitViewController: NSSplitViewController {
    var onRulesListWidthChanged: ((CGFloat) -> Void)?

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard splitViewItems.count == 3, splitView.arrangedSubviews.count == 3 else { return }
        onRulesListWidthChanged?(splitView.arrangedSubviews[1].frame.width)
    }
}

@MainActor
class PreferencesWindowController: NSWindowController {
    private static let rulesListWidthDefaultsKey = "PreferencesRulesListWidth"

    let navigationVM: NavigationVM
    let permissionsVM: PermissionsVM
    let preferencesVM: PreferencesVM
    let indicatorVM: IndicatorVM
    let feedbackVM: FeedbackVM
    let inputSourceVM: InputSourceVM
    let rulesSelection = RulesSelectionState()

    let splitViewController: NSSplitViewController
    private let preferencesSplitViewController = PreferencesSplitViewController()
    private let sidebarItem: NSSplitViewItem
    private let detailItem: NSSplitViewItem
    private let rulesListItem: NSSplitViewItem
    private let rulesDetailItem: NSSplitViewItem

    var activePopover: NSPopover?
    var activePopoverIdentifier: NSToolbarItem.Identifier?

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
        self.splitViewController = preferencesSplitViewController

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

        preferencesSplitViewController.addSplitViewItem(sidebarItem)
        preferencesSplitViewController.addSplitViewItem(detailItem)

        let window = NSWindow(contentViewController: preferencesSplitViewController)

        super.init(window: window)

        window.delegate = self

        preferencesSplitViewController.onRulesListWidthChanged = { [weak self] width in
            guard let self, !self.isUpdatingLayout, width > 0 else { return }
            if abs(self.rulesSelection.rulesListWidth - width) > 0.5 {
                self.rulesSelection.rulesListWidth = width
            }
            UserDefaults.standard.set(Double(width), forKey: Self.rulesListWidthDefaultsKey)
        }

        configureWindow()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureWindow() {
        window?.title = "Input Source Pro"
        window?.styleMask.insert(.fullSizeContentView)

        let toolbar = NSToolbar(identifier: "PreferencesToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window?.toolbar = toolbar
        window?.toolbarStyle = .unified
        window?.titlebarSeparatorStyle = .automatic

        window?.minSize = NSSize(width: 840, height: 580)
        window?.maxSize = NSSize(width: 840, height: CGFloat.greatestFiniteMagnitude)
        window?.setContentSize(NSSize(width: 840, height: 640))
        window?.setFrameAutosaveName("PreferencesWindow")

        navigationVM.$selection
            .sink { [weak self] nav in
                let apply = {
                    self?.window?.title = nav.displayName
                    self?.window?.subtitle = "Input Source Pro"
                    self?.updateLayout(for: nav)
                }
                if Thread.isMainThread {
                    apply()
                } else {
                    DispatchQueue.main.async(execute: apply)
                }
            }
            .store(in: cancelBag)
    }

    private func updateLayout(for nav: NavigationVM.Nav) {
        activePopover?.performClose(nil)

        let isRulesTab = (nav == .appRules || nav == .browserRules || nav == .terminalRules)

        isUpdatingLayout = true
        defer { isUpdatingLayout = false }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if isRulesTab {
            let listMin: CGFloat
            switch nav {
            case .appRules:
                listMin = RuleSplitMetrics.appRulesLeftMinWidth
            case .browserRules:
                listMin = RuleSplitMetrics.browserRulesLeftMinWidth
            case .terminalRules:
                listMin = RuleSplitMetrics.terminalRulesLeftMinWidth
            default:
                listMin = 220
            }

            let detailMin = RuleSplitMetrics.detailMinWidth(includeBrowserMatchRow: nav == .browserRules)
            rulesListItem.minimumThickness = listMin
            rulesDetailItem.minimumThickness = detailMin

            let splitView = splitViewController.splitView
            let dividerThickness = splitView.dividerThickness
            let sidebarWidth = splitView.arrangedSubviews.first?.frame.width ?? sidebarItem.minimumThickness
            let sidebarEnd = sidebarWidth + dividerThickness
            let totalWidth = max(splitView.bounds.width, 840)
            let saved = UserDefaults.standard.double(forKey: Self.rulesListWidthDefaultsKey)
            let targetWidth = saved > 0 ? CGFloat(saved) : max(listMin, 270)
            let maxMiddle = max(listMin, totalWidth - sidebarEnd - detailMin - dividerThickness)
            let finalMiddleWidth = min(max(targetWidth, listMin), maxMiddle)
            let finalDetailWidth = max(detailMin, totalWidth - sidebarEnd - finalMiddleWidth - dividerThickness)

            if splitViewController.splitViewItems.count == 2 {
                let height = splitView.bounds.height
                rulesListItem.viewController.view.setFrameSize(NSSize(width: finalMiddleWidth, height: height))
                rulesDetailItem.viewController.view.setFrameSize(NSSize(width: finalDetailWidth, height: height))
                splitViewController.removeSplitViewItem(detailItem)
                splitViewController.addSplitViewItem(rulesListItem)
                splitViewController.addSplitViewItem(rulesDetailItem)
            }

            splitView.adjustSubviews()
            splitView.setPosition(sidebarEnd + finalMiddleWidth, ofDividerAt: 1)
            rulesSelection.rulesListWidth = finalMiddleWidth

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

    private func updateToolbarItems(for nav: NavigationVM.Nav) {
        guard let toolbar = window?.toolbar else { return }

        let desiredIds: [NSToolbarItem.Identifier]
        switch nav {
        case .appRules:
            desiredIds = [.rulesListTrackingSeparator]
        case .browserRules:
            desiredIds = [.rulesListTrackingSeparator, .flexibleSpace, .browserAddressBarKeyboard, .browserToggles]
        case .terminalRules:
            desiredIds = [.rulesListTrackingSeparator, .flexibleSpace, .terminalToggles, .terminalControlHelp]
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

    private static func preferredSidebarWidth(versionText: String) -> CGFloat {
        let itemFont = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let versionFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

        let maxItemTextWidth = NavigationVM.Nav.allCases
            .map { ($0.displayName as NSString).size(withAttributes: [.font: itemFont]).width }
            .max() ?? 0
        // Left sidebar inset (~26) + badge (20) + spacing (8) + text + right breathing room (36)
        let itemRequiredWidth = ceil(maxItemTextWidth) + 26 + 20 + 8 + 36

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
    func windowWillClose(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
