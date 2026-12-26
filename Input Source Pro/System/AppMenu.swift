import Cocoa

class AppMenu: NSMenu {
    private lazy var applicationName = ProcessInfo.processInfo.processName

    let windowMenuSubmenu: NSMenu
    let helpMenuSubmenu: NSMenu

    override init(title: String) {
        let windowSubmenu = NSMenu(title: "Window".i18n())
        let helpSubmenu = NSMenu(title: "Help".i18n())
        self.windowMenuSubmenu = windowSubmenu
        self.helpMenuSubmenu = helpSubmenu

        super.init(title: title)

        let hideOthersItem = NSMenuItem(
            title: "Hide Others".i18n(),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]

        let mainMenu = NSMenuItem()
        mainMenu.submenu = NSMenu(title: "MainMenu")
        mainMenu.submenu?.items = [
            NSMenuItem(title: String(format: "About %@".i18n(), applicationName), action: #selector(AppDelegate.openAbout(_:)), keyEquivalent: ""),
            NSMenuItem.separator(),
            NSMenuItem(title: "Preferences".i18n() + "…", action: #selector(AppDelegate.openPreferencesMenu(_:)), keyEquivalent: ","),
            NSMenuItem.separator(),
            NSMenuItem(title: String(format: "Hide %@".i18n(), applicationName), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            hideOthersItem,
            NSMenuItem(title: "Show All".i18n(), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""),
            NSMenuItem.separator(),
            NSMenuItem(title: String(format: "Quit %@".i18n(), applicationName), action: #selector(NSApplication.shared.terminate(_:)), keyEquivalent: "q"),
        ]

        let fileMenu = NSMenuItem()
        fileMenu.submenu = NSMenu(title: "File".i18n())
        fileMenu.submenu?.items = [
            NSMenuItem(title: "Close".i18n(), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ]

        let redoItem = NSMenuItem(
            title: "Redo".i18n(),
            action: NSSelectorFromString("redo:"),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]

        let editMenu = NSMenuItem()
        editMenu.submenu = NSMenu(title: "Edit".i18n())
        editMenu.submenu?.items = [
            NSMenuItem(title: "Undo".i18n(), action: NSSelectorFromString("undo:"), keyEquivalent: "z"),
            redoItem,
            NSMenuItem.separator(),
            NSMenuItem(title: "Cut".i18n(), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy".i18n(), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste".i18n(), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Delete".i18n(), action: #selector(NSText.delete(_:)), keyEquivalent: ""),
            NSMenuItem.separator(),
            NSMenuItem(title: "Select All".i18n(), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
            NSMenuItem.separator(),
            NSMenuItem(title: "Find".i18n() + "…", action: #selector(PreferencesWindowController.focusRulesSearch(_:)), keyEquivalent: "f"),
        ]

        windowSubmenu.items = [
            NSMenuItem(title: "Minimize".i18n(), action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: "Zoom".i18n(), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""),
            NSMenuItem.separator(),
            NSMenuItem(title: "Bring All to Front".i18n(), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""),
        ]
        let windowMenu = NSMenuItem()
        windowMenu.submenu = windowSubmenu

        helpSubmenu.items = [
            NSMenuItem(title: "Changelog".i18n(), action: #selector(AppDelegate.openChangelogMenu(_:)), keyEquivalent: ""),
            NSMenuItem(title: "Send Feedback".i18n() + "…", action: #selector(AppDelegate.openFeedbackMenu(_:)), keyEquivalent: ""),
        ]
        let helpMenu = NSMenuItem()
        helpMenu.submenu = helpSubmenu

        items = [mainMenu, fileMenu, editMenu, windowMenu, helpMenu]
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
