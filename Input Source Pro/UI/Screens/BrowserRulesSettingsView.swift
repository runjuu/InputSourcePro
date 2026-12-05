import SwiftUI

struct BrowserRulesSettingsView: View {
    @State var isPresented = false

    @State var permissionRequest: Browser? = nil

    @State var selectedRules = Set<BrowserRule>()

    @FetchRequest(sortDescriptors: [
        NSSortDescriptor(key: "createdAt", ascending: true),
    ])
    var browserRules: FetchedResults<BrowserRule>

    @EnvironmentObject var preferencesVM: PreferencesVM

    @EnvironmentObject var permissionsVM: PermissionsVM

    var inputSourceItems: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
    }

    var body: some View {
        let isShowPermissionRequest = Binding(
            get: { permissionRequest != nil },
            set: {
                if $0 == false {
                    permissionRequest = nil
                }
            }
        )

        return VStack(spacing: 0) {
            VStack {
                HStack {
                    Text("Default Keyboard for Address Bar".i18n())

                    PopUpButtonPicker<PickerItem?>(
                        items: inputSourceItems,
                        width: 150,
                        isItemSelected: {
                            $0?.id == (preferencesVM.browserAddressDefaultKeyboard?.persistentIdentifier ?? PickerItem.empty.id)
                        },
                        getTitle: { $0?.title ?? "" },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleBrowserAddressDefaultKeyboardSelect
                    )
                    .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)

                    EnhancedModeRequiredBadge()

                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .border(width: 1, edges: [.bottom], color: NSColor.border.color)

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    List(browserRules, id: \.self, selection: $selectedRules) { rule in
                        BrowserRuleRow(isSelected: selectedRules.contains(rule), rule: rule)
                    }
                    .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))

                    HStack(spacing: 5) {
                        Button(action: addRule) {
                            SwiftUI.Image(systemName: "plus")
                                .frame(width: 14, height: 14)
                        }

                        Button(action: removeRules) {
                            SwiftUI.Image(systemName: "minus")
                                .frame(width: 14, height: 14)
                        }
                        .disabled(selectedRules.isEmpty)

                        Spacer(minLength: 0)
                    }
                    .padding(10)
                }
                .frame(width: 268)
                .border(width: 1, edges: [.trailing], color: Color(NSColor.gridColor))

                BrowserRuleDetailPane(selectedRules: $selectedRules)
                    .padding()

                Spacer(minLength: 0)
            }

            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Browser.allCases.sorted { $0.rawValue < $1.rawValue }, id: \.rawValue) { browser in
                            if NSApplication.isBrowserInstalled(browser.rawValue) {
                                Toggle(isOn: isEnableFor(browser)) {
                                    Text("\(browser.displayName)")
                                }
                            }
                        }
                    }
                }
            }
            .padding(10)
            .border(width: 1, edges: [.top], color: NSColor.gridColor.color)
            .sheet(isPresented: $isPresented, content: {
                BrowserRuleEditView(isPresented: $isPresented, rule: nil)
            })
            .sheet(isPresented: isShowPermissionRequest) {
                BrowserPermissionRequestView(
                    isPresented: isShowPermissionRequest,
                    onSuccess: permissionRequestSuccess
                )
            }
        }
    }

    func addRule() {
        isPresented = true
    }

    func removeRules() {
        for selectedRule in selectedRules {
            preferencesVM.deleteBrowserRule(selectedRule)
        }
        selectedRules.removeAll()
    }

    func isEnableFor(_ browser: Browser) -> Binding<Bool> {
        Binding(
            get: { preferencesVM.isBrowserEnabled(browser) },
            set: { enableFor(browser, enable: $0) }
        )
    }

    func enableFor(_ browser: Browser, enable: Bool) {
        if enable {
            // TODO: replace `isAccessibilityEnabled` with enhance mode
            if permissionsVM.isAccessibilityEnabled {
                toggle(browser: browser, isEnable: true)
            } else {
                permissionRequest = browser
            }
        } else {
            toggle(browser: browser, isEnable: false)
        }
    }

    func permissionRequestSuccess() {
        guard let browser = permissionRequest
        else { return }

        toggle(browser: browser, isEnable: true)
    }

    func toggle(browser: Browser, isEnable: Bool) {
        preferencesVM.update {
            if isEnable {
                $0.isEnhancedModeEnabled = true
            }

            switch browser {
            case .Chrome:
                $0.isEnableURLSwitchForChrome = isEnable
            case .Chromium:
                $0.isEnableURLSwitchForChromium = isEnable
            case .Arc:
                $0.isEnableURLSwitchForArc = isEnable
            case .Safari:
                $0.isEnableURLSwitchForSafari = isEnable
            case .SafariTechnologyPreview:
                $0.isEnableURLSwitchForSafariTechnologyPreview = isEnable
            case .Edge:
                $0.isEnableURLSwitchForEdge = isEnable
            case .Brave:
                $0.isEnableURLSwitchForBrave = isEnable
            case .BraveBeta:
                $0.isEnableURLSwitchForBraveBeta = isEnable
            case .BraveNightly:
                $0.isEnableURLSwitchForBraveNightly = isEnable
            case .Vivaldi:
                $0.isEnableURLSwitchForVivaldi = isEnable
            case .Opera:
                $0.isEnableURLSwitchForOpera = isEnable
            case .Thorium:
                $0.isEnableURLSwitchForThorium = isEnable
            case .Firefox:
                $0.isEnableURLSwitchForFirefox = isEnable
            case .FirefoxDeveloperEdition:
                $0.isEnableURLSwitchForFirefoxDeveloperEdition = isEnable
            case .FirefoxNightly:
                $0.isEnableURLSwitchForFirefoxNightly = isEnable
            case .Zen:
                $0.isEnableURLSwitchForZen = isEnable
            case .Dia:
                $0.isEnableURLSwitchForDia = isEnable
            case .Helium:
                $0.isEnableURLSwitchForHelium = isEnable
            case .Comet:
                $0.isEnableURLSwitchForComet = isEnable
            case .Aside:
                $0.isEnableURLSwitchForAside = isEnable
            case .Whale:
                $0.isEnableURLSwitchForWhale = isEnable
            }
        }
    }

    func handleBrowserAddressDefaultKeyboardSelect(_ index: Int) {
        let browserAddressDefaultKeyboard = inputSourceItems[index]

        preferencesVM.update {
            $0.browserAddressDefaultKeyboardId = browserAddressDefaultKeyboard.id
        }
    }
}

