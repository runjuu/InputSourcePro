import SwiftUI
import UniformTypeIdentifiers

struct ApplicationPicker: View {
    @Binding var selectedApp: Set<AppRule>
    @Binding var searchQuery: String
    var listWidth: CGFloat = 270
    var onAdd: (() -> Void)? = nil
    var onDeleteSelected: (() -> Void)? = nil

    @EnvironmentObject var preferencesVM: PreferencesVM

    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "bundleName", ascending: true)])
    var appCustomizations: FetchedResults<AppRule>

    @State private var ruleChangeVersion = 0
    @State private var isDropTargeted = false

    let appIconSize: CGFloat = 18
    let keyboardIconSize: CGFloat = 16

    var body: some View {
        let _ = ruleChangeVersion
        let filteredApps = appCustomizations.filter {
            RuleSearchFilter.matches(
                query: searchQuery,
                fields: [$0.displayName, $0.bundleId, $0.forcedKeyboard?.name]
            )
        }
        let activeColumns = RuleActiveIconColumns(
            hideIndicator: filteredApps.contains { $0.hideIndicator },
            forceEnglishPunctuation: filteredApps.contains { $0.forceEnglishPunctuation },
            restoreStrategy: filteredApps.contains { $0.doNotRestoreKeyboard || $0.doRestoreKeyboard },
            functionKeyMode: filteredApps.contains { $0.functionKeyMode != nil },
            warningBeforeKeyboard: filteredApps.contains {
                preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) && $0.forcedKeyboard != nil
            },
            forcedKeyboard: filteredApps.contains { $0.forcedKeyboard != nil },
            warningOnly: filteredApps.contains {
                preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) && $0.forcedKeyboard == nil
            }
        )
        let alignIcons = activeColumns.shouldAlign(inListWidth: listWidth)

        VStack(spacing: 0) {
            if appCustomizations.isEmpty {
                RuleListEmptyState(
                    systemImage: "square.grid.2x2",
                    title: "No Apps Yet".i18n(),
                    message: "Add an app to customize its input source behavior.".i18n(),
                    actionTitle: onAdd != nil ? "Add App".i18n() : nil,
                    action: onAdd
                )
            } else if filteredApps.isEmpty {
                RuleListEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No Matching Rules".i18n(),
                    message: String(format: "No items match \"%@\".".i18n(), searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)),
                    actionTitle: "Clear Search".i18n(),
                    action: { searchQuery = "" }
                )
            } else {
                List(filteredApps, id: \.self, selection: $selectedApp) { app in
                    ApplicationPickerRow(
                        app: app,
                        isSelected: selectedApp.contains(app),
                        alignIcons: alignIcons,
                        activeColumns: activeColumns,
                        appIconSize: appIconSize,
                        keyboardIconSize: keyboardIconSize,
                        onDelete: {
                            if selectedApp.contains(app) {
                                onDeleteSelected?()
                            } else {
                                preferencesVM.removeAppCustomization(app)
                            }
                        }
                    )
                }
                .hideRuleListScrollBackground()
                .onDeleteCommand {
                    onDeleteSelected?()
                }
            }
        }
        .onAppear {
            if selectedApp.isEmpty, let app = filteredApps.first {
                selectedApp = [app]
            }
        }
        .onChange(of: searchQuery) { _ in
            let visible = Set(filteredApps)
            let pruned = selectedApp.intersection(visible)
            if pruned != selectedApp {
                selectedApp = pruned
            }
        }
        .onReceive(preferencesVM.runtimeRuleChanges) {
            ruleChangeVersion &+= 1
        }
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: 2, dash: [5, 3])
                )
                .padding(4)
                .opacity(isDropTargeted ? 1 : 0)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleAppDrop)
    }

    private func handleAppDrop(providers: [NSItemProvider]) -> Bool {
        let fileURLProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileURLProviders.isEmpty else { return false }

        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()

        for provider in fileURLProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let directURL = item as? URL {
                    url = directURL
                } else {
                    url = nil
                }
                guard let url, url.pathExtension.lowercased() == "app" else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }

        group.notify(queue: .main) {
            var addedRules: [AppRule] = []
            for url in urls {
                let bundleId = url.bundleId()
                guard !bundleId.isEmpty else { continue }
                addedRules.append(preferencesVM.addAppCustomization(url, bundleId: bundleId))
            }
            if !addedRules.isEmpty {
                searchQuery = ""
                selectedApp = Set(addedRules)
            }
        }
        return true
    }
}

private struct ApplicationPickerRow: View {
    @ObservedObject var app: AppRule

    @EnvironmentObject var preferencesVM: PreferencesVM

    let isSelected: Bool
    let alignIcons: Bool
    let activeColumns: RuleActiveIconColumns
    let appIconSize: CGFloat
    let keyboardIconSize: CGFloat
    let onDelete: () -> Void

