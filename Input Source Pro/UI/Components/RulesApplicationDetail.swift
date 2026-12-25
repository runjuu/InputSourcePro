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
    var onAdd: (() -> Void)? = nil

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
        Group {
            if selectedApp.isEmpty {
                RuleDetailEmptyState(
                    systemImage: "square.grid.2x2",
                    title: "No App Selected".i18n(),
                    message: "Select an app from the list or click + to add one.".i18n(),
                    actionTitle: onAdd != nil ? "Add App".i18n() : nil,
                    action: onAdd
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading) {
                        if selectedApp.count == 1, let app = selectedApp.first {
                            RuleDetailContextHeader(
                                title: app.displayName,
                                isDisabled: app.disabled,
                                iconSize: 36,
                                icon: {
                                    if let image = app.image {
                                        SwiftUI.Image(nsImage: image)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                    } else {
                                        SwiftUI.Image(systemName: "app.dashed")
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .foregroundStyle(.secondary)
                                    }
                                },
                                subtitle: {
                                    if let bundleId = app.bundleId, !bundleId.isEmpty {
                                        Text(bundleId)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                    }
                                }
                            )
                        } else {
                            RuleDetailMultiSelectHeader(
                                title: String(format: "%@ App(s) Selected".i18n(), "\(selectedApp.count)"),
                                subtitle: "Changes below apply to all selected apps.".i18n()
                            )
                        }

                        if selectedApp.contains(where: { preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) }) {
                            RuleWarningBanner(message: "Enhanced Mode is required for this app rule.".i18n()) {
                                EnhancedModeRequiredBadge()
                            }
                            .padding(.top, 4)
                        }

                        Divider()
                            .padding(.vertical, 4)

                        VStack(alignment: .leading) {
                            Text("Default Keyboard".i18n())
                                .fontWeight(.medium)

                            PopUpButtonPicker<PickerItem?>(
                                items: items,
                                isItemEnabled: { $0?.id != "mixed" },
                                isItemSelected: { $0 == forceKeyboard },
                                getTitle: { $0?.title ?? "" },
                                getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                                getToolTip: { $0?.toolTip },
                                onSelect: handleSelect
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
                                state: hideIndicator,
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
                                state: forceEnglishPunctuation,
                                onStateUpdate: handleToggleForceEnglishPunctuation
                            )
                            .fixedSize()
                            .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)

                            if selectedApp.contains(where: { $0.forceEnglishPunctuation }) && !PermissionsVM.checkInputMonitoring(prompt: false) {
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
        .onChange(of: selectedApp) { _ in
            syncFromSelection()
        }
        .onReceive(preferencesVM.undoRedoChanges) { _ in
            syncFromSelection()
        }
    }

    private func syncFromSelection() {
        updateForceKeyboardId()
        updateRestoreStrategyItem()
        updateHideIndicatorState()
        updateForceEnglishPunctuationState()
        updateFunctionKeyModeItem()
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
}