private struct BrowserRuleDetailPane: View {
    @Binding var selectedRules: Set<BrowserRule>

    @EnvironmentObject var preferencesVM: PreferencesVM

    @State private var value: String = ""
    @State private var sampleValue: String = ""
    @State private var ruleType: BrowserRuleType = .domainSuffix
    @State private var inputSourceItem: PickerItem = .empty
    @State private var restoreStrategyItem: PickerItem = .empty
    @State private var hideIndicator = false
    @State private var isExplanationPopover = false
    @State private var isSyncing = false

    private var singleRule: BrowserRule? {
        selectedRules.count == 1 ? selectedRules.first : nil
    }

    private var ruleTypes: [BrowserRuleType] {
        BrowserRuleType.allCases
    }

    private var inputSourceItems: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
    }

    private var restoreStrategyItems: [PickerItem] {
        [PickerItem.empty]
            + KeyboardRestoreStrategy.allCases.map {
                PickerItem(id: $0.rawValue, title: $0.name, toolTip: nil)
            }
    }

    private var sampleURL: URL? {
        guard !sampleValue.isEmpty else { return nil }
        if sampleValue.starts(with: "http://") || sampleValue.starts(with: "https://") {
            return URL(string: sampleValue)
        }
        return URL(string: "http://\(sampleValue)")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text(singleRule?.value ?? "\(selectedRules.count)")
                    .font(.subheadline.monospacedDigit())
                    .opacity(0.5)
                    .padding(.bottom, 5)
                    .lineLimit(1)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Match".i18n())
                        .fontWeight(.medium)

                    HStack {
                        Text("Rule Type".i18n() + ":")
                            .foregroundColor(.secondary)

                        PopUpButtonPicker<BrowserRuleType>(
                            items: ruleTypes,
                            isItemSelected: { $0 == ruleType },
                            getTitle: { $0.name },
                            getToolTip: { $0.explanation },
                            onSelect: { index in
                                ruleType = ruleTypes[index]
                                saveCurrentRule()
                            }
                        )

                        QuestionButton(
                            content: {
                                SwiftUI.Image(systemName: "questionmark")
                                    .font(.system(size: 11, weight: .bold))
                            },
                            popover: { _ in
                                Text(.init(ruleType.explanation))
                                    .lineSpacing(3)
                                    .frame(width: 280)
                                    .padding()
                            }
                        )
                    }

                    HStack {
                        TextField("twitter.com", text: $value)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: value) { _ in
                                if !isSyncing { saveCurrentRule() }
                            }

                        if let url = sampleURL, !value.isEmpty {
                            SwiftUI.Image(
                                systemName: BrowserRule.validate(type: ruleType, url: url, value: value)
                                    ? "checkmark.circle.fill"
                                    : "x.circle.fill"
                            )
                            .foregroundColor(
                                BrowserRule.validate(type: ruleType, url: url, value: value) ? .green : .red
                            )
                            .frame(width: 18, height: 18)
                        }
                    }

                    TextField("Sample URL".i18n(), text: $sampleValue)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: sampleValue) { _ in
                            if !isSyncing { saveCurrentRule() }
                        }
                }
                .disabled(singleRule == nil)

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Default Keyboard".i18n())
                        .fontWeight(.medium)

                    PopUpButtonPicker<PickerItem?>(
                        items: inputSourceItems,
                        isItemSelected: { $0 == inputSourceItem },
                        getTitle: { $0?.title ?? "" },
                        getToolTip: { $0?.toolTip },
                        onSelect: { index in
                            inputSourceItem = inputSourceItems[index]
                            saveCurrentRule()
                        }
                    )
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Restore Strategy".i18n())
                        .fontWeight(.medium)

                    PopUpButtonPicker<PickerItem?>(
                        items: restoreStrategyItems,
                        isItemSelected: { $0 == restoreStrategyItem },
                        getTitle: { $0?.title ?? "" },
                        getToolTip: { $0?.toolTip },
                        onSelect: { index in
                            restoreStrategyItem = restoreStrategyItems[index]
                            saveCurrentRule()
                        }
                    )
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Indicator".i18n())
                        .fontWeight(.medium)

                    HStack {
                        RuleSettingIcon(systemName: "eye.slash.circle.fill", color: .gray)
                        Toggle("Hide Indicator".i18n(), isOn: $hideIndicator)
                            .onChange(of: hideIndicator) { _ in
                                if !isSyncing { saveCurrentRule() }
                            }
                    }
                }

                Spacer()
            }
        }
        .disabled(selectedRules.isEmpty)
        .onAppear(perform: syncFromSelection)
        .onChange(of: selectedRules) { _ in
            syncFromSelection()
        }
    }

    private func syncFromSelection() {
        isSyncing = true
        defer { isSyncing = false }

        guard let rule = singleRule else {
            value = ""
            sampleValue = ""
            ruleType = .domainSuffix
            inputSourceItem = .empty
            restoreStrategyItem = .empty
            hideIndicator = false
            return
        }

        value = rule.value ?? ""
        sampleValue = rule.sample ?? ""
        ruleType = rule.type
        hideIndicator = rule.hideIndicator

        if let inputSource = rule.forcedKeyboard {
            inputSourceItem = PickerItem(
                id: inputSource.persistentIdentifier,
                title: inputSource.name,
                toolTip: inputSource.persistentIdentifier
            )
        } else {
            inputSourceItem = .empty
        }

        if let strategy = rule.keyboardRestoreStrategy {
            restoreStrategyItem = PickerItem(
                id: strategy.rawValue,
                title: strategy.name,
                toolTip: nil
            )
        } else {
            restoreStrategyItem = .empty
        }
    }

    private func saveCurrentRule() {
        guard let rule = singleRule, !value.isEmpty else { return }

        let strategy = restoreStrategyItem == .empty
            ? nil
            : KeyboardRestoreStrategy(rawValue: restoreStrategyItem.id)

        preferencesVM.updateBrowserRule(
            rule,
            type: ruleType,
            value: value,
            sample: sampleValue,
            inputSourceId: inputSourceItem.id,
            hideIndicator: hideIndicator,
            keyboardRestoreStrategy: strategy
        )
    }
}