    var body: some View {
        HStack {
            Toggle("", isOn: Binding(
                get: { !app.disabled },
                set: { isEnabled in
                    preferencesVM.setDisabled(app, !isEnabled)
                }
            ))
            .labelsHidden()
            .accessibilityLabel(app.displayName)

            if let image = app.image {
                SwiftUI.Image(nsImage: image)
                    .resizable()
                    .frame(width: appIconSize, height: appIconSize)
                    .opacity(app.disabled ? 0.45 : 1.0)
            } else {
                SwiftUI.Image(systemName: "app.dashed")
                    .resizable()
                    .frame(width: appIconSize, height: appIconSize)
                    .opacity(app.disabled ? 0.45 : 1.0)
            }

            Text(app.displayName)
                .lineLimit(1)
                .opacity(app.disabled ? 0.45 : 1.0)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                let hasWarning = preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: app.bundleId)

                RuleIconSlot(isVisible: app.hideIndicator, aligned: alignIcons && activeColumns.hideIndicator) {
                    RuleSettingIcon(
                        systemName: "eye.slash.circle.fill",
                        color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                    .help("Hide Indicator".i18n())
                }

                RuleIconSlot(isVisible: app.forceEnglishPunctuation, aligned: alignIcons && activeColumns.forceEnglishPunctuation) {
                    RuleSettingIcon(
                        systemName: "circle.lefthalf.filled",
                        color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                    .help("Force English Punctuation".i18n())
                }

                RuleIconSlot(isVisible: app.doNotRestoreKeyboard || app.doRestoreKeyboard, aligned: alignIcons && activeColumns.restoreStrategy) {
                    if app.doNotRestoreKeyboard {
                        RuleSettingIcon(
                            systemName: KeyboardRestoreStrategy.UseDefaultKeyboardInstead.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                        .help(KeyboardRestoreStrategy.UseDefaultKeyboardInstead.name)
                    } else if app.doRestoreKeyboard {
                        RuleSettingIcon(
                            systemName: KeyboardRestoreStrategy.RestorePreviouslyUsedOne.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                        .help(KeyboardRestoreStrategy.RestorePreviouslyUsedOne.name)
                    }
                }

                RuleIconSlot(isVisible: app.functionKeyMode != nil, aligned: alignIcons && activeColumns.functionKeyMode) {
                    if let functionKeyMode = app.functionKeyMode {
                        if functionKeyMode == .functionKeys {
                            RuleSettingIcon(
                                circledSystemName: "fn",
                                color: isSelected ? .primary : RuleSettingIconStyle.functionKeysColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                            .help("Use Function Keys".i18n())
                        } else {
                            RuleSettingIcon(
                                circledSystemName: "sun.max",
                                color: isSelected ? .primary : RuleSettingIconStyle.functionKeysColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                            .help("Use Media Keys".i18n())
                        }
                    }
                }

                RuleIconSlot(
                    isVisible: hasWarning && app.forcedKeyboard != nil,
                    aligned: alignIcons && activeColumns.warningBeforeKeyboard
                ) {
                    RuleWarningIcon(toolTip: "Enhanced Mode Required".i18n())
                }

                if let forcedKeyboard = app.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: keyboardIconSize)
                        .foregroundColor(.primary)
                        .opacity(isSelected ? 0.92 : 0.85)
                        .frame(width: 22, height: RuleSettingIconStyle.size, alignment: .center)
                        .help(forcedKeyboard.name)
                } else if hasWarning {
                    RuleWarningIcon(toolTip: "Enhanced Mode Required".i18n())
                        .frame(
                            width: alignIcons ? activeColumns.trailingSlotWidth : RuleSettingIconStyle.size,
                            height: RuleSettingIconStyle.size,
                            alignment: .center
                        )
                } else if alignIcons && activeColumns.trailingSlotWidth > 0 {
                    Color.clear
                        .frame(width: activeColumns.trailingSlotWidth, height: RuleSettingIconStyle.size)
                }
            }
            .fixedSize()
            .opacity(app.disabled ? 0.45 : 1.0)
        }
        .help(app.displayName)
        .contextMenu {
            Button(app.disabled ? "Enable".i18n() : "Disable".i18n()) {
                preferencesVM.setDisabled(app, !app.disabled)
            }
            Button("Reset Settings".i18n()) {
                preferencesVM.setForceKeyboard(app, nil)
                preferencesVM.setDoNotRestoreKeyboard(app, false)
                preferencesVM.setDoRestoreKeyboard(app, false)
                preferencesVM.setHideIndicator(app, false)
                preferencesVM.setForceEnglishPunctuation(app, false)
                preferencesVM.setFunctionKeyMode(app, nil)
            }
            Divider()
            Button("Delete".i18n(), role: .destructive, action: onDelete)
        }
    }
}
