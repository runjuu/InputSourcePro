import SwiftUI

struct BrowserRulesListColumn: View {
    @FetchRequest(sortDescriptors: [
        NSSortDescriptor(key: "createdAt", ascending: true),
    ])
    var browserRules: FetchedResults<BrowserRule>

    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var rulesSelection: RulesSelectionState
    @EnvironmentObject var rulesLayout: RulesLayoutState
    @State private var ruleChangeVersion = 0
    @State private var selectionQuery: String?
    @State private var showBulkDeleteConfirmation = false
    @State private var showAccessibilityRequest = false

    private var hasEnabledBrowser: Bool {
        Browser.allCases
            .filter { NSApplication.isBrowserInstalled($0.rawValue) }
            .contains(where: preferencesVM.isBrowserEnabled)
    }

    private func ruleHasWarning(_ rule: BrowserRule) -> Bool {
        let hasMissingKeyboard = !(rule.inputSourceId ?? "").isEmpty && rule.forcedKeyboard == nil
        return RuleWarningReason.browserRuleWarning(
            value: rule.value,
            hasConfiguredAction: rule.hasConfiguredAction,
            hasMissingKeyboard: hasMissingKeyboard
        ) != nil
    }

    private var visibleRules: [BrowserRule] {
        let query = rulesSelection.browserSearchQuery
        let retained = selectionQuery == query ? rulesSelection.selectedBrowserRules : []
        return browserRules.filter {
            retained.contains($0) || RuleSearchFilter.matches(
                query: query,
                fields: [$0.friendlyName, $0.value, $0.type.name, $0.sample, $0.forcedKeyboard?.name]
            )
        }
    }

    private var visibleSelection: Set<BrowserRule> {
        rulesSelection.selectedBrowserRules.intersection(visibleRules)
    }

