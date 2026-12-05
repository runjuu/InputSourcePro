import SwiftUI

struct TerminalRulesSettingsView: View {
    @State var isPresented = false

    @State var selectedRuleIds = Set<UUID>()

    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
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
                .frame(width: 268)
                .border(width: 1, edges: [.trailing], color: Color(NSColor.gridColor))

                TerminalRuleDetailPane(selectedRuleIds: $selectedRuleIds)

                Spacer(minLength: 0)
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
            .sheet(isPresented: $isPresented, content: {
                TerminalRuleEditView(isPresented: $isPresented, rule: nil)
            })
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
        isPresented = true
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
    @State private var doRestoreKeyboardState = NSToggleViewState.off
    @State private var doNotRestoreKeyboardState = NSToggleViewState.off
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text(String(format: "%@ Rule(s) Selected".i18n(), "\(selectedRules.count)"))
                    .font(.subheadline.monospacedDigit())
                    .opacity(0.5)
                    .padding(.bottom, 5)

                VStack(alignment: .leading) {
                    Text("Program Name".i18n())
                        .fontWeight(.medium)

                    TextField("claude", text: $program)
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
    }

    private func saveProgramName() {
        guard var rule = singleRule else { return }
        let trimmed = program.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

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

    private func handleToggleDoNotRestoreKeyboard() -> NSControl.StateValue {
        switch doNotRestoreKeyboardState {
        case .on:
            for var rule in selectedRules {
                rule.keyboardRestoreStrategy = nil
                preferencesVM.saveTerminalRule(rule)
            }
            doNotRestoreKeyboardState = .off
            return .off
        case .off, .mixed:
            for var rule in selectedRules {
                rule.keyboardRestoreStrategy = .UseDefaultKeyboardInstead
                preferencesVM.saveTerminalRule(rule)
            }
            doNotRestoreKeyboardState = .on
            return .on
        }
    }

    private func handleToggleDoRestoreKeyboard() -> NSControl.StateValue {
        switch doRestoreKeyboardState {
        case .on:
            for var rule in selectedRules {
                rule.keyboardRestoreStrategy = nil
                preferencesVM.saveTerminalRule(rule)
            }
            doRestoreKeyboardState = .off
            return .off
        case .off, .mixed:
            for var rule in selectedRules {
                rule.keyboardRestoreStrategy = .RestorePreviouslyUsedOne
                preferencesVM.saveTerminalRule(rule)
            }
            doRestoreKeyboardState = .on
            return .on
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
