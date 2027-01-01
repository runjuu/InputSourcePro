import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettingsView: View {
    private static let settingsSyncSectionID = "settings-sync-section"

    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    var hotKeyGroups: FetchedResults<HotKeyGroup>

    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var indicatorVM: IndicatorVM

    @State private var isShowScriptableImportGuide = false
    @State private var checkUpdatesButtonWidth: CGFloat = 140

    var items: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
            }
    }

    private var updateBadge: (title: String, symbol: String, colors: [Color]) {
        switch preferencesVM.updateStatus {
        case .unchecked, .checking:
            return ("Updates".i18n(), "arrow.triangle.2.circlepath", [Color(hex: "#8E8E93"), Color(hex: "#636366")])
        case .upToDate:
            return ("Input Source Pro is up to date.".i18n(), "checkmark.circle.fill",
                    [Color(hex: "#34C759"), Color(hex: "#248A3D")])
        case .pendingInstall, .pendingBeta:
            let title = preferencesVM.updateStatus == .pendingBeta
                ? "A downloaded beta may install on quit.".i18n()
                : "A downloaded update may still install on quit.".i18n()
            return (title, "clock.arrow.circlepath", [Color(hex: "#FF9F0A"), Color(hex: "#D97706")])
        case let .available(version):
            return (String(format: "Update available: %@".i18n(), version), "arrow.down.circle.fill",
                    [Color(hex: "#FF9F0A"), Color(hex: "#D97706")])
        }
    }

    var body: some View {
        let keyboardRestoreStrategyBinding = Binding(
            get: { preferencesVM.preferences.isRestorePreviouslyUsedInputSource ?
                KeyboardRestoreStrategy.RestorePreviouslyUsedOne :
                KeyboardRestoreStrategy.UseDefaultKeyboardInstead
            },
            set: { newValue in
                preferencesVM.update {
                    switch newValue {
                    case .RestorePreviouslyUsedOne:
                        $0.isRestorePreviouslyUsedInputSource = true
                    case .UseDefaultKeyboardInstead:
                        $0.isRestorePreviouslyUsedInputSource = false
                    }
                }
            }
        )

        let defaultFunctionKeysBinding = Binding<FKeyMode>(
            get: {
                preferencesVM.preferences.isFunctionKeysEnabled
                    ? .functionKeys
                    : .mediaKeys
            },
            set: { newValue in
                preferencesVM.update {
                    $0.isFunctionKeysEnabled = (newValue == .functionKeys)
                }
            }
        )

        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSection(title: "Default") {
                    HStack(spacing: 12) {
                        Text("Default Keyboard".i18n())
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 12)

                        PopUpButtonPicker<PickerItem>(
                            accessibilityLabel: "Default Keyboard".i18n(),
                            items: items,
                            width: 220,
                            isItemSelected: {
                                $0.id == (preferencesVM.systemWideDefaultKeyboard?.persistentIdentifier ?? PickerItem.empty.id)
                            },
                            getTitle: { $0.title },
                            getImage: { InputSource.menuIconImage(forPersistentId: $0.id) },
                            getToolTip: { $0.toolTip },
                            onSelect: handleSystemWideDefaultKeyboardSelect
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    SettingsRowDivider()

                    HStack(spacing: 12) {
                        Text("Keyboard Restore Strategy".i18n())
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 12)

                        PopUpButtonPicker<KeyboardRestoreStrategy>(
                            accessibilityLabel: "Keyboard Restore Strategy".i18n(),
                            items: KeyboardRestoreStrategy.allCases,
                            width: 220,
                            isItemSelected: { $0 == keyboardRestoreStrategyBinding.wrappedValue },
                            getTitle: { $0.name },
                            getToolTip: { $0.name },
                            onSelect: { keyboardRestoreStrategyBinding.wrappedValue = $0 }
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    SettingsRowDivider()

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Use Function Keys As".i18n())
                                .fixedSize(horizontal: false, vertical: true)

                            Text("Use Function Keys As Description".i18n())
                                .font(.callout)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 12)

                        PopUpButtonPicker<FKeyMode>(
                            accessibilityLabel: "Use Function Keys As".i18n(),
                            items: FKeyMode.allCases,
                            width: 220,
                            isItemSelected: { $0 == defaultFunctionKeysBinding.wrappedValue },
                            getTitle: { $0.displayName },
                            getToolTip: { $0.displayName },
                            onSelect: { defaultFunctionKeysBinding.wrappedValue = $0 }
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                Group {
                    SettingsSection(title: "Indicator Triggers") {
                        SettingsToggleRow(
                            title: "isActiveWhenLongpressLeftMouse".i18n(),
                            isOn: preferencesVM.binding(\.isActiveWhenLongpressLeftMouse)
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isActiveWhenSwitchInputSource".i18n(),
                            isOn: preferencesVM.binding(\.isActiveWhenSwitchInputSource)
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Display When Caps Lock Changes".i18n(),
                            isOn: preferencesVM.binding(\.isShowCapsLockStatus),
                            accessibilityLabelText: "Display When Caps Lock Changes".i18n()
                        )
                        .help("Display the input source when Caps Lock changes, with a symbol while it is on.".i18n())
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Keep Caps Lock Indicator Visible".i18n(),
                            isOn: preferencesVM.binding(\.isKeepCapsLockIndicatorVisible),
                            disabled: !preferencesVM.preferences.isShowCapsLockStatus || !preferencesVM.preferences.isEnhancedModeEnabled,
                            accessibilityLabelText: "Keep Caps Lock Indicator Visible".i18n()
                        ) {
                            EnhancedModeRequiredBadge()
                        }
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isActiveWhenSwitchApp".i18n(),
                            isOn: preferencesVM.binding(\.isActiveWhenSwitchApp)
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isActiveWhenFocusedElementChanges".i18n(),
                            isOn: preferencesVM.binding(\.isActiveWhenFocusedElementChanges),
                            disabled: !preferencesVM.preferences.isEnhancedModeEnabled
                        ) {
                            EnhancedModeRequiredBadge()
                        }
                    }

                    SettingsSection(title: "") {
                        HStack(alignment: .top, spacing: 12) {
                            Text("Display Current Input Source".i18n())
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 12)

                            ShortcutControlsRow(
                                mode: showCurrentInputSourceModeBinding(),
                                trigger: showCurrentInputSourceTriggerBinding(),
                                modifierSelection: preferencesVM.showCurrentInputSourceCombo(),
                                onModifierSelect: { selection in
                                    preferencesVM.updateShowCurrentInputSourceCombo(selection)
                                    indicatorVM.refreshShortcut()
                                },
                                recorderId: PreferencesVM.showCurrentInputSourceShortcutId,
                                groups: Array(hotKeyGroups),
                                needsAccessibilityPermission: !permissionsVM.isAccessibilityEnabled,
                                needsInputMonitoringPermission: !permissionsVM.isInputMonitoringEnabled
                            )
                            .id(PreferencesVM.showCurrentInputSourceShortcutId)
                        }
                        .padding()
                    }

                    SettingsSection(title: "") {
                        SettingsToggleRow(
                            title: "isHideWhenSwitchAppWithForceKeyboard".i18n(),
                            isOn: preferencesVM.binding(\.isHideWhenSwitchAppWithForceKeyboard),
                            disabled: !(
                                preferencesVM.preferences.isActiveWhenSwitchApp ||
                                    preferencesVM.preferences.isActiveWhenSwitchInputSource ||
                                    preferencesVM.preferences.isActiveWhenFocusedElementChanges
                            )
                        )
                    }
                }

                Group {
                    SettingsSection(title: "System") {
                        EnhancedModeToggle()
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Launch at Login".i18n(),
                            isOn: preferencesVM.binding(\.isLaunchAtLogin)
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Display Icon in Menu Bar".i18n(),
                            isOn: preferencesVM.binding(\.isShowIconInMenuBar)
                        )

                        if #available(macOS 14.0, *) {
                            SettingsRowDivider()
                            SystemInputSourceIndicatorToggle()
                        }
                    }

                    SettingsSection(title: "") {
                        let badge = updateBadge

                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: badge.colors,
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(Color.white.opacity(0.2), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
                                    .frame(width: 28, height: 28)

                                SwiftUI.Image(systemName: badge.symbol)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.white)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(badge.title)
                                    .font(.body.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)

                                if preferencesVM.updateStatus == .pendingInstall || preferencesVM.updateStatus == .pendingBeta {
                                    Text("Click “Check for Updates”, then choose “Skip This Version” if available.".i18n())
                                        .font(.callout)
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Text("Version".i18n() + " \(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
                                    .font(.callout)
                                    .foregroundColor(.secondary)
                            }

                            Spacer(minLength: 12)

                            Button("Check for Updates".i18n()) {
                                preferencesVM.checkUpdates()
                            }
                            .buttonStyle(.bordered)
                            .disabled(!preferencesVM.canChecksForUpdates)
                            .background(
                                GeometryReader { proxy in
                                    Color.clear
                                        .onAppear {
                                            if proxy.size.width > 0 {
                                                checkUpdatesButtonWidth = proxy.size.width
                                            }
                                        }
                                        .onChange(of: proxy.size.width) { newWidth in
                                            if newWidth > 0 {
                                                checkUpdatesButtonWidth = newWidth
                                            }
                                        }
                                }
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        SettingsRowDivider()

                        HStack(spacing: 12) {
                            Text("Check for Updates Frequency".i18n())

                            Spacer(minLength: 12)

                            PopUpButtonPicker<UpdateCheckFrequency>(
                                accessibilityLabel: "Check for Updates Frequency".i18n(),
                                items: UpdateCheckFrequency.allCases,
                                width: checkUpdatesButtonWidth,
                                isItemSelected: { $0 == preferencesVM.updateCheckFrequency },
                                getTitle: { $0.title },
                                getToolTip: { $0.title },
                                onSelect: preferencesVM.setUpdateCheckFrequency
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Automatically download and install updates".i18n(),
                            isOn: $preferencesVM.automaticallyDownloadsUpdates,
                            disabled: preferencesVM.updateCheckFrequency == .manual
                        )
                        .help("Download updates in the background and install them when the app quits.".i18n())
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Automatically restart after installing".i18n(),
                            isOn: $preferencesVM.automaticallyRestartsAfterUpdate,
                            disabled: !preferencesVM.canAutomaticallyRestartAfterUpdate
                        )
                        .help("When an automatic update is ready, restart silently in the background once idle without opening Settings.".i18n())
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Receive beta updates".i18n(),
                            isOn: $preferencesVM.receivesBetaUpdates
                        )
                        .help("Stable updates resume when a newer stable build is available.".i18n())
                    }
                }

                SettingsSyncAndBackupSection(
                    settingsSync: preferencesVM.settingsSync,
                    permissionsVM: permissionsVM,
                    actionColumnWidth: checkUpdatesButtonWidth,
                    isShowScriptableImportGuide: $isShowScriptableImportGuide,
                    onExport: exportSettings,
                    onImport: importSettings,
                    onShowAlert: { title, message, style, hostWindow in
                        showSettingsBackupAlert(title: title, message: message, style: style, in: hostWindow)
                    },
                    onPresentAlertSheet: { alert, hostWindow, completion in
                        presentAlertSheet(alert, on: hostWindow, completion: completion)
                    }
                )
                .id(Self.settingsSyncSectionID)
                }
                .padding()
            }
            .onAppear {
                preferencesVM.disableEnhancedModeIfUnavailable()
                scrollToSettingsSyncIfRequested(using: scrollProxy)
            }
            .onChange(of: navigationVM.scrollToSettingsSyncRequestID) { _ in
                scrollToSettingsSyncIfRequested(using: scrollProxy)
            }
        }
        .settingsScrollBackground()
    }

    private func scrollToSettingsSyncIfRequested(using proxy: ScrollViewProxy) {
        guard navigationVM.scrollToSettingsSyncRequestID != nil else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(Self.settingsSyncSectionID, anchor: .top)
            }
            navigationVM.scrollToSettingsSyncRequestID = nil
        }
    }

    func showCurrentInputSourceModeBinding() -> Binding<ShortcutTriggerMode> {
        Binding(
            get: { preferencesVM.showCurrentInputSourceMode() },
            set: { newValue in
                preferencesVM.updateShowCurrentInputSourceMode(newValue)
                indicatorVM.refreshShortcut()
            }
        )
    }

    func showCurrentInputSourceTriggerBinding() -> Binding<SingleModifierTrigger> {
        Binding(
            get: { preferencesVM.showCurrentInputSourceTrigger() },
            set: { newValue in
                preferencesVM.updateShowCurrentInputSourceTrigger(newValue)
                indicatorVM.refreshShortcut()
            }
        )
    }

    func handleSystemWideDefaultKeyboardSelect(_ defaultKeyboard: PickerItem) {
        preferencesVM.update {
            $0.systemWideDefaultKeyboardId = defaultKeyboard.id
        }
    }

    func exportSettings() {
        let panel = NSSavePanel()
        panel.title = "Export Settings".i18n()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Input Source Pro Settings"
        panel.allowedContentTypes = [.json]

        let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow

        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            let selectedURL = panel.url
            panel.orderOut(nil)

            guard response == .OK, var url = selectedURL else { return }

            if url.pathExtension.isEmpty {
                url.appendPathExtension("json")
            }

            do {
                let data = try preferencesVM.exportSettingsBackupData()
                try data.write(to: url, options: .atomic)
                showSettingsBackupAlert(
                    title: "Settings Exported".i18n(),
                    message: "Settings Exported Message".i18n(),
                    style: .informational,
                    in: hostWindow
                )
            } catch {
                showSettingsBackupAlert(
                    title: "Export Settings Failed".i18n(),
                    message: error.localizedDescription,
                    style: .critical,
                    in: hostWindow
                )
            }
        }

        if let hostWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleSelection)
        } else {
            handleSelection(panel.runModal())
        }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.title = "Import Settings".i18n()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]

        let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow

        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            let selectedURL = panel.url
            panel.orderOut(nil)

            guard response == .OK, let url = selectedURL else { return }

            do {
                let backup = try preferencesVM.readSettingsBackup(from: url)

                confirmSettingsImport(in: hostWindow) { confirmed in
                    guard confirmed else { return }

                    do {
                        try preferencesVM.importSettingsBackup(backup)
                        indicatorVM.refreshShortcut(undoable: false)
                        showSettingsBackupAlert(
                            title: "Settings Imported".i18n(),
                            message: "Settings Imported Message".i18n(),
                            style: .informational,
                            in: hostWindow
                        )
                    } catch {
                        showSettingsBackupAlert(
                            title: "Import Settings Failed".i18n(),
                            message: error.localizedDescription,
                            style: .critical,
                            in: hostWindow
                        )
                    }
                }
            } catch {
                showSettingsBackupAlert(
                    title: "Import Settings Failed".i18n(),
                    message: error.localizedDescription,
                    style: .critical,
                    in: hostWindow
                )
            }
        }

        if let hostWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleSelection)
        } else {
            handleSelection(panel.runModal())
        }
    }

    func confirmSettingsImport(in hostWindow: NSWindow? = nil, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Replace Current Settings?".i18n()
        alert.informativeText = "Import Settings Confirmation Message".i18n()
        let importButton = alert.addButton(withTitle: "Import Settings".i18n())
        if #available(macOS 11.0, *) {
            importButton.hasDestructiveAction = true
        }
        importButton.keyEquivalent = ""
        let cancelButton = alert.addButton(withTitle: "Cancel".i18n())
        cancelButton.keyEquivalent = "\u{1b}"

        presentAlertSheet(alert, on: hostWindow) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }

    func showSettingsBackupAlert(title: String, message: String, style: NSAlert.Style, in hostWindow: NSWindow? = nil) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK".i18n())

        presentAlertSheet(alert, on: hostWindow)
    }

    func presentAlertSheet(
        _ alert: NSAlert,
        on hostWindow: NSWindow?,
        completion: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {
        let targetWindow = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
        guard let window = targetWindow else {
            let response = alert.runModal()
            completion?(response)
            return
        }

        let showOnHost: (NSWindow) -> Void = { host in
            alert.beginSheetModal(for: host) { response in
                alert.window.orderOut(nil)
                DispatchQueue.main.async {
                    completion?(response)
                }
            }
        }

        DispatchQueue.main.async {
            if window.attachedSheet == nil {
                showOnHost(window)
                return
            }

            var didPresent = false
            var observer: NSObjectProtocol?

            let finishPresentation = {
                guard !didPresent else { return }
                didPresent = true
                if let observer {
                    NotificationCenter.default.removeObserver(observer)
                }
                if window.attachedSheet == nil {
                    showOnHost(window)
                } else {
                    let response = alert.runModal()
                    completion?(response)
                }
            }

            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didEndSheetNotification,
                object: window,
                queue: .main
            ) { _ in
                if window.attachedSheet == nil {
                    finishPresentation()
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                finishPresentation()
            }
        }
    }
}

