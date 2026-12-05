import AppKit
import SwiftUI

@MainActor
class PreferencesWindowController: NSWindowController {
    let navigationVM: NavigationVM
    let permissionsVM: PermissionsVM
    let preferencesVM: PreferencesVM
    let indicatorVM: IndicatorVM
    let feedbackVM: FeedbackVM
    let inputSourceVM: InputSourceVM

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

        let splitViewController = NSSplitViewController()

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
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHC)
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
        let detailItem = NSSplitViewItem(viewController: detailHC)
        detailItem.minimumThickness = 520

        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(detailItem)

        let window = NSWindow(contentViewController: splitViewController)

        super.init(window: window)

        window.delegate = self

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

        navigationVM.$selection
            .receive(on: DispatchQueue.main)
            .sink { [weak self] nav in
                self?.window?.title = nav.displayName
                self?.window?.subtitle = "Input Source Pro"
                self?.updateToolbarItems(for: nav)
            }
            .store(in: cancelBag)
    }

    private func updateToolbarItems(for nav: NavigationVM.Nav) {
        guard let toolbar = window?.toolbar else { return }

        let shouldShowBrowserAddressBar = (nav == .browserRules)
        let existingIndex = toolbar.items.firstIndex { $0.itemIdentifier == .browserAddressBarKeyboard }

        if shouldShowBrowserAddressBar, existingIndex == nil {
            toolbar.insertItem(withItemIdentifier: .flexibleSpace, at: toolbar.items.count)
            toolbar.insertItem(withItemIdentifier: .browserAddressBarKeyboard, at: toolbar.items.count)
        } else if !shouldShowBrowserAddressBar, let index = existingIndex {
            toolbar.removeItem(at: index)
            if index > 0, toolbar.items[index - 1].itemIdentifier == .flexibleSpace {
                toolbar.removeItem(at: index - 1)
            }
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
