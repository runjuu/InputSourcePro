import SwiftUI

struct TerminalRulesSettingsView: View {
    @State var selectedRuleIds = Set<UUID>()
    @State private var detailMinWidth: CGFloat = 240

    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        VStack(spacing: 0) {
            RulesSplitView(
                leftMinWidth: 240,
                rightMinWidth: detailMinWidth,
                idealLeftWidth: 290
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    List(preferencesVM.terminalRules, selection: $selectedRuleIds) { rule in
                        TerminalRuleRow(isSelected: selectedRuleIds.contains(rule.id), rule: rule)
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
                        .disabled(selectedRuleIds.isEmpty)

                        Spacer(minLength: 0)
                    }
                    .padding(10)
                }
            } right: {
                TerminalRuleDetailPane(selectedRuleIds: $selectedRuleIds)
                    .onRuleDetailMinWidthChange { width in
                        if width > 0 {
                            detailMinWidth = max(240, min(width, 380))
                        }
                    }
            }

            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Terminal.allCases.filter(\.isInstalled), id: \.rawValue) { terminal in
                            Toggle(isOn: isEnableFor(terminal)) {
                                Text(terminal.displayName)
                            }
                        }
                    }
                }

                QuestionMark { programControlHelp }
                    .padding(.leading, 8)
            }
            .padding(10)
            .border(width: 1, edges: [.top], color: NSColor.gridColor.color)
        }
    }

    /// The `isp:` protocol, see `TerminalControlCommand`.
    var programControlHelp: some View {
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

    func addRule() {
        let rule = TerminalRule(
            program: "",
            inputSourceId: nil
        )
        preferencesVM.saveTerminalRule(rule)
        selectedRuleIds = [rule.id]
    }

    func removeRules() {
        preferencesVM.deleteTerminalRules(ids: selectedRuleIds)
        selectedRuleIds.removeAll()
    }

    func isEnableFor(_ terminal: Terminal) -> Binding<Bool> {
        Binding(
            get: { preferencesVM.isTerminalEnabled(terminal) },
            set: { preferencesVM.setTerminal(terminal, enabled: $0) }
        )
    }
}

private struct TerminalRuleDetailPane: View {
    @Binding var selectedRuleIds: Set<UUID>

    @EnvironmentObject var preferencesVM: PreferencesVM

    @State private var program: String = ""
    @State private var inputSourceItem: PickerItem? = PickerItem.empty
    @State private var functionKeyModeItem: PickerItem? = nil
    @State private var restoreStrategyItem: PickerItem? = nil
    @State private var hideIndicatorState = NSToggleViewState.off
    @State private var forceEnglishPunctuationState = NSToggleViewState.off
    @State private var isSyncing = false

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
        ScrollView {
            VStack(alignment: .leading) {
                Text(String(format: "%@ Rule(s) Selected".i18n(), "\(selectedRules.count)"))
                    .font(.subheadline.monospacedDigit())
                    .opacity(0.5)
                    .fixedSize(horizontal: true, vertical: false)
                    .reportRuleDetailMinWidth()
                    .padding(.bottom, 5)

                VStack(alignment: .leading) {
                    Text("Process Name".i18n())
                        .fontWeight(.medium)
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

                    TextField("Process Name".i18n(), text: $program)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: program) { _ in
                            if !isSyncing { saveProgramName() }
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

                    if selectedRules.contains(where: \.forceEnglishPunctuation) && !PermissionsVM.checkInputMonitoring(prompt: false) {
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
        .onChange(of: selectedRuleIds) { _ in
            syncFromSelection()
        }
    }

    private func syncFromSelection() {
        isSyncing = true
        defer { isSyncing = false }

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

        rule.program = trimmed
        preferencesVM.saveTerminalRule(rule)
    }

    private func handleSelectKeyboard(_ index: Int) {
        let selection = inputSourceItems[index]
        inputSourceItem = selection
        for var rule in selectedRules {
            rule.inputSourceId = selection == PickerItem.empty ? nil : selection.id
            preferencesVM.saveTerminalRule(rule)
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

        for var rule in selectedRules {
            rule.functionKeyMode = mode
            preferencesVM.saveTerminalRule(rule)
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

        for var rule in selectedRules {
            rule.keyboardRestoreStrategy = strategy
            preferencesVM.saveTerminalRule(rule)
        }
    }

    private func handleToggleHideIndicator() -> NSControl.StateValue {
        switch hideIndicatorState {
        case .on:
            for var rule in selectedRules {
                rule.hideIndicator = false
                preferencesVM.saveTerminalRule(rule)
            }
            hideIndicatorState = .off
            return .off
        case .off, .mixed:
            for var rule in selectedRules {
                rule.hideIndicator = true
                preferencesVM.saveTerminalRule(rule)
            }
            hideIndicatorState = .on
            return .on
        }
    }

    private func handleToggleForceEnglishPunctuation() -> NSControl.StateValue {
        switch forceEnglishPunctuationState {
        case .on:
            for var rule in selectedRules {
                rule.forceEnglishPunctuation = false
                preferencesVM.saveTerminalRule(rule)
            }
            forceEnglishPunctuationState = .off
            return .off
        case .off, .mixed:
            for var rule in selectedRules {
                rule.forceEnglishPunctuation = true
                preferencesVM.saveTerminalRule(rule)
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
