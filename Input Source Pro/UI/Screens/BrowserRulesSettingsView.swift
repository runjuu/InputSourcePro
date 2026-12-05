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
                        getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleBrowserAddressDefaultKeyboardSelect
                    )
                    .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)

                    Spacer(minLength: 0)

                    EnhancedModeRequiredBadge()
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
    @State private var inputSourceItem: PickerItem? = PickerItem.empty
    @State private var functionKeyModeItem: PickerItem? = nil
    @State private var doRestoreKeyboardState = NSToggleViewState.off
    @State private var doNotRestoreKeyboardState = NSToggleViewState.off
    @State private var hideIndicatorState = NSToggleViewState.off
    @State private var forceEnglishPunctuationState = NSToggleViewState.off
    @State private var isSyncing = false

    private var singleRule: BrowserRule? {
        selectedRules.count == 1 ? selectedRules.first : nil
    }

    private var isKeyboardMixed: Bool {
        Set(selectedRules.map { $0.forcedKeyboard?.persistentIdentifier }).count > 1
    }

    private var isFunctionKeyModeMixed: Bool {
        Set(selectedRules.map { $0.functionKeyMode }).count > 1
    }

    private var ruleTypes: [BrowserRuleType] {
        BrowserRuleType.allCases
    }

    private var inputSourceItems: [PickerItem] {
        [isKeyboardMixed ? PickerItem.mixed : nil, PickerItem.empty].compactMap { $0 }
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
    }

    private var functionKeyDefaultItem: PickerItem {
        PickerItem(id: "default", title: "Use Global Setting".i18n(), toolTip: nil)
    }

    private var functionKeyOptionItems: [PickerItem] {
        [
            PickerItem(id: FKeyMode.functionKeys.rawValue, title: "Use Function Keys".i18n(), toolTip: nil),
            PickerItem(id: FKeyMode.mediaKeys.rawValue, title: "Use Media Keys".i18n(), toolTip: nil),
        ]
    }

    private var functionKeyItems: [PickerItem] {
        [isFunctionKeyModeMixed ? PickerItem.mixed : nil, functionKeyDefaultItem].compactMap { $0 }
            + functionKeyOptionItems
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
                Text(String(format: "%@ Rule(s) Selected".i18n(), "\(selectedRules.count)"))
                    .font(.subheadline.monospacedDigit())
                    .opacity(0.5)
                    .padding(.bottom, 5)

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
                                saveMatchFields()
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
                                    .padding(14)
                            }
                        )
                    }

                    HStack {
                        TextField("twitter.com", text: $value)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: value) { _ in
                                if !isSyncing { saveMatchFields() }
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
                            if !isSyncing { saveMatchFields() }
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
                        isItemEnabled: { $0?.id != "mixed" },
                        isItemSelected: { $0 == inputSourceItem },
                        getTitle: { $0?.title ?? "" },
                        getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelectKeyboard
                    )
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Function Keys".i18n())
                        .fontWeight(.medium)

                    PopUpButtonPicker<PickerItem?>(
                        items: functionKeyItems,
                        isItemEnabled: { $0?.id != "mixed" },
                        isItemSelected: { $0 == functionKeyModeItem },
                        getTitle: { $0?.title ?? "" },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelectFunctionKeyMode
                    )
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Keyboard Restore Strategy".i18n())
                        .fontWeight(.medium)

                    HStack {
                        RuleSettingIcon(systemName: "d.circle.fill", color: .green)
                        NSToggleView(
                            label: restoreStrategyName(strategy: .UseDefaultKeyboardInstead),
                            state: preferencesVM.preferences.isRestorePreviouslyUsedInputSource
                                ? doNotRestoreKeyboardState
                                : (doRestoreKeyboardState == .off ? .on : .off),
                            onStateUpdate: handleToggleDoNotRestoreKeyboard
                        )
                        .fixedSize()
                        .disabled(!preferencesVM.preferences.isRestorePreviouslyUsedInputSource)
                    }

                    HStack {
                        RuleSettingIcon(systemName: "arrow.uturn.left.circle.fill", color: .blue)
                        NSToggleView(
                            label: restoreStrategyName(strategy: .RestorePreviouslyUsedOne),
                            state: preferencesVM.preferences.isRestorePreviouslyUsedInputSource
                                ? (doNotRestoreKeyboardState == .off ? .on : .off)
                                : doRestoreKeyboardState,
                            onStateUpdate: handleToggleDoRestoreKeyboard
                        )
                        .fixedSize()
                        .disabled(preferencesVM.preferences.isRestorePreviouslyUsedInputSource)
                    }
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Indicator".i18n())
                        .fontWeight(.medium)

                    HStack {
                        RuleSettingIcon(systemName: "eye.slash.circle.fill", color: .gray)
                        NSToggleView(
                            label: "Hide Indicator".i18n(),
                            state: hideIndicatorState,
                            onStateUpdate: handleToggleHideIndicator
                        )
                        .fixedSize()
                    }
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    HStack {
                        Text("Punctuation".i18n())
                            .fontWeight(.medium)
                        Spacer()
                        EnhancedModeRequiredBadge()
                    }

                    HStack {
                        RuleSettingIcon(systemName: "square.lefthalf.filled", color: .orange)
                        NSToggleView(
                            label: "Force English Punctuation".i18n(),
                            state: forceEnglishPunctuationState,
                            onStateUpdate: handleToggleForceEnglishPunctuation
                        )
                        .fixedSize()
                        .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)
                    }

                    if selectedRules.contains(where: { $0.forceEnglishPunctuation }) && !PermissionsVM.checkInputMonitoring(prompt: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("This feature requires input monitoring permission to work".i18n())

                            HStack {
                                Spacer()
                                Button("Open Permission Settings".i18n()) {
                                    NSWorkspace.shared.openInputMonitoringPreferences()
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(NSColor.background1.color)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .padding(.top)
                    }
                }

                Spacer()
            }
            .padding()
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

        if let rule = singleRule {
            value = rule.value ?? ""
            sampleValue = rule.sample ?? ""
            ruleType = rule.type
        } else {
            value = ""
            sampleValue = ""
            ruleType = .domainSuffix
        }

        if isKeyboardMixed {
            inputSourceItem = PickerItem.mixed
        } else if let inputSource = selectedRules.first?.forcedKeyboard {
            inputSourceItem = PickerItem(
                id: inputSource.persistentIdentifier,
                title: inputSource.name,
                toolTip: inputSource.persistentIdentifier
            )
        } else {
            inputSourceItem = PickerItem.empty
        }

        let strategies = Set(selectedRules.map(\.keyboardRestoreStrategy))
        if strategies.count > 1 {
            doRestoreKeyboardState = .mixed
            doNotRestoreKeyboardState = .mixed
        } else {
            let strategy = strategies.first ?? nil
            doRestoreKeyboardState = strategy == .RestorePreviouslyUsedOne ? .on : .off
            doNotRestoreKeyboardState = strategy == .UseDefaultKeyboardInstead ? .on : .off
        }

        let hideSet = Set(selectedRules.map(\.hideIndicator))
        if hideSet.count > 1 {
            hideIndicatorState = .mixed
        } else {
            hideIndicatorState = hideSet.first == true ? .on : .off
        }

        let punctuationSet = Set(selectedRules.map(\.forceEnglishPunctuation))
        if punctuationSet.count > 1 {
            forceEnglishPunctuationState = .mixed
        } else {
            forceEnglishPunctuationState = punctuationSet.first == true ? .on : .off
        }

        let modeSet = Set(selectedRules.map(\.functionKeyMode))
        if modeSet.count > 1 {
            functionKeyModeItem = PickerItem.mixed
        } else if let mode = modeSet.first ?? nil {
            functionKeyModeItem = functionKeyOptionItems.first(where: { $0.id == mode.rawValue }) ?? functionKeyDefaultItem
        } else {
            functionKeyModeItem = functionKeyDefaultItem
        }
    }

    private func saveMatchFields() {
        guard let rule = singleRule, !value.isEmpty else { return }
        preferencesVM.updateBrowserRule(
            rule,
            type: ruleType,
            value: value,
            sample: sampleValue,
            inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
            hideIndicator: rule.hideIndicator,
            keyboardRestoreStrategy: rule.keyboardRestoreStrategy
        )
    }

    private func handleSelectKeyboard(_ index: Int) {
        let selection = inputSourceItems[index]
        inputSourceItem = selection
        for rule in selectedRules {
            preferencesVM.updateBrowserRule(
                rule,
                type: rule.type,
                value: rule.value ?? "",
                sample: rule.sample ?? "",
                inputSourceId: selection.id,
                hideIndicator: rule.hideIndicator,
                keyboardRestoreStrategy: rule.keyboardRestoreStrategy
            )
        }
    }

    private func handleToggleDoNotRestoreKeyboard() -> NSControl.StateValue {
        switch doNotRestoreKeyboardState {
        case .on:
            for rule in selectedRules {
                preferencesVM.updateBrowserRule(
                    rule,
                    type: rule.type,
                    value: rule.value ?? "",
                    sample: rule.sample ?? "",
                    inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                    hideIndicator: rule.hideIndicator,
                    keyboardRestoreStrategy: nil
                )
            }
            doNotRestoreKeyboardState = .off
            return .off
        case .off, .mixed:
            for rule in selectedRules {
                preferencesVM.updateBrowserRule(
                    rule,
                    type: rule.type,
                    value: rule.value ?? "",
                    sample: rule.sample ?? "",
                    inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                    hideIndicator: rule.hideIndicator,
                    keyboardRestoreStrategy: .UseDefaultKeyboardInstead
                )
            }
            doNotRestoreKeyboardState = .on
            return .on
        }
    }

    private func handleToggleDoRestoreKeyboard() -> NSControl.StateValue {
        switch doRestoreKeyboardState {
        case .on:
            for rule in selectedRules {
                preferencesVM.updateBrowserRule(
                    rule,
                    type: rule.type,
                    value: rule.value ?? "",
                    sample: rule.sample ?? "",
                    inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                    hideIndicator: rule.hideIndicator,
                    keyboardRestoreStrategy: nil
                )
            }
            doRestoreKeyboardState = .off
            return .off
        case .off, .mixed:
            for rule in selectedRules {
                preferencesVM.updateBrowserRule(
                    rule,
                    type: rule.type,
                    value: rule.value ?? "",
                    sample: rule.sample ?? "",
                    inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                    hideIndicator: rule.hideIndicator,
                    keyboardRestoreStrategy: .RestorePreviouslyUsedOne
                )
            }
            doRestoreKeyboardState = .on
            return .on
        }
    }

    private func handleToggleHideIndicator() -> NSControl.StateValue {
        switch hideIndicatorState {
        case .on:
            for rule in selectedRules {
                preferencesVM.updateBrowserRule(
                    rule,
                    type: rule.type,
                    value: rule.value ?? "",
                    sample: rule.sample ?? "",
                    inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                    hideIndicator: false,
                    keyboardRestoreStrategy: rule.keyboardRestoreStrategy
                )
            }
            hideIndicatorState = .off
            return .off
        case .off, .mixed:
            for rule in selectedRules {
                preferencesVM.updateBrowserRule(
                    rule,
                    type: rule.type,
                    value: rule.value ?? "",
                    sample: rule.sample ?? "",
                    inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                    hideIndicator: true,
                    keyboardRestoreStrategy: rule.keyboardRestoreStrategy
                )
            }
            hideIndicatorState = .on
            return .on
        }
    }

    private func handleSelectFunctionKeyMode(_ index: Int) {
        let selection = functionKeyItems[index]
        functionKeyModeItem = selection

        let mode: FKeyMode?
        switch selection.id {
        case functionKeyDefaultItem.id:
            mode = nil
        case FKeyMode.functionKeys.rawValue:
            mode = .functionKeys
        case FKeyMode.mediaKeys.rawValue:
            mode = .mediaKeys
        default:
            mode = nil
        }

        for rule in selectedRules {
            preferencesVM.setBrowserRuleFunctionKeyMode(rule, mode)
        }
    }

    private func handleToggleForceEnglishPunctuation() -> NSControl.StateValue {
        switch forceEnglishPunctuationState {
        case .on:
            for rule in selectedRules {
                preferencesVM.setBrowserRuleForceEnglishPunctuation(rule, false)
            }
            forceEnglishPunctuationState = .off
            return .off
        case .off, .mixed:
            for rule in selectedRules {
                preferencesVM.setBrowserRuleForceEnglishPunctuation(rule, true)
            }
            forceEnglishPunctuationState = .on

            if !PermissionsVM.checkInputMonitoring(prompt: false) {
                PermissionsVM.checkInputMonitoring(prompt: true)
            }
            return .on
        }
    }

    private func restoreStrategyName(strategy: KeyboardRestoreStrategy) -> String {
        strategy.name + restoreStrategyTips(strategy: strategy)
    }

    private func restoreStrategyTips(strategy: KeyboardRestoreStrategy) -> String {
        switch strategy {
        case .RestorePreviouslyUsedOne:
            return preferencesVM.preferences.isRestorePreviouslyUsedInputSource ? " (\("Default".i18n()))" : ""
        case .UseDefaultKeyboardInstead:
            return !preferencesVM.preferences.isRestorePreviouslyUsedInputSource ? " (\("Default".i18n()))" : ""
        }
    }
}
