import SwiftUI

// 新增 ToggleLabel 组件

struct ToggleLabel: View {
    let systemImageName: String
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            RuleSettingIcon(systemName: systemImageName)
            Text(text)
        }
    }
}

struct ApplicationDetail: View {
    @Binding var selectedApp: Set<AppRule>

    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM

    @State var forceKeyboard: PickerItem?
    @State var restoreStrategyItem: PickerItem?
    @State var hideIndicator = NSToggleViewState.off
    @State var forceEnglishPunctuation = NSToggleViewState.off
    @State var functionKeyModeItem: PickerItem?

    var mixed: Bool {
        Set(selectedApp.map { $0.forcedKeyboard?.persistentIdentifier }).count > 1
    }

    var isFunctionKeyModeMixed: Bool {
        Set(selectedApp.map { $0.functionKeyMode }).count > 1
    }

    private func restoreStrategy(for app: AppRule) -> KeyboardRestoreStrategy? {
        if app.doNotRestoreKeyboard {
            return .UseDefaultKeyboardInstead
        }
        if app.doRestoreKeyboard {
            return .RestorePreviouslyUsedOne
        }
        return nil
    }

    var isRestoreStrategyMixed: Bool {
        Set(selectedApp.map { restoreStrategy(for: $0) }).count > 1
    }

    var items: [PickerItem] {
        [mixed ? PickerItem.mixed : nil, PickerItem.empty].compactMap { $0 }
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
    }

    var functionKeyItems: [PickerItem] {
        [isFunctionKeyModeMixed ? PickerItem.mixed : nil, functionKeyDefaultItem].compactMap { $0 }
            + functionKeyOptionItems
    }

    var restoreStrategyDefaultItem: PickerItem {
        PickerItem(id: "default", title: "Use Global Setting".i18n(), toolTip: nil)
    }

    var restoreStrategyOptionItems: [PickerItem] {
        KeyboardRestoreStrategy.allCases.map {
            PickerItem(id: $0.rawValue, title: $0.name, toolTip: nil)
        }
    }

    var restoreStrategyItems: [PickerItem] {
        [isRestoreStrategyMixed ? PickerItem.mixed : nil, restoreStrategyDefaultItem].compactMap { $0 }
            + restoreStrategyOptionItems
    }

    var functionKeyDefaultItem: PickerItem {
        PickerItem(id: "default", title: "Use Global Setting".i18n(), toolTip: nil)
    }

