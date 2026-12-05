import SwiftUI

struct BrowserRulesSettingsView: View {
    @State var permissionRequest: Browser? = nil

    @State var selectedRules = Set<BrowserRule>()
    @State private var detailMinWidth: CGFloat = 240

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

            RulesSplitView(
                leftMinWidth: 240,
                rightMinWidth: detailMinWidth,
                idealLeftWidth: 290
            ) {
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
            } right: {
                BrowserRuleDetailPane(selectedRules: $selectedRules)
                    .onRuleDetailMinWidthChange { width in
                        if width > 0 {
                            detailMinWidth = max(240, min(width, 380))
                        }
                    }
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
            .sheet(isPresented: isShowPermissionRequest) {
                BrowserPermissionRequestView(
                    isPresented: isShowPermissionRequest,
                    onSuccess: permissionRequestSuccess
                )
            }
        }
    }

    func addRule() {
        let rule = preferencesVM.addBrowserRule(
            type: .domain,
            value: "",
            sample: "",
            inputSourceId: "",
            hideIndicator: false,
            keyboardRestoreStrategy: nil
        )
        selectedRules = [rule]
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
    @State private var restoreStrategyItem: PickerItem? = nil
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

    private var isRestoreStrategyMixed: Bool {
        Set(selectedRules.map(\.keyboardRestoreStrategy)).count > 1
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

    private var restoreStrategyDefaultItem: PickerItem {
        PickerItem(id: "default", title: "Use Global Setting".i18n(), toolTip: nil)
    }

    private var restoreStrategyOptionItems: [PickerItem] {
        KeyboardRestoreStrategy.allCases.map {
            PickerItem(id: $0.rawValue, title: $0.name, toolTip: nil)
        }
    }

    private var restoreStrategyItems: [PickerItem] {
        [isRestoreStrategyMixed ? PickerItem.mixed : nil, restoreStrategyDefaultItem].compactMap { $0 }
            + restoreStrategyOptionItems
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
                    .fixedSize(horizontal: true, vertical: false)
                    .reportRuleDetailMinWidth()
                    .padding(.bottom, 5)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Match".i18n())
                        .fontWeight(.medium)
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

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
                    .reportRuleDetailMinWidth()

                    HStack {
                        TextField(ruleType.placeholder, text: $value)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: value) { _ in
                                if !isSyncing { saveMatchFields() }
                            }

                        if let url = sampleURL, !value.isEmpty {
                            let isValid = BrowserRule.validate(type: ruleType, url: url, value: value)
                            RuleSettingIcon(
                                systemName: isValid ? "checkmark.diamond.fill" : "xmark.diamond.fill",
                                color: isValid ? .green : .red
                            )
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
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

                    PopUpButtonPicker<PickerItem?>(
                        items: inputSourceItems,
                        isItemEnabled: { $0?.id != "mixed" },
                        isItemSelected: { $0 == inputSourceItem },
                        getTitle: { $0?.title ?? "" },
                        getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelectKeyboard
                    )
                    .reportRuleDetailMinWidth()
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Function Keys".i18n())
                        .fontWeight(.medium)
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

                    PopUpButtonPicker<PickerItem?>(
                        items: functionKeyItems,
                        isItemEnabled: { $0?.id != "mixed" },
                        isItemSelected: { $0 == functionKeyModeItem },
                        getTitle: { $0?.title ?? "" },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelectFunctionKeyMode
                    )
                    .reportRuleDetailMinWidth()
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Keyboard Restore Strategy".i18n())
                        .fontWeight(.medium)
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

                    PopUpButtonPicker<PickerItem?>(
                        items: restoreStrategyItems,
                        isItemEnabled: { $0?.id != "mixed" },
                        isItemSelected: { $0 == restoreStrategyItem },
                        getTitle: { $0?.title ?? "" },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelectRestoreStrategy
                    )
                    .reportRuleDetailMinWidth()
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Indicator".i18n())
                        .fontWeight(.medium)
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

                    NSToggleView(
                        label: "Hide Indicator".i18n(),
                        state: hideIndicatorState,
                        onStateUpdate: handleToggleHideIndicator
                    )
                    .fixedSize()
                    .reportRuleDetailMinWidth()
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
                    .background(
                        HStack(spacing: 12) {
                            Text("Punctuation".i18n()).fontWeight(.medium)
                            EnhancedModeRequiredBadge()
                        }
                        .fixedSize()
                        .hidden()
                        .reportRuleDetailMinWidth()
                    )

                    NSToggleView(
                        label: "Force English Punctuation".i18n(),
                        state: forceEnglishPunctuationState,
                        onStateUpdate: handleToggleForceEnglishPunctuation
                    )
                    .fixedSize()
                    .reportRuleDetailMinWidth()
                    .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)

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
            restoreStrategyItem = PickerItem.mixed
        } else if let strategy = strategies.first ?? nil {
            restoreStrategyItem = restoreStrategyOptionItems.first { $0.id == strategy.rawValue } ?? restoreStrategyDefaultItem
        } else {
            restoreStrategyItem = restoreStrategyDefaultItem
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
        guard let rule = singleRule else { return }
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

    private func handleSelectRestoreStrategy(_ index: Int) {
        let selection = restoreStrategyItems[index]
        restoreStrategyItem = selection

        let strategy: KeyboardRestoreStrategy?
        switch selection.id {
        case KeyboardRestoreStrategy.UseDefaultKeyboardInstead.rawValue:
            strategy = .UseDefaultKeyboardInstead
        case KeyboardRestoreStrategy.RestorePreviouslyUsedOne.rawValue:
            strategy = .RestorePreviouslyUsedOne
        default:
            strategy = nil
        }

        for rule in selectedRules {
            preferencesVM.updateBrowserRule(
                rule,
                type: rule.type,
                value: rule.value ?? "",
                sample: rule.sample ?? "",
                inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
                hideIndicator: rule.hideIndicator,
                keyboardRestoreStrategy: strategy
            )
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
