import AppKit

@MainActor
class BrowserRuleMenuItem: NSMenuItem {
    let app: NSRunningApplication
    let url: URL
    let preferencesVM: PreferencesVM
    let inputSourceVM: InputSourceVM
    let inputSource: InputSource?

    init(
        app: NSRunningApplication,
        url: URL,
        preferencesVM: PreferencesVM,
        inputSourceVM: InputSourceVM,
        inputSource: InputSource?
    ) {
        self.app = app
        self.url = url
        self.preferencesVM = preferencesVM
        self.inputSourceVM = inputSourceVM
        self.inputSource = inputSource

        super.init(title: inputSource?.name ?? "No Host Override".i18n(), action: #selector(forceKeyboard(_:)), keyEquivalent: "")

        if inputSource == nil { toolTip = "No Host Override Tooltip".i18n() }
        target = self
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc func forceKeyboard(_: Any) {
        preferencesVM.setBrowserHostKeyboard(inputSource, for: url)
        if let inputSource {
            inputSourceVM.select(inputSource: inputSource, app: app)
        }
    }
}