private struct SettingsSyncAndBackupSection: View {
    @ObservedObject var settingsSync: SettingsSyncManager
    @ObservedObject var permissionsVM: PermissionsVM
    let actionColumnWidth: CGFloat
    @Binding var isShowScriptableImportGuide: Bool

    let onExport: () -> Void
    let onImport: () -> Void
    let onShowAlert: (String, String, NSAlert.Style, NSWindow?) -> Void
    let onPresentAlertSheet: (NSAlert, NSWindow?, ((NSApplication.ModalResponse) -> Void)?) -> Void

    @State private var manualSyncFeedback: SettingsSyncManualResult?
    @State private var manualSyncFeedbackClearTask: DispatchWorkItem?

    private var isCloudDriveLocation: Bool {
        guard let kind = settingsSync.locationKind else { return false }
        if case .cloudDrive = kind {
            return true
        }
        return false
    }

    private var inlineCloudLocationText: String? {
        guard case let .cloudDrive(name, _) = settingsSync.locationKind else { return nil }
        return String(format: "Sync Location Cloud %@".i18n(), name)
    }

    private var manualSyncFeedbackText: String? {
        switch manualSyncFeedback {
        case .synced:
            return "Synced".i18n()
        case .noChanges:
            return "No Changes Detected".i18n()
        case .syncing, .failed, .none:
            return nil
        }
    }

