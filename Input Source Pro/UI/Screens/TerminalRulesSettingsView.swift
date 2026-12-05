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
                    .padding()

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
    @State private var enabledState = NSToggleViewState.on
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

    private var inputSourceItems: [PickerItem] {
        [isKeyboardMixed ? PickerItem.mixed : nil, PickerItem.empty].compactMap { $0 }
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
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
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelectKeyboard
                    )
                }

                Divider()
                    .padding(.vertical, 4)

                VStack(alignment: .leading) {
                    Text("Enabled".i18n())
                        .fontWeight(.medium)

                    NSToggleView(
                        label: "Enabled".i18n(),
                        state: enabledState,
                        onStateUpdate: handleToggleEnabled
                    )
                    .fixedSize()
                }

                Spacer()
            }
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

        let enabledSet = Set(selectedRules.map { !$0.disabled })
        if enabledSet.count > 1 {
            enabledState = .mixed
        } else {
            enabledState = enabledSet.first == true ? .on : .off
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

    private func handleToggleEnabled() -> NSControl.StateValue {
        switch enabledState {
        case .on:
            for var rule in selectedRules {
                rule.disabled = true
                preferencesVM.saveTerminalRule(rule)
            }
            enabledState = .off
            return .off
        case .off, .mixed:
            for var rule in selectedRules {
                rule.disabled = false
                preferencesVM.saveTerminalRule(rule)
            }
            enabledState = .on
            return .on
        }
    }
}