    var functionKeyOptionItems: [PickerItem] {
        [
            PickerItem(id: FKeyMode.functionKeys.rawValue, title: "Use Function Keys".i18n(), toolTip: nil),
            PickerItem(id: FKeyMode.mediaKeys.rawValue, title: "Use Media Keys".i18n(), toolTip: nil),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text(String(format: "%@ App(s) Selected".i18n(), "\(selectedApp.count)"))
                    .font(.subheadline.monospacedDigit())
                    .opacity(0.5)
                    .fixedSize(horizontal: true, vertical: false)
                    .reportRuleDetailMinWidth()
                    .padding(.bottom, 5)

                VStack(alignment: .leading) {
                    Text("Default Keyboard".i18n())
                        .fontWeight(.medium)
                        .fixedSize(horizontal: true, vertical: false)
                        .reportRuleDetailMinWidth()

                    PopUpButtonPicker<PickerItem?>(
                        items: items,
                        isItemEnabled: { $0?.id != "mixed" },
                        isItemSelected: { $0 == forceKeyboard },
                        getTitle: { $0?.title ?? "" },
                        getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                        getToolTip: { $0?.toolTip },
                        onSelect: handleSelect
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
                        state: hideIndicator,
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
                        state: forceEnglishPunctuation,
                        onStateUpdate: handleToggleForceEnglishPunctuation
                    )
                    .fixedSize()
                    .reportRuleDetailMinWidth()
                    .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)
                
                if selectedApp.contains(where: { $0.forceEnglishPunctuation }) && !PermissionsVM.checkInputMonitoring(prompt: false) {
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

                if selectedApp.contains(where: { preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) }) {
                    Divider().padding(.vertical, 4)

                    EnhancedModeRequiredBadge()
                }
            }
            .padding()
        }
        .disabled(selectedApp.isEmpty)
        .onChange(of: selectedApp) { _ in
            updateForceKeyboardId()
            updateRestoreStrategyItem()
            updateHideIndicatorState()
            updateForceEnglishPunctuationState()
            updateFunctionKeyModeItem()
        }
    }

    func updateForceKeyboardId() {
        if mixed {
            forceKeyboard = PickerItem.mixed
        } else if let keyboard = selectedApp.first?.forcedKeyboard {
            forceKeyboard = PickerItem(
                id: keyboard.persistentIdentifier,
                title: keyboard.name,
                toolTip: keyboard.persistentIdentifier
            )
        } else {
            forceKeyboard = PickerItem.empty
        }
    }

    func updateRestoreStrategyItem() {
        let strategySet = Set(selectedApp.map { restoreStrategy(for: $0) })
        if strategySet.count > 1 {
            restoreStrategyItem = PickerItem.mixed
            return
        }
        if let strategy = strategySet.first ?? nil {
            restoreStrategyItem = restoreStrategyOptionItems.first { $0.id == strategy.rawValue } ?? restoreStrategyDefaultItem
        } else {
            restoreStrategyItem = restoreStrategyDefaultItem
        }
    }

    func updateHideIndicatorState() {
        let stateSet = Set(selectedApp.map { $0.hideIndicator })

        if stateSet.count > 1 {
            hideIndicator = .mixed
        } else {
            hideIndicator = stateSet.first == true ? .on : .off
        }
    }

    func updateForceEnglishPunctuationState() {
        let stateSet = Set(selectedApp.map { $0.forceEnglishPunctuation })

        if stateSet.count > 1 {
            forceEnglishPunctuation = .mixed
        } else {
            forceEnglishPunctuation = stateSet.first == true ? .on : .off
        }
    }

    func updateFunctionKeyModeItem() {
        let modeSet = Set(selectedApp.map { $0.functionKeyMode })

        if modeSet.count > 1 {
            functionKeyModeItem = PickerItem.mixed
            return
        }

        guard let mode = modeSet.first ?? nil else {
            functionKeyModeItem = functionKeyDefaultItem
            return
        }

        functionKeyModeItem = functionKeyItem(for: mode)
    }

    func handleSelect(_ index: Int) {
        forceKeyboard = items[index]

        for app in selectedApp {
            preferencesVM.setForceKeyboard(app, forceKeyboard?.id)
        }
    }

    func handleSelectRestoreStrategy(_ index: Int) {
        let selection = restoreStrategyItems[index]
        restoreStrategyItem = selection

        switch selection.id {
        case KeyboardRestoreStrategy.UseDefaultKeyboardInstead.rawValue:
            selectedApp.forEach {
                preferencesVM.setDoNotRestoreKeyboard($0, true)
                preferencesVM.setDoRestoreKeyboard($0, false)
            }
        case KeyboardRestoreStrategy.RestorePreviouslyUsedOne.rawValue:
            selectedApp.forEach {
                preferencesVM.setDoNotRestoreKeyboard($0, false)
                preferencesVM.setDoRestoreKeyboard($0, true)
            }
        default:
            selectedApp.forEach {
                preferencesVM.setDoNotRestoreKeyboard($0, false)
                preferencesVM.setDoRestoreKeyboard($0, false)
            }
        }
    }

    func handleToggleHideIndicator() -> NSControl.StateValue {
        switch hideIndicator {
        case .on:
            selectedApp.forEach { preferencesVM.setHideIndicator($0, false) }
            hideIndicator = .off
            return .off
        case .off, .mixed:
            selectedApp.forEach { preferencesVM.setHideIndicator($0, true) }
            hideIndicator = .on
            return .on
        }
    }

    func handleToggleForceEnglishPunctuation() -> NSControl.StateValue {
        switch forceEnglishPunctuation {
        case .on:
            selectedApp.forEach { preferencesVM.setForceEnglishPunctuation($0, false) }
            forceEnglishPunctuation = .off
            return .off
        case .off, .mixed:
            selectedApp.forEach { preferencesVM.setForceEnglishPunctuation($0, true) }
            forceEnglishPunctuation = .on
            
            if !PermissionsVM.checkInputMonitoring(prompt: false) {
                PermissionsVM.checkInputMonitoring(prompt: true)
            }
            return .on
        }
    }

    func handleSelectFunctionKeyMode(_ index: Int) {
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

        selectedApp.forEach { preferencesVM.setFunctionKeyMode($0, mode) }
    }

    func functionKeyItem(for mode: FKeyMode) -> PickerItem {
        functionKeyOptionItems.first(where: { $0.id == mode.rawValue }) ?? functionKeyDefaultItem
    }

    func restoreStrategyName(strategy: KeyboardRestoreStrategy) -> String {
        strategy.name + restoreStrategyTips(strategy: strategy)
    }

    func restoreStrategyTips(strategy: KeyboardRestoreStrategy) -> String {
        switch strategy {
        case .RestorePreviouslyUsedOne:
            return preferencesVM.preferences.isRestorePreviouslyUsedInputSource ? " (\("Default".i18n()))" : ""
        case .UseDefaultKeyboardInstead:
            return !preferencesVM.preferences.isRestorePreviouslyUsedInputSource ? " (\("Default".i18n()))" : ""
        }
    }
}