    private var syncBadge: (symbol: String, colors: [Color]) {
        switch settingsSync.status {
        case .disabled:
            return ("icloud", [Color(hex: "#8E8E93"), Color(hex: "#636366")])
        case .synced:
            return (
                isCloudDriveLocation ? "checkmark.icloud.fill" : "checkmark.circle.fill",
                [Color(hex: "#34C759"), Color(hex: "#248A3D")]
            )
        case .syncing:
            return ("arrow.triangle.2.circlepath", [Color(hex: "#FF9F0A"), Color(hex: "#D97706")])
        case .error:
            return ("exclamationmark.triangle.fill", [Color(hex: "#FF453A"), Color(hex: "#D70015")])
        }
    }

    var body: some View {
        Group {
            SettingsSection(title: "Settings Sync") {
                statusHeaderRow

                if settingsSync.status.isEnabled {
                    if settingsSync.syncedRequiresAccessibilityPermission && !permissionsVM.isAccessibilityEnabled {
                        SettingsRowDivider()
                        accessibilityPermissionHintRow
                    }
                } else {
                    SettingsRowDivider()
                    syncSetupActionsRow
                }

                SettingsRowDivider()

                ForEach(Array(SettingsSyncScope.allCases.enumerated()), id: \.element.id) { index, scope in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    scopeToggleRow(for: scope)
                }
            }

            SettingsSection(title: "Settings Backup") {
                Button(action: onExport) {
                    HStack {
                        Text("Export Settings".i18n() + "…")
                        Spacer()
                    }
                }
                .buttonStyle(SectionButtonStyle())
                SettingsRowDivider()

                Button(action: onImport) {
                    HStack {
                        Text("Import Settings".i18n() + "…")
                        Spacer()
                    }
                }
                .buttonStyle(SectionButtonStyle())
                SettingsRowDivider()

                Button(action: { isShowScriptableImportGuide = true }) {
                    HStack {
                        Text("Scriptable Import Entry".i18n())
                        Spacer()
                    }
                }
                .buttonStyle(SectionButtonStyle())
                .sheet(isPresented: $isShowScriptableImportGuide) {
                    ScriptableSettingsImportGuideView(isPresented: $isShowScriptableImportGuide)
                }
            }
        }
        .onDisappear(perform: clearManualSyncFeedback)
    }

