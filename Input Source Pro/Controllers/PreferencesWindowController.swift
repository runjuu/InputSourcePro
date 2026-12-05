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

        let contentViewController: NSViewController

        if #available(macOS 26.0, *) {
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
            let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHC)
            sidebarItem.canCollapse = false
            sidebarItem.minimumThickness = 215
            sidebarItem.maximumThickness = 215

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
            contentViewController = splitViewController
        } else {
            contentViewController = NSHostingController(
                rootView: PreferencesView()
                    .environmentObject(navigationVM)
                    .environmentObject(preferencesVM)
                    .environmentObject(indicatorVM)
                    .environmentObject(permissionsVM)
                    .environmentObject(feedbackVM)
                    .environmentObject(inputSourceVM)
            )
        }

        let window = NSWindow(contentViewController: contentViewController)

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

        if #available(macOS 26.0, *) {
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
                }
                .store(in: cancelBag)
        } else {
            window?.standardWindowButton(NSWindow.ButtonType.zoomButton)?.isEnabled = false
            window?.standardWindowButton(NSWindow.ButtonType.miniaturizeButton)?.isEnabled = false
            window?.titleVisibility = .hidden
            window?.titlebarAppearsTransparent = true
        }
    }
}

extension PreferencesWindowController: NSWindowDelegate {
    func windowWillClose(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
