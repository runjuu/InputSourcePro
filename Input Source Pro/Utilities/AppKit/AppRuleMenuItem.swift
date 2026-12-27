import AppKit

@MainActor
class AppRuleMenuItem: NSMenuItem {
    let app: NSRunningApplication
    let preferencesVM: PreferencesVM
    let inputSourceVM: InputSourceVM
    let inputSource: InputSource?

    init(
        app: NSRunningApplication,
        preferencesVM: PreferencesVM,
        inputSourceVM: InputSourceVM,
        inputSource: InputSource?
    ) {
        self.app = app
        self.preferencesVM = preferencesVM
        self.inputSourceVM = inputSourceVM
        self.inputSource = inputSource

        super.init(title: inputSource?.name ?? "Default".i18n(), action: #selector(forceKeyboard(_:)), keyEquivalent: "")

        if inputSource == nil { toolTip = "Default Keyboard Tooltip".i18n() }
        target = self
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc func forceKeyboard(_: Any) {
        preferencesVM.setAppMenuKeyboard(inputSource, for: app)
        if let inputSource {
            inputSourceVM.select(inputSource: inputSource, app: app)
        }
    }
}