    private var statusHeaderRow: some View {
        let badge = syncBadge

        return HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: badge.colors,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.white.opacity(0.2), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
                    .frame(width: 28, height: 28)

                SwiftUI.Image(systemName: badge.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(settingsSync.status.shortLabel)
                        .font(.body.weight(.medium))

                    if settingsSync.status.isEnabled, let inlineCloudLocationText {
                        Text(inlineCloudLocationText)
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if settingsSync.status.isEnabled {
                    if !isCloudDriveLocation, let displayPath = settingsSync.displayPath {
                        Text(displayPath)
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if let errorMessage = settingsSync.status.errorMessage {
                        Text(errorMessage)
                            .font(.callout)
                            .foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let manualSyncFeedbackText {
                        Text(manualSyncFeedbackText)
                            .font(.callout)
                            .foregroundColor(.secondary)
                    } else if let lastSyncedAt = settingsSync.lastSyncedAt {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            Text(String(
                                format: "Last updated %@".i18n(),
                                SettingsSyncManager.relativeTimeDescription(since: lastSyncedAt, now: context.date)
                            ))
                            .font(.callout)
                            .foregroundColor(.secondary)
                        }
                    }
                } else {
                    Text("Settings Sync Off Description".i18n())
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !settingsSync.isICloudDriveAvailable() {
                        Text("iCloud Drive Unavailable Hint".i18n())
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .help(settingsSync.status.isEnabled ? settingsSync.statusTooltip : "")

            Spacer(minLength: 12)

            if settingsSync.status.isEnabled {
                HStack(spacing: 6) {
                    Button(action: handleSyncNow) {
                        Text("Sync Now".i18n())
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(settingsSync.status == .syncing)

                    SyncOverflowMenuButton(
                        onChangeLocation: chooseSyncLocation,
                        onRevealInFinder: { settingsSync.revealInFinder() },
                        onStopSyncing: {
                            clearManualSyncFeedback()
                            settingsSync.stopSyncing()
                        }
                    )
                    .fixedSize()
                }
                .frame(minWidth: max(actionColumnWidth, 118))
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var syncSetupActionsRow: some View {
        let iCloudAvailable = settingsSync.isICloudDriveAvailable()
        return HStack(spacing: 8) {
            Spacer(minLength: 12)

            Button("Choose Custom Location…".i18n(), action: chooseSyncLocation)
                .buttonStyle(.bordered)

            Button("Sync with iCloud Drive".i18n(), action: syncWithICloudDrive)
                .buttonStyle(.borderedProminent)
                .disabled(!iCloudAvailable)
                .help(
                    iCloudAvailable
                        ? SettingsSyncManager.displayPath(for: settingsSync.iCloudDrivePresetURL)
                        : "iCloud Drive Unavailable Hint".i18n()
                )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var accessibilityPermissionHintRow: some View {
        HStack(spacing: 10) {
            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)

            Text("Some synced settings require Accessibility permission.".i18n())
                .font(.callout)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 12)

            Button("Open Accessibility Settings".i18n()) {
                NSWorkspace.shared.openAccessibilityPreferences()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func scopeToggleRow(for scope: SettingsSyncScope) -> some View {
        let isEnabled = settingsSync.status.isEnabled
        let binding = Binding(
            get: { settingsSync.enabledScopes.contains(scope) },
            set: { settingsSync.setScope(scope, enabled: $0) }
        )

        return Group {
            if #available(macOS 26.0, *) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(scope.title)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(scope.description)
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(isEnabled ? 1 : 0.55)

                    Spacer(minLength: 12)

                    Toggle("", isOn: binding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .disabled(!isEnabled)
                        .accessibilityLabel(scope.title)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Toggle("", isOn: binding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(!isEnabled)
                        .accessibilityLabel(scope.title)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(scope.title)
                        Text(scope.description)
                            .font(.system(size: 12))
                            .opacity(0.8)
                    }
                    .opacity(isEnabled ? 1 : 0.55)

                    Spacer()
                }
                .padding()
            }
        }
    }

    private func handleSyncNow() {
        let result = settingsSync.syncNow()
        manualSyncFeedbackClearTask?.cancel()
        manualSyncFeedbackClearTask = nil

        if result == .synced || result == .noChanges {
            withAnimation(.easeInOut(duration: 0.15)) {
                manualSyncFeedback = result
            }
            let workItem = DispatchWorkItem {
                withAnimation(.easeInOut(duration: 0.15)) {
                    manualSyncFeedback = nil
                }
                manualSyncFeedbackClearTask = nil
            }
            manualSyncFeedbackClearTask = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: workItem)
        } else {
            withAnimation(.easeInOut(duration: 0.15)) {
                manualSyncFeedback = nil
            }
        }
    }

    private func clearManualSyncFeedback() {
        manualSyncFeedbackClearTask?.cancel()
        manualSyncFeedbackClearTask = nil
        manualSyncFeedback = nil
    }

    private func syncWithICloudDrive() {
        let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow
        guard settingsSync.isICloudDriveAvailable() else {
            onShowAlert(
                "Settings Sync Failed".i18n(),
                "iCloud Drive Unavailable Hint".i18n(),
                .warning,
                hostWindow
            )
            return
        }
        connect(to: settingsSync.iCloudDrivePresetURL, in: hostWindow)
    }

    private func chooseSyncLocation() {
        let panel = NSOpenPanel()
        panel.title = "Choose Sync Location".i18n()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.json]

        if let currentURL = settingsSync.fileURL {
            panel.directoryURL = currentURL.deletingLastPathComponent()
        }

        let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow

        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            let selectedURL = panel.url
            panel.orderOut(nil)

            guard response == .OK, let rawURL = selectedURL else { return }
            let targetURL = SettingsSyncManager.normalizeConfigURL(rawURL)
            connect(to: targetURL, in: hostWindow)
        }

        if let hostWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleSelection)
        } else {
            handleSelection(panel.runModal())
        }
    }

    private func connect(to targetURL: URL, in hostWindow: NSWindow?) {
        if settingsSync.configFileOrCloudPlaceholderExists(at: targetURL) {
            presentConflictPrompt(for: targetURL, in: hostWindow)
        } else {
            applyLink(to: targetURL, resolution: .createNew, in: hostWindow)
        }
    }

    private func presentConflictPrompt(for targetURL: URL, in hostWindow: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Config File Already Exists".i18n()
        alert.informativeText = String(
            format: "Config File Already Exists Message %@".i18n(),
            SettingsSyncManager.displayPath(for: targetURL)
        )

        alert.addButton(withTitle: "Load from File".i18n())
        let overwriteButton = alert.addButton(withTitle: "Overwrite with Current Settings".i18n())
        if #available(macOS 11.0, *) {
            overwriteButton.hasDestructiveAction = true
        }
        overwriteButton.keyEquivalent = ""
        let cancelButton = alert.addButton(withTitle: "Cancel".i18n())
        cancelButton.keyEquivalent = "\u{1b}"

        onPresentAlertSheet(alert, hostWindow) { response in
            switch response {
            case .alertFirstButtonReturn:
                applyLink(to: targetURL, resolution: .loadFromFile, in: hostWindow)
            case .alertSecondButtonReturn:
                applyLink(to: targetURL, resolution: .overwriteWithCurrent, in: hostWindow)
            default:
                break
            }
        }
    }

    private func applyLink(to url: URL, resolution: SettingsSyncResolution, in hostWindow: NSWindow?) {
        do {
            try settingsSync.link(url: url, resolution: resolution)
        } catch {
            onShowAlert(
                "Settings Sync Failed".i18n(),
                error.localizedDescription,
                .critical,
                hostWindow
            )
        }
    }
}

private struct SyncOverflowMenuButton: View {
    let onChangeLocation: () -> Void
    let onRevealInFinder: () -> Void
    let onStopSyncing: () -> Void

    @State private var anchorView: NSView?

    var body: some View {
        Button {
            presentMenu()
        } label: {
            ZStack {
                Text(" ").hidden()
                SwiftUI.Image(systemName: "ellipsis")
            }
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("More".i18n())
        .background(
            SyncMenuAnchorView { view in
                anchorView = view
            }
        )
    }

    private func presentMenu() {
        let menu = NSMenu()
        let coordinator = SyncMenuActionHandler(
            onChangeLocation: onChangeLocation,
            onRevealInFinder: onRevealInFinder,
            onStopSyncing: onStopSyncing
        )

        let changeItem = NSMenuItem(
            title: "Change Location…".i18n(),
            action: #selector(SyncMenuActionHandler.changeLocation),
            keyEquivalent: ""
        )
        changeItem.target = coordinator
        changeItem.representedObject = coordinator
        menu.addItem(changeItem)

        let revealItem = NSMenuItem(
            title: "Reveal in Finder".i18n(),
            action: #selector(SyncMenuActionHandler.revealInFinder),
            keyEquivalent: ""
        )
        revealItem.target = coordinator
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let stopItem = NSMenuItem(
            title: "Stop Syncing".i18n(),
            action: #selector(SyncMenuActionHandler.stopSyncing),
            keyEquivalent: ""
        )
        stopItem.target = coordinator
        stopItem.attributedTitle = NSAttributedString(
            string: "Stop Syncing".i18n(),
            attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.systemRed,
            ]
        )
        menu.addItem(stopItem)

        if let anchorView {
            let yOffset = anchorView.isFlipped ? anchorView.bounds.height + 4 : -4
            let point = NSPoint(x: 0, y: yOffset)
            menu.popUp(positioning: nil, at: point, in: anchorView)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}

private final class SyncMenuActionHandler: NSObject {
    let onChangeLocation: () -> Void
    let onRevealInFinder: () -> Void
    let onStopSyncing: () -> Void

    init(
        onChangeLocation: @escaping () -> Void,
        onRevealInFinder: @escaping () -> Void,
        onStopSyncing: @escaping () -> Void
    ) {
        self.onChangeLocation = onChangeLocation
        self.onRevealInFinder = onRevealInFinder
        self.onStopSyncing = onStopSyncing
    }

    @objc func changeLocation() { onChangeLocation() }
    @objc func revealInFinder() { onRevealInFinder() }
    @objc func stopSyncing() { onStopSyncing() }
}

private struct SyncMenuAnchorView: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onResolve(nsView) }
    }
}

private struct ScriptableSettingsImportGuideView: View {
    @Binding var isPresented: Bool

    @State private var didCopy = false
    @State private var silent = false

    private var command: String {
        let url = "inputsourcepro://import?path=/absolute/path/settings.json"
        let query = silent ? "&silent=1" : ""
        return "open \"\(url)\(query)\""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            commandBox

            HStack {
                Toggle("Scriptable Import Silent".i18n(), isOn: $silent)
                    .toggleStyle(.checkbox)

                Spacer()

                Button(action: copyCommand) {
                    HStack(spacing: 5) {
                        SwiftUI.Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        Text("Copy".i18n())
                    }
                }
                .help("Copy".i18n())

                Button("Done".i18n(), action: { isPresented = false })
                    .keyboardShortcut(.defaultAction)
            }
        }
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 520)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            SwiftUI.Image(systemName: "terminal")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("Scriptable Import Title".i18n())
                    .font(.title2)
                    .fontWeight(.semibold)

                Text("Scriptable Import Summary".i18n())
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var commandBox: some View {
        Text(command)
            .font(.system(size: 13, design: .monospaced))
            .foregroundColor(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func copyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        didCopy = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            didCopy = false
        }
    }
}

@MainActor
struct SystemInputSourceIndicatorPreference {
    static let preferenceKey: CFString = "TSMLanguageIndicatorEnabled" as CFString
    let read: () -> CFPropertyList?
    let write: (CFPropertyList?) -> Void

    static func isHidden(rawValue: Any?) -> Bool {
        if let boolValue = rawValue as? Bool {
            return !boolValue
        }
        if let numberValue = rawValue as? NSNumber {
            return numberValue.intValue == 0
        }
        if let stringValue = rawValue as? String {
            let normalized = stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "0" || normalized == "false" || normalized == "no"
        }
        return false
    }

    static let system = Self(read: {
        CFPreferencesCopyValue(
            preferenceKey,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }, write: { value in
        CFPreferencesSetValue(
            preferenceKey,
            value,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    })

    var isHidden: Bool { Self.isHidden(rawValue: read()) }

    func setHidden(_ hidden: Bool, undoManager: UndoManager) {
        let previous = read()
        guard Self.isHidden(rawValue: previous) != hidden else { return }
        replace(previous, with: hidden ? kCFBooleanFalse : nil, undoManager: undoManager)
    }

    private func replace(_ previous: CFPropertyList?, with value: CFPropertyList?, undoManager: UndoManager) {
        write(value)
        undoManager.registerUndo(withTarget: undoManager) { manager in
            guard matches(value) else { return }
            replace(value, with: previous, undoManager: manager)
        }
    }

    private func matches(_ expected: CFPropertyList?) -> Bool {
        guard let expected else { return read() == nil }
        guard let current = read() else { return false }
        return CFGetTypeID(current) == CFGetTypeID(expected) && CFEqual(current, expected)
    }
}

private struct SystemInputSourceIndicatorToggle: View {
    @EnvironmentObject private var preferencesVM: PreferencesVM
    private static let preference = SystemInputSourceIndicatorPreference.system
    private static let initiallyHidden = preference.isHidden
    @State private var isHidden = Self.initiallyHidden

    var body: some View {
        let isRebootRequired = isHidden != Self.initiallyHidden
        let toggleBinding = Binding(
            get: { isHidden },
            set: { newValue in
                Self.preference.setHidden(newValue, undoManager: preferencesVM.undoManager)
                isHidden = Self.preference.isHidden
            }
        )

        Group {
            if #available(macOS 26.0, *) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Hide System Input Source Indicator".i18n())

                        Text("Hide System Input Source Indicator Description".i18n())
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    if isRebootRequired {
                        RebootRequiredBadge(isRequired: true)
                    }

                    Toggle("", isOn: toggleBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .accessibilityLabel("Hide System Input Source Indicator".i18n())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Toggle("", isOn: toggleBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityLabel("Hide System Input Source Indicator".i18n())

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Hide System Input Source Indicator".i18n())

                        Text("Hide System Input Source Indicator Description".i18n())
                            .font(.system(size: 12))
                            .opacity(0.8)
                    }

                    Spacer()

                    if isRebootRequired {
                        RebootRequiredBadge(isRequired: true)
                    }
                }
                .padding()
            }
        }
        .onAppear {
            isHidden = Self.preference.isHidden
        }
        .onReceive(preferencesVM.undoRedoChanges) { _ in
            isHidden = Self.preference.isHidden
        }
    }
}
