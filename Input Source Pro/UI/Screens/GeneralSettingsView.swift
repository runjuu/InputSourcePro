import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettingsView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    var hotKeyGroups: FetchedResults<HotKeyGroup>

    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var indicatorVM: IndicatorVM

    @State var isDetectSpotlightLikeApp = false
    @State private var isShowScriptableImportGuide = false
    @State private var checkUpdatesButtonWidth: CGFloat = 140

    var items: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map {
                PickerItem(id: $0.persistentIdentifier, title: $0.name, toolTip: $0.persistentIdentifier)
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

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsSection(title: "Default") {
                    HStack(spacing: 12) {
                        Text("Default Keyboard".i18n())
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 12)

                        PopUpButtonPicker<PickerItem?>(
                            items: items,
                            width: 220,
                            isItemSelected: {
                                $0?.id == (preferencesVM.systemWideDefaultKeyboard?.persistentIdentifier ?? PickerItem.empty.id)
                            },
                            getTitle: { $0?.title ?? "" },
                            getImage: { InputSource.menuIconImage(forPersistentId: $0?.id) },
                            getToolTip: { $0?.toolTip },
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
                            items: KeyboardRestoreStrategy.allCases,
                            width: 220,
                            isItemSelected: { $0 == keyboardRestoreStrategyBinding.wrappedValue },
                            getTitle: { $0.name },
                            getToolTip: { $0.name },
                            onSelect: { index in
                                let selected = KeyboardRestoreStrategy.allCases[index]
                                keyboardRestoreStrategyBinding.wrappedValue = selected
                            }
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
                            items: FKeyMode.allCases,
                            width: 220,
                            isItemSelected: { $0 == defaultFunctionKeysBinding.wrappedValue },
                            getTitle: { $0.displayName },
                            getToolTip: { $0.displayName },
                            onSelect: { index in
                                let selected = FKeyMode.allCases[index]
                                defaultFunctionKeysBinding.wrappedValue = selected
                            }
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                Group {
                    SettingsSection(title: "Indicator Triggers") {
                        SettingsToggleRow(
                            title: "isActiveWhenLongpressLeftMouse".i18n(),
                            isOn: $preferencesVM.preferences.isActiveWhenLongpressLeftMouse
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isActiveWhenSwitchInputSource".i18n(),
                            isOn: $preferencesVM.preferences.isActiveWhenSwitchInputSource
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Display When Caps Lock Changes".i18n(),
                            isOn: $preferencesVM.preferences.isShowCapsLockStatus,
                            accessibilityLabelText: "Display When Caps Lock Changes".i18n()
                        )
                        .help("Display the input source when Caps Lock changes, with a symbol while it is on.".i18n())
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Keep Caps Lock Indicator Visible".i18n(),
                            isOn: $preferencesVM.preferences.isKeepCapsLockIndicatorVisible,
                            disabled: !preferencesVM.preferences.isShowCapsLockStatus || !preferencesVM.preferences.isEnhancedModeEnabled,
                            accessibilityLabelText: "Keep Caps Lock Indicator Visible".i18n()
                        ) {
                            EnhancedModeRequiredBadge()
                        }
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isActiveWhenSwitchApp".i18n(),
                            isOn: $preferencesVM.preferences.isActiveWhenSwitchApp
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "isActiveWhenFocusedElementChanges".i18n(),
                            isOn: $preferencesVM.preferences.isActiveWhenFocusedElementChanges,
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
                                    if let selection, selection.keys.count > 1 {
                                        preferencesVM.updateShowCurrentInputSourceTrigger(.singlePress)
                                    }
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
                            isOn: $preferencesVM.preferences.isHideWhenSwitchAppWithForceKeyboard,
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
                            isOn: $preferencesVM.preferences.isLaunchAtLogin
                        )
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Display Icon in Menu Bar".i18n(),
                            isOn: $preferencesVM.preferences.isShowIconInMenuBar
                        )

                        if #available(macOS 14.0, *) {
                            SettingsRowDivider()
                            SystemInputSourceIndicatorToggle()
                        }
                    }

                    SettingsSection(title: "") {
                        let hasUpdater = preferencesVM.updaterController != nil
                        let hasUpdate = preferencesVM.availableUpdateVersion != nil
                        let iconGradient: [Color] = {
                            if hasUpdate {
                                return [Color(hex: "#FF9F0A"), Color(hex: "#D97706")]
                            } else if hasUpdater {
                                return [Color(hex: "#34C759"), Color(hex: "#248A3D")]
                            } else {
                                return [Color(hex: "#8E8E93"), Color(hex: "#636366")]
                            }
                        }()
                        let statusTitle: String = {
                            if let version = preferencesVM.availableUpdateVersion {
                                return String(format: "Update available: %@".i18n(), version)
                            } else if hasUpdater {
                                return "Input Source Pro is up to date.".i18n()
                            } else {
                                return "Updates".i18n()
                            }
                        }()
                        let statusSymbol = hasUpdate
                            ? "arrow.down.circle.fill"
                            : (hasUpdater ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")

                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: iconGradient,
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

                                SwiftUI.Image(systemName: statusSymbol)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.white)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(statusTitle)
                                    .font(.body.weight(.medium))

                                Text("Version \(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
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
                                items: UpdateCheckFrequency.allCases,
                                width: checkUpdatesButtonWidth,
                                isItemSelected: { $0 == preferencesVM.updateCheckFrequency },
                                getTitle: { $0.title },
                                getToolTip: { $0.title },
                                onSelect: { index in
                                    let selected = UpdateCheckFrequency.allCases[index]
                                    preferencesVM.setUpdateCheckFrequency(selected)
                                }
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        SettingsRowDivider()

                        SettingsToggleRow(
                            title: "Receive beta updates".i18n(),
                            isOn: $preferencesVM.receivesBetaUpdates
                        )
                        .help("Stable updates resume when a newer stable build is available.".i18n())
                    }
                }

                SettingsSection(title: "Settings Backup") {
                    Button(action: exportSettings) {
                        HStack {
                            Text("Export Settings".i18n() + "…")

                            Spacer()
                        }
                    }
                    .buttonStyle(SectionButtonStyle())
                    SettingsRowDivider()

                    Button(action: importSettings) {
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
            .padding()
        }
        .settingsScrollBackground()
        .onAppear(perform: disableIsDetectSpotlightLikeAppIfNeed)
    }

    func disableIsDetectSpotlightLikeAppIfNeed() {
        if !permissionsVM.isAccessibilityEnabled && preferencesVM.preferences.isEnhancedModeEnabled {
            preferencesVM.update {
                $0.isEnhancedModeEnabled = false
            }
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

    func handleSystemWideDefaultKeyboardSelect(_ index: Int) {
        let defaultKeyboard = items[index]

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
                        indicatorVM.refreshShortcut()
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

    private func presentAlertSheet(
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

enum SystemInputSourceIndicatorPreference {
    static let preferenceKey: CFString = "TSMLanguageIndicatorEnabled" as CFString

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

    static func isSystemIndicatorHidden() -> Bool {
        let value = CFPreferencesCopyValue(
            preferenceKey,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        return isHidden(rawValue: value)
    }

    static func setSystemIndicatorHidden(_ hidden: Bool) {
        CFPreferencesSetValue(
            preferenceKey,
            hidden ? kCFBooleanFalse : nil,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }
}

private struct SystemInputSourceIndicatorToggle: View {
    @State private var isHidden = false
    @State private var isRebootRequired = false

    var body: some View {
        let toggleBinding = Binding(
            get: { isHidden },
            set: { newValue in
                isHidden = newValue
                SystemInputSourceIndicatorPreference.setSystemIndicatorHidden(newValue)
                isRebootRequired = true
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
            isHidden = SystemInputSourceIndicatorPreference.isSystemIndicatorHidden()
        }
    }
}
