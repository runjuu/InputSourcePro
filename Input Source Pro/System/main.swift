import Cocoa

let delegate = AppDelegate()
let menu = AppMenu()

NSApplication.shared.delegate = delegate
NSApplication.shared.mainMenu = menu
NSApplication.shared.windowsMenu = menu.windowMenuSubmenu
NSApplication.shared.helpMenu = menu.helpMenuSubmenu

_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