    var body: some View {
        let _ = ruleChangeVersion
        let filteredRules = visibleRules
        let activeColumns = RuleActiveIconColumns(
            hideIndicator: filteredRules.contains { $0.hideIndicator },
            forceEnglishPunctuation: filteredRules.contains { $0.forceEnglishPunctuation },
            restoreStrategy: filteredRules.contains { $0.keyboardRestoreStrategy != nil },
            functionKeyMode: filteredRules.contains { $0.functionKeyMode != nil },
            warningBeforeKeyboard: filteredRules.contains { ruleHasWarning($0) && $0.forcedKeyboard != nil },
            forcedKeyboard: filteredRules.contains { $0.forcedKeyboard != nil },
            warningOnly: filteredRules.contains { ruleHasWarning($0) && $0.forcedKeyboard == nil }
        )
        let alignIcons = activeColumns.shouldAlign(inListWidth: rulesLayout.rulesListWidth)

        VStack(alignment: .leading, spacing: 0) {
            if !hasEnabledBrowser {
                RulePrerequisiteBanner(message: "No browsers enabled".i18n()) {
                    Button("Configure".i18n()) {
                        rulesSelection.openBrowserTogglesNonce &+= 1
                    }
                    .controlSize(.small)
                }
            } else if !preferencesVM.preferences.isEnhancedModeEnabled {
                RulePrerequisiteBanner(message: "Enhanced Mode Required".i18n()) {
                    Button("Enable".i18n()) {
                        if permissionsVM.isAccessibilityEnabled {
                            preferencesVM.update { $0.isEnhancedModeEnabled = true }
                        } else {
                            showAccessibilityRequest = true
                        }
                    }
                    .controlSize(.small)
                }
                .sheet(isPresented: $showAccessibilityRequest) {
                    AccessibilityPermissionRequestView(isPresented: $showAccessibilityRequest)
                }
            }

            VStack(spacing: 0) {
                if browserRules.isEmpty {
                    RuleListEmptyState(
                        systemImage: "safari",
                        title: "No Browser Rules".i18n(),
                        message: "Add a browser rule to switch input sources by website.".i18n(),
                        actionTitle: "Add Rule".i18n(),
                        action: addRule
                    )
                } else if filteredRules.isEmpty {
                    RuleListEmptyState(
                        systemImage: "magnifyingglass",
                        title: "No Matching Rules".i18n(),
                        message: String(format: "No items match \"%@\".".i18n(), rulesSelection.browserSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)),
                        actionTitle: "Clear Search".i18n(),
                        action: { rulesSelection.browserSearchQuery = "" }
                    )
                } else {
                    List(filteredRules, id: \.self, selection: $rulesSelection.selectedBrowserRules) { rule in
                        BrowserRuleRow(
                            isSelected: rulesSelection.selectedBrowserRules.contains(rule),
                            alignIcons: alignIcons,
                            activeColumns: activeColumns,
                            rule: rule
                        )
                        .contextMenu {
                            Button(rule.disabled ? "Enable".i18n() : "Disable".i18n()) {
                                preferencesVM.setBrowserRuleDisabled(rule, !rule.disabled)
                            }
                            Button("Duplicate".i18n()) {
                                duplicateRule(rule)
                            }
                            Button("Reset Settings".i18n()) {
                                preferencesVM.resetBrowserRuleSettings(rule)
                            }
                            Divider()
                            Button("Delete".i18n(), role: .destructive) {
                                if rulesSelection.selectedBrowserRules.contains(rule) {
                                    requestRemoveRules()
                                } else {
                                    preferencesVM.deleteBrowserRule(rule)
                                }
                            }
                        }
                    }
                    .hideRuleListScrollBackground()
                    .onDeleteCommand(perform: requestRemoveRules)
                }
            }
            .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))

            RuleListBottomBar(
                onAdd: addRule,
                onRemove: requestRemoveRules,
                isRemoveDisabled: rulesSelection.selectedBrowserRules.isEmpty
            )
        }
        .alert(
            String(format: "Delete %@ Rules?".i18n(), "\(rulesSelection.selectedBrowserRules.count)"),
            isPresented: $showBulkDeleteConfirmation
        ) {
            Button("Cancel".i18n(), role: .cancel) {}
            Button("Delete".i18n(), role: .destructive) {
                removeRulesNow()
            }
        } message: {
            Text("Delete Multiple Rules Message".i18n())
        }
        .reconcileRuleSelection(
            $rulesSelection.selectedBrowserRules,
            visible: filteredRules,
            query: rulesSelection.browserSearchQuery,
            selectionQuery: $selectionQuery
        )
        .onReceive(preferencesVM.runtimeRuleChanges) {
            ruleChangeVersion &+= 1
        }
    }

    static func addNewRule(preferencesVM: PreferencesVM, rulesSelection: RulesSelectionState) {
        rulesSelection.browserSearchQuery = ""
        let rule = preferencesVM.addBrowserRule(
            type: .domain,
            value: "",
            sample: "",
            inputSourceId: "",
            hideIndicator: false,
            keyboardRestoreStrategy: nil
        )
        rulesSelection.selectedBrowserRules = [rule]
        rulesSelection.focusPrimaryFieldNonce &+= 1
    }

    func duplicateRule(_ rule: BrowserRule) {
        let copy = preferencesVM.addBrowserRule(
            type: rule.type,
            value: rule.value ?? "",
            sample: rule.sample ?? "",
            inputSourceId: rule.inputSourceId ?? PickerItem.empty.id,
            hideIndicator: rule.hideIndicator,
            keyboardRestoreStrategy: rule.keyboardRestoreStrategy
        )
        if let friendlyName = rule.friendlyName, !friendlyName.isEmpty {
            preferencesVM.setBrowserRuleFriendlyName(copy, friendlyName)
        }
        if rule.forceEnglishPunctuation {
            preferencesVM.setBrowserRuleForceEnglishPunctuation(copy, true)
        }
        if let mode = rule.functionKeyMode {
            preferencesVM.setBrowserRuleFunctionKeyMode(copy, mode)
        }
        if rule.disabled {
            preferencesVM.setBrowserRuleDisabled(copy, true)
        }
        rulesSelection.browserSearchQuery = ""
        rulesSelection.selectedBrowserRules = [copy]
    }

    func addRule() {
        Self.addNewRule(preferencesVM: preferencesVM, rulesSelection: rulesSelection)
    }

    func requestRemoveRules() {
        let count = visibleSelection.count
        guard count > 0 else { return }
        if RuleDeletionPolicy.requiresConfirmation(count: count) {
            showBulkDeleteConfirmation = true
        } else {
            removeRulesNow()
        }
    }

    func removeRulesNow() {
        for selectedRule in visibleSelection {
            preferencesVM.deleteBrowserRule(selectedRule)
        }
        rulesSelection.selectedBrowserRules.removeAll()
    }
}

