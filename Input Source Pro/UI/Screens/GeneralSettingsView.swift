import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var indicatorVM: IndicatorVM

    @State var isDetectSpotlightLikeApp = false
    @State private var isShowScriptableImportGuide = false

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

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsSection(title: "Also by Runju") {
                    RefinePromotionCard()
                }

                SettingsSection(title: "Default Keyboard") {
                    HStack {
                        Text("For All Apps and Websites".i18n())

                        PopUpButtonPicker<PickerItem?>(
                            items: items,
                            isItemSelected: {
                                $0?.id == (preferencesVM.systemWideDefaultKeyboard?.persistentIdentifier ?? PickerItem.empty.id)
                            },
                            getTitle: { $0?.title ?? "" },
                            getToolTip: { $0?.toolTip },
                            onSelect: handleSystemWideDefaultKeyboardSelect
                        )
                    }
                    .padding()
                    .border(width: 1, edges: [.bottom], color: NSColor.border2.color)
                }

                SettingsSection(title: "Keyboard Restore Strategy") {
                    VStack(alignment: .leading) {
                        Text("When Switching Back to the App or Website".i18n() + ":")

                        Picker("Keyboard Restore Strategy", selection: keyboardRestoreStrategyBinding) {
                            ForEach(KeyboardRestoreStrategy.allCases) { item in
                                Text(item.name).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .flexibleButtonSizing()
                    }
                    .padding()
                }
                
                SettingsSection(title: "Default Function Keys") {
                    VStack(alignment: .leading) {
                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isFunctionKeysEnabled)

                            Text("Function Keys Description".i18n())

                            Spacer()
                        }
                    }
                    .padding()
                }

                Group {
                    SettingsSection(title: "Indicator Triggers") {
                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isActiveWhenLongpressLeftMouse)

                            Text("isActiveWhenLongpressLeftMouse".i18n())

                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isActiveWhenSwitchInputSource)

                            Text("isActiveWhenSwitchInputSource".i18n())

                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isShowCapsLockStatus)
                                .accessibilityLabel("Display When Caps Lock Changes".i18n())

                            Text("Display When Caps Lock Changes".i18n())

                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)
                        .help("Display the input source when Caps Lock changes, with a symbol while it is on.".i18n())

                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isActiveWhenSwitchApp)

                            Text("isActiveWhenSwitchApp".i18n())

                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isActiveWhenFocusedElementChanges)
                                .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)

                            Text("isActiveWhenFocusedElementChanges".i18n())

                            Spacer()

                            EnhancedModeRequiredBadge()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)
                    }

                    SettingsSection(title: "") {
                        HStack {
                            Toggle("",
                                   isOn: $preferencesVM.preferences.isHideWhenSwitchAppWithForceKeyboard)
                                .disabled(!(
                                    preferencesVM.preferences.isActiveWhenSwitchApp ||
                                        preferencesVM.preferences.isActiveWhenSwitchInputSource ||
                                        preferencesVM.preferences.isActiveWhenFocusedElementChanges
                                ))

                            Text("isHideWhenSwitchAppWithForceKeyboard")

                            Spacer()
                        }
                        .padding()
                    }
                }

                Group {
                    SettingsSection(title: "System") {
                        EnhancedModeToggle()
                            .border(width: 1, edges: [.bottom], color: NSColor.border2.color)
                        
                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isLaunchAtLogin)
                            Text("Launch at Login".i18n())
                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("", isOn: $preferencesVM.preferences.isShowIconInMenuBar)
                            Text("Display Icon in Menu Bar".i18n())
                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)
                    }

                    SettingsSection(title: "") {
                        HStack {
                            Toggle("Automatically check for updates".i18n(), isOn: $preferencesVM.automaticallyChecksForUpdates)
                            Text("Automatically check for updates".i18n())
                            Spacer()
                        }
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("Automatically download and install updates".i18n(), isOn: $preferencesVM.automaticallyDownloadsUpdates)
                                .disabled(!preferencesVM.automaticallyChecksForUpdates)
                            Text("Automatically download and install updates".i18n())
                                .opacity(preferencesVM.automaticallyChecksForUpdates ? 1 : 0.5)
                            Spacer()
                        }
                        .help("Download updates in the background and install them when the app quits.".i18n())
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("Automatically restart after installing".i18n(), isOn: $preferencesVM.automaticallyRestartsAfterUpdate)
                                .disabled(!preferencesVM.canAutomaticallyRestartAfterUpdate)
                            Text("Automatically restart after installing".i18n())
                                .opacity(preferencesVM.canAutomaticallyRestartAfterUpdate ? 1 : 0.5)
                            Spacer()
                        }
                        .help("When an automatic update is ready, restart silently in the background once idle without opening Settings.".i18n())
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        HStack {
                            Toggle("Receive beta updates".i18n(), isOn: $preferencesVM.receivesBetaUpdates)
                            Text("Receive beta updates".i18n())
                            Spacer()
                        }
                        .help("Stable updates resume when a newer stable build is available.".i18n())
                        .padding()
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        Button(action: { preferencesVM.checkUpdates() }, label: {
                            HStack {
                                Text("Check for Updates".i18n() + "...")

                                Spacer()

                                Text(" \(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
                                    .foregroundColor(Color.primary.opacity(0.5))
                            }
                        })
                        .buttonStyle(SectionButtonStyle())
                    }
                }

                SettingsSection(title: "Settings Backup") {
                    Button(action: exportSettings) {
                        HStack {
                            Text("Export Settings".i18n() + "...")

                            Spacer()
                        }
                    }
                    .buttonStyle(SectionButtonStyle())
                    .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                    Button(action: importSettings) {
                        HStack {
                            Text("Import Settings".i18n() + "...")

                            Spacer()
                        }
                    }
                    .buttonStyle(SectionButtonStyle())
                    .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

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

                Group {
                    SettingsSection(title: "Find Us", tips: Text("Right click each section to copy link").font(.subheadline).opacity(0.5)) {
                        Button(action: { URL.website.open() }, label: {
                            HStack {
                                Text("Website".i18n())
                                    .foregroundColor(Color.primary)

                                Spacer()

                                Text(URL.website.absoluteString)
                            }
                        })
                        .buttonStyle(SectionButtonStyle())
                        .contextMenu {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(URL.website.absoluteString, forType: .string)
                            }
                        }
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        Button(action: { URL.twitter.open() }, label: {
                            HStack {
                                Text("Twitter")
                                    .foregroundColor(Color.primary)

                                Spacer()

                                Text("@runjuuu")
                            }
                        })
                        .buttonStyle(SectionButtonStyle())
                        .contextMenu {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(URL.twitter.absoluteString, forType: .string)
                            }
                        }
                        .border(width: 1, edges: [.bottom], color: NSColor.border2.color)

                        Button(action: { URL.email.open() }, label: {
                            HStack {
                                Text("Email")
                                    .foregroundColor(Color.primary)

                                Spacer()

                                Text(URL.emailString)
                            }
                        })
                        .buttonStyle(SectionButtonStyle())
                        .contextMenu {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(URL.emailString, forType: .string)
                            }
                        }
                    }
                    
                    SettingsSection(title: "") {
                        PromotionBadge()
                    }

                    SettingsSection(title: "") {
                        FeedbackButton()
                    }
                }
                
                SettingsSection(title: "Privacy") {
                    HStack {
                        Text("Privacy Content".i18n())
                            .multilineTextAlignment(.leading)
                            .padding()
                            .opacity(0.8)

                        Spacer(minLength: 0)
                    }
                }

                HStack {
                    Spacer()
                    Text("Created by Runju & Die2")
                    Spacer()
                }
                .font(.footnote)
                .opacity(0.5)
            }
            .padding()
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .background(NSColor.background1.color)
        .onAppear(perform: disableIsDetectSpotlightLikeAppIfNeed)
    }

    func disableIsDetectSpotlightLikeAppIfNeed() {
        if !permissionsVM.isAccessibilityEnabled && preferencesVM.preferences.isEnhancedModeEnabled {
            preferencesVM.update {
                $0.isEnhancedModeEnabled = false
            }
        }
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

        guard panel.runModal() == .OK,
              var url = panel.url
        else { return }

        if url.pathExtension.isEmpty {
            url.appendPathExtension("json")
        }

        do {
            let data = try preferencesVM.exportSettingsBackupData()
            try data.write(to: url, options: .atomic)
            showSettingsBackupAlert(
                title: "Settings Exported".i18n(),
                message: "Settings Exported Message".i18n(),
                style: .informational
            )
        } catch {
            showSettingsBackupAlert(
                title: "Export Settings Failed".i18n(),
                message: error.localizedDescription,
                style: .critical
            )
        }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.title = "Import Settings".i18n()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK,
              let url = panel.url
        else { return }

        do {
            let backup = try preferencesVM.readSettingsBackup(from: url)

            guard confirmSettingsImport() else { return }

            try preferencesVM.importSettingsBackup(backup)
            indicatorVM.refreshShortcut()
            showSettingsBackupAlert(
                title: "Settings Imported".i18n(),
                message: "Settings Imported Message".i18n(),
                style: .informational
            )
        } catch {
            showSettingsBackupAlert(
                title: "Import Settings Failed".i18n(),
                message: error.localizedDescription,
                style: .critical
            )
        }
    }

    func confirmSettingsImport() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Replace Current Settings?".i18n()
        alert.informativeText = "Import Settings Confirmation Message".i18n()
        alert.addButton(withTitle: "Import Settings".i18n())
        alert.addButton(withTitle: "Cancel".i18n())
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showSettingsBackupAlert(title: String, message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

private struct RefinePromotionCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var iconImage: NSImage?

    private let websiteURL = URL(string: "https://refine.sh?utm_source=inputsourcepro")!

    private var iconURL: URL {
        URL(string: colorScheme == .dark ? "https://refine.sh/icon-dark.png" : "https://refine.sh/icon.png")!
    }

    var body: some View {
        Button(action: {
            NSWorkspace.shared.open(websiteURL)
        }) {
            HStack(alignment: .center, spacing: 12) {
                if let iconImage {
                    Image(nsImage: iconImage)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .frame(width: 48, height: 48)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 48, height: 48)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Refine")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary)

                    Text("An AI-powered grammar checker that runs 100% locally".i18n())
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary.opacity(0.6))
            }
            .padding(.vertical, 8)
            .padding(.horizontal)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: iconURL) {
            await loadIcon()
        }
    }

    @MainActor
    private func loadIcon() async {
        iconImage = nil

        let request = URLRequest(
            url: iconURL,
            cachePolicy: .returnCacheDataElseLoad,
            timeoutInterval: 30
        )

        guard let (data, _) = try? await URLSession.shared.data(for: request),
              !Task.isCancelled,
              let image = NSImage(data: data)
        else { return }

        iconImage = image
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
                HStack(spacing: 6) {
                    Toggle("", isOn: $silent)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .allowsHitTesting(false)

                    Text("Scriptable Import Silent".i18n())
                }
                .contentShape(Rectangle())
                .onTapGesture { silent.toggle() }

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
