import SwiftUI

struct TerminalRulesListColumn: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState
    @EnvironmentObject var rulesLayout: RulesLayoutState
    @State private var showBulkDeleteConfirmation = false

    private var hasEnabledTerminal: Bool {
        Terminal.allCases
            .filter(\.isInstalled)
            .contains(where: preferencesVM.isTerminalEnabled)
    }

    private func ruleHasWarning(_ rule: TerminalRule) -> Bool {
        let hasAnyAction = rule.forcedKeyboard != nil
            || rule.hideIndicator
            || rule.forceEnglishPunctuation
            || rule.keyboardRestoreStrategy != nil
            || rule.functionKeyMode != nil
        let hasMissingKeyboard = !(rule.inputSourceId ?? "").isEmpty && rule.forcedKeyboard == nil
        return RuleWarningReason.terminalRuleWarning(
            program: rule.program,
            hasConfiguredAction: hasAnyAction,
            hasMissingKeyboard: hasMissingKeyboard
        ) != nil
    }

    var body: some View {
        let filteredRules = preferencesVM.terminalRules.filter {
            RuleSearchFilter.matches(
                query: rulesSelection.terminalSearchQuery,
                fields: [$0.program, $0.forcedKeyboard?.name]
            )
        }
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
            if !hasEnabledTerminal {
                RulePrerequisiteBanner(message: "No terminals enabled".i18n()) {
                    Button("Configure".i18n()) {
                        rulesSelection.openTerminalTogglesNonce &+= 1
                    }
                    .controlSize(.small)
                }
            }

            VStack(spacing: 0) {
                if preferencesVM.terminalRules.isEmpty {
                    RuleListEmptyState(
                        systemImage: "terminal",
                        title: "No Terminal Rules".i18n(),
                        message: "Add a terminal rule to switch input sources by process.".i18n(),
                        actionTitle: "Add Rule".i18n(),
                        action: addRule
                    )
                } else if filteredRules.isEmpty {
                    RuleListEmptyState(
                        systemImage: "magnifyingglass",
                        title: "No Matching Rules".i18n(),
                        message: String(format: "No items match \"%@\".".i18n(), rulesSelection.terminalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)),
                        actionTitle: "Clear Search".i18n(),
                        action: { rulesSelection.terminalSearchQuery = "" }
                    )
                } else {
                    List(filteredRules, selection: $rulesSelection.selectedTerminalRuleIds) { rule in
                        TerminalRuleRow(
                            isSelected: rulesSelection.selectedTerminalRuleIds.contains(rule.id),
                            alignIcons: alignIcons,
                            activeColumns: activeColumns,
                            rule: rule
                        )
                        .contextMenu {
                            Button(rule.disabled ? "Enable".i18n() : "Disable".i18n()) {
                                var updated = rule
                                updated.disabled.toggle()
                                preferencesVM.saveTerminalRule(updated)
                            }
                            Button("Duplicate".i18n()) {
                                duplicateRule(rule)
                            }
                            Button("Reset Settings".i18n()) {
                                resetRuleSettings(rule)
                            }
                            Divider()
                            Button("Delete".i18n(), role: .destructive) {
                                if rulesSelection.selectedTerminalRuleIds.contains(rule.id) {
                                    requestRemoveRules()
                                } else {
                                    preferencesVM.deleteTerminalRules(ids: [rule.id])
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
                isRemoveDisabled: rulesSelection.selectedTerminalRuleIds.isEmpty
            )
        }
        .alert(
            String(format: "Delete %@ Rules?".i18n(), "\(rulesSelection.selectedTerminalRuleIds.count)"),
            isPresented: $showBulkDeleteConfirmation
        ) {
            Button("Cancel".i18n(), role: .cancel) {}
            Button("Delete".i18n(), role: .destructive) {
                removeRulesNow()
            }
        } message: {
            Text("Delete Multiple Rules Message".i18n())
        }
        .onAppear {
            if rulesSelection.selectedTerminalRuleIds.isEmpty, let firstRule = filteredRules.first {
                rulesSelection.selectedTerminalRuleIds = [firstRule.id]
            }
        }
        .onChange(of: rulesSelection.terminalSearchQuery) { _ in
            let visible = Set(filteredRules.map(\.id))
            let pruned = rulesSelection.selectedTerminalRuleIds.intersection(visible)
            if pruned != rulesSelection.selectedTerminalRuleIds {
                rulesSelection.selectedTerminalRuleIds = pruned
            }
        }
    }

    static func addNewRule(preferencesVM: PreferencesVM, rulesSelection: RulesSelectionState) {
        rulesSelection.terminalSearchQuery = ""
        let rule = TerminalRule(
            program: "",
            inputSourceId: nil
        )
        preferencesVM.saveTerminalRule(rule)
        rulesSelection.selectedTerminalRuleIds = [rule.id]
        rulesSelection.focusPrimaryFieldNonce &+= 1
    }

    func duplicateRule(_ rule: TerminalRule) {
        var copy = rule
        copy.id = UUID()
        copy.createdAt = Date()
        preferencesVM.saveTerminalRule(copy)
        rulesSelection.terminalSearchQuery = ""
        rulesSelection.selectedTerminalRuleIds = [copy.id]
    }

    func resetRuleSettings(_ rule: TerminalRule) {
        var updated = rule
        updated.inputSourceId = nil
        updated.hideIndicator = false
        updated.forceEnglishPunctuation = false
        updated.functionKeyMode = nil
        updated.keyboardRestoreStrategyRaw = nil
        preferencesVM.saveTerminalRule(updated)
    }

    func addRule() {
        Self.addNewRule(preferencesVM: preferencesVM, rulesSelection: rulesSelection)
    }

    func requestRemoveRules() {
        let count = rulesSelection.selectedTerminalRuleIds.count
        guard count > 0 else { return }
        if RuleDeletionPolicy.requiresConfirmation(count: count) {
            showBulkDeleteConfirmation = true
        } else {
            removeRulesNow()
        }
    }

    func removeRulesNow() {
        preferencesVM.deleteTerminalRules(ids: rulesSelection.selectedTerminalRuleIds)
        rulesSelection.selectedTerminalRuleIds.removeAll()
    }
}

struct TerminalRulesSettingsView: View {
    @StateObject private var rulesSelection = RulesSelectionState()
    @StateObject private var rulesLayout = RulesLayoutState()

    var body: some View {
        HStack(spacing: 0) {
            TerminalRulesListColumn()
                .frame(width: RuleSplitMetrics.rulesListMinWidth)
            Divider()
            TerminalRuleDetailPane(selectedRuleIds: $rulesSelection.selectedTerminalRuleIds)
        }
        .environmentObject(rulesSelection)
        .environmentObject(rulesLayout)
    }
}

struct TerminalTogglesPopoverView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    private var installedTerminals: [Terminal] {
        Terminal.allCases.filter(\.isInstalled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if installedTerminals.isEmpty {
                Text("None".i18n())
                    .foregroundColor(.secondary)
            } else {
                ForEach(installedTerminals, id: \.rawValue) { terminal in
                    HStack(spacing: 8) {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminal.rawValue) {
                            SwiftUI.Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 18, height: 18)
                        }
                        Text(terminal.displayName)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        Toggle("", isOn: isEnableFor(terminal))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                            .accessibilityLabel(terminal.displayName)
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 220, alignment: .leading)
    }

    func isEnableFor(_ terminal: Terminal) -> Binding<Bool> {
        Binding(
            get: { preferencesVM.isTerminalEnabled(terminal) },
            set: { preferencesVM.setTerminal(terminal, enabled: $0) }
        )
    }
}

struct TerminalProgramControlHelpView: View {
    /// The `isp:` protocol, see `TerminalControlCommand`.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Enable your terminal, then send one command per line to control the input source in your pane.".i18n())
            Text("~/Library/Application Support/Input Source Pro/terminal-control")
                .font(.system(.body, design: .monospaced))

            VStack(alignment: .leading, spacing: 4) {
                ForEach([
                    ("isp:<pid>:select:<id>", "Switch to the input source"),
                    ("isp:<pid>:push:<id>", "Remember the current input source, then switch"),
                    ("isp:<pid>:pop", "Switch back to the remembered input source"),
                    ("isp:<pid>:release", "Hand the pane back to the rules"),
                ], id: \.0) { command, meaning in
                    // Grid needs macOS 13; the deployment target is 12
                    HStack(spacing: 12) {
                        Text(command)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 190, alignment: .leading)
                        Text(meaning.i18n()).foregroundColor(.secondary)
                    }
                }
            }

            Text("<pid> is a process running in that pane; <id> is an input source ID such as com.apple.keylayout.ABC. For program control in Alacritty, use one window per Alacritty process. Panes inside Zellij are not supported.".i18n())
                .foregroundColor(.secondary)
        }
        .textSelection(.enabled)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding()
    }
}