struct BrowserRulesSettingsView: View {
    @StateObject private var rulesSelection = RulesSelectionState()
    @StateObject private var rulesLayout = RulesLayoutState()

    var body: some View {
        HStack(spacing: 0) {
            BrowserRulesListColumn()
                .frame(width: RuleSplitMetrics.rulesListMinWidth)
            Divider()
            BrowserRuleDetailPane(selectedRules: $rulesSelection.selectedBrowserRules)
        }
        .environmentObject(rulesSelection)
        .environmentObject(rulesLayout)
    }
}

struct BrowserAddressBarPopoverView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM

    private var inputSourceItems: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Default Keyboard for Address Bar".i18n())
                    .fontWeight(.medium)

                if !preferencesVM.preferences.isEnhancedModeEnabled {
                    EnhancedModeRequiredBadge()
                }
            }

            PopUpButtonPicker<PickerItem?>(
                items: inputSourceItems,
                width: 220,
                isItemSelected: {
                    $0?.id == (preferencesVM.browserAddressDefaultKeyboard?.persistentIdentifier ?? PickerItem.empty.id)
                },
                getTitle: { $0?.title ?? "" },
                getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                getToolTip: { $0?.toolTip },
                onSelect: { index in
                    let selected = inputSourceItems[index]
                    preferencesVM.update {
                        $0.browserAddressDefaultKeyboardId = selected.id
                    }
                }
            )
            .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)
        }
        .padding(14)
    }
}

struct BrowserTogglesPopoverView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var rulesSelection: RulesSelectionState

    private var installedBrowsers: [Browser] {
        Browser.allCases
            .sorted { $0.rawValue < $1.rawValue }
            .filter { NSApplication.isBrowserInstalled($0.rawValue) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if installedBrowsers.isEmpty {
                Text("None".i18n())
                    .foregroundColor(.secondary)
            } else {
                ForEach(installedBrowsers, id: \.rawValue) { browser in
                    HStack(spacing: 8) {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.rawValue) {
                            SwiftUI.Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 18, height: 18)
                        }
                        Text(browser.displayName)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        Toggle("", isOn: isEnableFor(browser))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel(browser.displayName)
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 220, alignment: .leading)
    }

    func isEnableFor(_ browser: Browser) -> Binding<Bool> {
        Binding(
            get: { preferencesVM.isBrowserEnabled(browser) },
            set: { enableFor(browser, enable: $0) }
        )
    }

    func enableFor(_ browser: Browser, enable: Bool) {
        if enable {
            if permissionsVM.isAccessibilityEnabled {
                Self.setBrowser(browser, enabled: true, in: preferencesVM)
            } else {
                rulesSelection.pendingBrowserPermission = browser
            }
        } else {
            Self.setBrowser(browser, enabled: false, in: preferencesVM)
        }
    }

    static func setBrowser(_ browser: Browser, enabled isEnable: Bool, in preferencesVM: PreferencesVM) {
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
            case .EgoLite:
                $0.isEnableURLSwitchForEgoLite = isEnable
            }
        }
    }
}

struct BrowserRuleDetailPane: View {
    @Binding var selectedRules: Set<BrowserRule>
    var onAdd: (() -> Void)? = nil

    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState

