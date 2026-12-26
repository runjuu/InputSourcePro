import SwiftUI
import UniformTypeIdentifiers

struct ApplicationPicker: View {
    let filteredApps: [AppRule]
    let snapshot: RuleListSnapshot
    let hasApps: Bool
    @Binding var selectedApp: Set<AppRule>
    @Binding var searchQuery: String
    var listWidth: CGFloat = 270
    var onAdd: (() -> Void)? = nil
    var onDeleteSelected: (() -> Void)? = nil

    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject private var rulesSelection: RulesSelectionState

    @State private var isDropTargeted = false

    let appIconSize: CGFloat = 18
    let keyboardIconSize: CGFloat = 16

    var body: some View {
        let activeColumns = RuleActiveIconColumns(
            hideIndicator: filteredApps.contains { $0.hideIndicator },
            forceEnglishPunctuation: filteredApps.contains { $0.forceEnglishPunctuation },
            restoreStrategy: filteredApps.contains { preferencesVM.keyboardRestoreStrategy(for: $0) != nil },
            functionKeyMode: filteredApps.contains { $0.functionKeyMode != nil },
            warningBeforeKeyboard: filteredApps.contains {
                preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) && snapshot.keyboard(for: $0.inputSourceId) != nil
            },
            forcedKeyboard: filteredApps.contains { snapshot.keyboard(for: $0.inputSourceId) != nil },
            warningOnly: filteredApps.contains {
                preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) && snapshot.keyboard(for: $0.inputSourceId) == nil
            }
        )
        let alignIcons = activeColumns.shouldAlign(inListWidth: listWidth)

        VStack(spacing: 0) {
            if !hasApps {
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
                        snapshot: snapshot,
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
                .id(rulesSelection.appListID)
                .hideRuleListScrollBackground()
                .onDeleteCommand {
                    onDeleteSelected?()
                }
            }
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
                rulesSelection.selectAddedApps(Set(addedRules))
            }
        }
        return true
    }
}

private struct ApplicationPickerRow: View {
    @ObservedObject var app: AppRule
    let snapshot: RuleListSnapshot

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
                let forcedKeyboard = snapshot.keyboard(for: app.inputSourceId)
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

                let strategy = preferencesVM.keyboardRestoreStrategy(for: app)
                RuleIconSlot(isVisible: strategy != nil, aligned: alignIcons && activeColumns.restoreStrategy) {
                    if let strategy {
                        RuleSettingIcon(
                            systemName: strategy.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                        .help(strategy.name)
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
                    isVisible: hasWarning && forcedKeyboard != nil,
                    aligned: alignIcons && activeColumns.warningBeforeKeyboard
                ) {
                    RuleWarningIcon(toolTip: "Enhanced Mode Required".i18n())
                }

                if let forcedKeyboard {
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
                preferencesVM.resetAppRuleSettings(app)
            }
            Divider()
            Button("Delete".i18n(), role: .destructive, action: onDelete)
        }
    }
}