struct TerminalRuleDetailPane: View {
    @Binding var selectedRuleIds: Set<UUID>
    var onAdd: (() -> Void)? = nil

    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState

    @FocusState private var isProgramFocused: Bool
    @State private var program: String = ""
    @State private var inputSourceItem: PickerItem? = PickerItem.empty
    @State private var functionKeyModeItem: PickerItem? = nil
    @State private var restoreStrategyItem: PickerItem? = nil
    @State private var hideIndicatorState = NSToggleViewState.off
    @State private var forceEnglishPunctuationState = NSToggleViewState.off

    private var selectedRules: [TerminalRule] {
        preferencesVM.terminalRules.filter { selectedRuleIds.contains($0.id) }
    }

    private var singleRule: TerminalRule? {
        selectedRules.count == 1 ? selectedRules.first : nil
    }

    private var isKeyboardMixed: Bool {
        Set(selectedRules.map { $0.forcedKeyboard?.persistentIdentifier }).count > 1
    }

    private var isFunctionKeyModeMixed: Bool {
        Set(selectedRules.map(\.functionKeyMode)).count > 1
    }

    private var isRestoreStrategyMixed: Bool {
        Set(selectedRules.map(\.keyboardRestoreStrategy)).count > 1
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

    var body: some View {
        Group {
            if selectedRules.isEmpty {
                RuleDetailEmptyState(
                    systemImage: "terminal",
                    title: "No Rule Selected".i18n(),
                    message: "Select a rule from the list or click + to add a new one.".i18n(),
                    actionTitle: onAdd != nil ? "Add Rule".i18n() : nil,
                    action: onAdd
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading) {
                        if let rule = singleRule {
                            let trimmedProgram = rule.program.trimmingCharacters(in: .whitespacesAndNewlines)
                            let displayTitle = trimmedProgram.isEmpty ? "New Rule".i18n() : trimmedProgram
                            RuleDetailContextHeader(
                                title: displayTitle,
                                isDisabled: rule.disabled,
                                iconSize: 32,
                                icon: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.secondary.opacity(0.16))
                                        SwiftUI.Image(systemName: "terminal")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.primary)
                                    }
                                },
                                subtitle: {
                                    Text("Terminal Process".i18n())
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            )

                            let hasAnyAction = rule.forcedKeyboard != nil
                                || rule.hideIndicator
                                || rule.forceEnglishPunctuation
                                || rule.keyboardRestoreStrategy != nil
                                || rule.functionKeyMode != nil
                            let hasMissingKeyboard = !(rule.inputSourceId ?? "").isEmpty && rule.forcedKeyboard == nil
                            if let warning = RuleWarningReason.terminalRuleWarning(
                                program: rule.program,
                                hasConfiguredAction: hasAnyAction,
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

                            VStack(alignment: .leading) {
                                Text("Process Name".i18n())
                                    .fontWeight(.medium)

                                TextField("Process Name".i18n(), text: $program)
                                    .textFieldStyle(.roundedBorder)
                                    .focused($isProgramFocused)
                                    .onChange(of: program) { _ in
                                        saveProgramName()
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
                            .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)

                            if selectedRules.contains(where: \.forceEnglishPunctuation) && !PermissionsVM.checkInputMonitoring(prompt: false) {
                                InputMonitoringPermissionBanner()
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
        .onChange(of: selectedRuleIds) { _ in
            syncFromSelection()
        }
        .onChange(of: rulesSelection.focusPrimaryFieldNonce) { _ in
            if singleRule != nil {
                DispatchQueue.main.async {
                    isProgramFocused = true
                }
            }
        }
        .onReceive(preferencesVM.undoRedoChanges) { _ in
            syncFromSelection()
        }
    }

    private func syncFromSelection() {
        program = singleRule?.program ?? ""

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

        let modeSet = Set(selectedRules.map(\.functionKeyMode))
        if modeSet.count > 1 {
            functionKeyModeItem = PickerItem.mixed
        } else if let mode = modeSet.first ?? nil {
            functionKeyModeItem = functionKeyOptionItems.first(where: { $0.id == mode.rawValue }) ?? functionKeyDefaultItem
        } else {
            functionKeyModeItem = functionKeyDefaultItem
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
    }

    private func saveProgramName() {
        guard var rule = singleRule else { return }
        let trimmed = program.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != rule.program else { return }

        rule.program = trimmed
        preferencesVM.saveTerminalRule(rule)
    }

    private func handleSelectKeyboard(_ index: Int) {
        let selection = inputSourceItems[index]
        inputSourceItem = selection
        let updated = selectedRules.map { rule -> TerminalRule in
            var copy = rule
            copy.inputSourceId = selection == PickerItem.empty ? nil : selection.id
            return copy
        }
        preferencesVM.saveTerminalRules(updated)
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

        let updated = selectedRules.map { rule -> TerminalRule in
            var copy = rule
            copy.functionKeyMode = mode
            return copy
        }
        preferencesVM.saveTerminalRules(updated)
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

        let updated = selectedRules.map { rule -> TerminalRule in
            var copy = rule
            copy.keyboardRestoreStrategy = strategy
            return copy
        }
        preferencesVM.saveTerminalRules(updated)
    }

    private func handleToggleHideIndicator() -> NSControl.StateValue {
        switch hideIndicatorState {
        case .on:
            let updated = selectedRules.map { rule -> TerminalRule in
                var copy = rule
                copy.hideIndicator = false
                return copy
            }
            preferencesVM.saveTerminalRules(updated)
            hideIndicatorState = .off
            return .off
        case .off, .mixed:
            let updated = selectedRules.map { rule -> TerminalRule in
                var copy = rule
                copy.hideIndicator = true
                return copy
            }
            preferencesVM.saveTerminalRules(updated)
            hideIndicatorState = .on
            return .on
        }
    }

    private func handleToggleForceEnglishPunctuation() -> NSControl.StateValue {
        switch forceEnglishPunctuationState {
        case .on:
            let updated = selectedRules.map { rule -> TerminalRule in
                var copy = rule
                copy.forceEnglishPunctuation = false
                return copy
            }
            preferencesVM.saveTerminalRules(updated)
            forceEnglishPunctuationState = .off
            return .off
        case .off, .mixed:
            let updated = selectedRules.map { rule -> TerminalRule in
                var copy = rule
                copy.forceEnglishPunctuation = true
                return copy
            }
            preferencesVM.saveTerminalRules(updated)
            forceEnglishPunctuationState = .on

            if !PermissionsVM.checkInputMonitoring(prompt: false) {
                PermissionsVM.checkInputMonitoring(prompt: true)
            }
            return .on
        }
    }
}