    @FocusState private var isValueFocused: Bool
    @State private var value: String = ""
    @State private var friendlyName: String = ""
    @State private var sampleValue: String = ""
    @State private var ruleType: BrowserRuleType = .domainSuffix
    @State private var isDisabled = false
    @State private var inputSourceItem: PickerItem? = PickerItem.empty
    @State private var functionKeyModeItem: PickerItem? = nil
    @State private var restoreStrategyItem: PickerItem? = nil
    @State private var hideIndicatorState = NSToggleViewState.off
    @State private var forceEnglishPunctuationState = NSToggleViewState.off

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
        PickerItem(id: "default", title: "Default".i18n(), toolTip: nil)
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
        PickerItem(id: "default", title: "Default".i18n(), toolTip: nil)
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
        Group {
            if selectedRules.isEmpty {
                RuleDetailEmptyState(
                    systemImage: "safari",
                    title: "No Rule Selected".i18n(),
                    message: "Select a rule from the list or click + to add a new one.".i18n(),
                    actionTitle: onAdd != nil ? "Add Rule".i18n() : nil,
                    action: onAdd
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading) {
                        if let rule = singleRule {
                            let displayTitle = rule.displayTitle.isEmpty ? "New Rule".i18n() : rule.displayTitle
                            RuleDetailContextHeader(
                                title: displayTitle,
                                isDisabled: isDisabled,
                                iconSize: 32,
                                icon: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.accentColor.opacity(0.14))
                                        SwiftUI.Image(systemName: "safari")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                },
                                subtitle: {
                                    Text(rule.type.name)
                                        .font(.system(size: 10, weight: .medium))
                                        .lineLimit(1)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .foregroundColor(.accentColor)
                                        .background(Color.accentColor.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .fixedSize()
                                }
                            )

                            let hasMissingKeyboard = !(rule.inputSourceId ?? "").isEmpty && rule.forcedKeyboard == nil
                            if let warning = RuleWarningReason.browserRuleWarning(
                                value: rule.value,
                                hasConfiguredAction: rule.hasConfiguredAction,
                                hasMissingKeyboard: hasMissingKeyboard
                            ) {
                                RuleWarningBanner(message: warning)
                                    .padding(.top, 4)
                            }
                        } else {
                            RuleDetailMultiSelectHeader(
                                title: String(format: "%@ Rule(s) Selected".i18n(), "\(selectedRules.count)"),
                                subtitle: "Changes below apply to all selected rules.".i18n()
                            )
                        }

                        if singleRule != nil {
                            Divider()
                                .padding(.vertical, 4)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Match".i18n())
                                    .fontWeight(.medium)

                                HStack {
                                    Text("Rule Type".i18n() + ":")
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                        .fixedSize()

                                    PopUpButtonPicker<BrowserRuleType>(
                                        items: ruleTypes,
                                        allowCompression: false,
                                        isItemSelected: { $0 == ruleType },
                                        getTitle: { $0.name },
                                        getToolTip: { $0.explanation },
                                        onSelect: { index in
                                            ruleType = ruleTypes[index]
                                            saveMatchFields()
                                        }
                                    )
                                    .frame(maxWidth: .infinity)

                                    QuestionButton(
                                        content: {
                                            SwiftUI.Image(systemName: "questionmark")
                                                .font(.system(size: 11, weight: .bold))
                                        },
                                        popover: { _ in
                                            Text(.init(ruleType.explanation))
                                                .font(.body)
                                                .lineSpacing(3)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .padding(14)
                                        }
                                    )
                                    .fixedSize()
                                }

                                HStack {
                                    TextField(ruleType.placeholder, text: $value)
                                        .textFieldStyle(.roundedBorder)
                                        .focused($isValueFocused)
                                        .onChange(of: value) { _ in
                                            saveMatchFields()
                                        }

                                    QuestionButton(
                                        helpText: "Validate".i18n(),
                                        content: {
                                            if let url = sampleURL, !value.isEmpty {
                                                let isValid = BrowserRule.validate(type: ruleType, url: url, value: value)
                                                SwiftUI.Image(systemName: isValid ? "checkmark" : "xmark")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundColor(isValid ? .green : .red)
                                            } else {
                                                SwiftUI.Image(systemName: "checkmark.shield")
                                                    .font(.system(size: 11, weight: .semibold))
                                            }
                                        },
                                        popover: { _ in
                                            VStack(alignment: .leading, spacing: 10) {
                                                Text("Validate".i18n())
                                                    .font(.headline)

                                                TextField("Sample URL".i18n(), text: $sampleValue)
                                                    .textFieldStyle(.roundedBorder)
                                                    .onChange(of: sampleValue) { _ in
                                                        saveMatchFields()
                                                    }

                                                if !sampleValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                                    if let url = sampleURL, !value.isEmpty {
                                                        let isValid = BrowserRule.validate(type: ruleType, url: url, value: value)
                                                        HStack(spacing: 6) {
                                                            SwiftUI.Image(systemName: isValid ? "checkmark.circle.fill" : "xmark.circle.fill")
                                                                .foregroundColor(isValid ? .green : .red)
                                                            Text((isValid ? "Matched" : "Not Matched").i18n())
                                                                .font(.callout)
                                                                .foregroundColor(isValid ? .green : .red)
                                                        }
                                                    } else if sampleURL == nil {
                                                        HStack(spacing: 6) {
                                                            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                                                                .foregroundColor(.orange)
                                                            Text("Invalid URL".i18n())
                                                                .font(.callout)
                                                                .foregroundColor(.secondary)
                                                        }
                                                    }
                                                }
                                            }
                                            .padding(14)
                                        }
                                    )
                                    .fixedSize()
                                }

                                if ruleType == .urlRegex {
                                    TextField("Friendly Name".i18n(), text: $friendlyName)
                                        .textFieldStyle(.roundedBorder)
                                        .onChange(of: friendlyName) { _ in
                                            saveFriendlyName()
                                        }
                                }
                            }
                        }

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

                            PopUpButtonPicker<PickerItem?>(
                                items: restoreStrategyItems,
                                isItemEnabled: { $0?.id != "mixed" },
                                isItemSelected: { $0 == restoreStrategyItem },
                                getTitle: { $0?.title ?? "" },
                                getToolTip: { $0?.toolTip },
                                onSelect: handleSelectRestoreStrategy
                            )
                        }

                        Divider()
                            .padding(.vertical, 4)

                        VStack(alignment: .leading) {
                            Text("Indicator".i18n())
                                .fontWeight(.medium)

                            NSToggleView(
                                label: "Hide Indicator".i18n(),
                                state: hideIndicatorState,
                                onStateUpdate: handleToggleHideIndicator
                            )
                            .fixedSize()
                        }

                        Divider()
                            .padding(.vertical, 4)

                        VStack(alignment: .leading) {
                            HStack {
                                Text("Punctuation".i18n())
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                                    .fixedSize()
                                Spacer(minLength: 8)
                                EnhancedModeRequiredBadge()
                            }

                            NSToggleView(
                                label: "Force English Punctuation".i18n(),
                                state: forceEnglishPunctuationState,
                                onStateUpdate: handleToggleForceEnglishPunctuation
                            )
                            .fixedSize()
                            .disabled(!preferencesVM.preferences.isEnhancedModeEnabled && forceEnglishPunctuationState == .off)

                            if selectedRules.contains(where: \.forceEnglishPunctuation) {
                                PunctuationPermissionBanner(permissions: preferencesVM.permissionsVM)
                            }
                        }

                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .scrollBounceBehaviorBasedOnSize()
            }
        }
        .onAppear(perform: syncFromSelection)
        .onChange(of: selectedRules) { _ in
            syncFromSelection()
        }
        .onChange(of: rulesSelection.focusPrimaryFieldNonce) { _ in
            if singleRule != nil {
                DispatchQueue.main.async {
                    isValueFocused = true
                }
            }
        }
        .onReceive(preferencesVM.runtimeRuleChanges) {
            syncActions()
        }
        .onReceive(preferencesVM.undoRedoChanges) { _ in
            syncFromSelection()
        }
    }

    private func syncFromSelection() {
        if let rule = singleRule {
            value = rule.value ?? ""
            friendlyName = rule.friendlyName ?? ""
            sampleValue = rule.sample ?? ""
            ruleType = rule.type
        } else {
            value = ""
            friendlyName = ""
            sampleValue = ""
            ruleType = .domainSuffix
        }

        syncActions()
    }

    private func syncActions() {
        isDisabled = singleRule?.disabled == true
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
        guard rule.type != ruleType
            || (rule.value ?? "") != value
            || (rule.sample ?? "") != sampleValue
        else { return }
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

    private func saveFriendlyName() {
        guard let rule = singleRule else { return }
        guard (rule.friendlyName ?? "") != friendlyName else { return }
        preferencesVM.setBrowserRuleFriendlyName(rule, friendlyName)
    }

    private func handleSelectKeyboard(_ index: Int) {
        let selection = inputSourceItems[index]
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
        if forceEnglishPunctuationState == .on || !preferencesVM.preferences.isEnhancedModeEnabled {
            for rule in selectedRules {
                preferencesVM.setBrowserRuleForceEnglishPunctuation(rule, false)
            }
            forceEnglishPunctuationState = .off
            return .off
        } else {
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
}
