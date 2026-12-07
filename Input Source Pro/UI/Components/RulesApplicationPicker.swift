import SwiftUI

struct ApplicationPicker: View {
    @Binding var selectedApp: Set<AppRule>
    var listWidth: CGFloat = 270
    var onDeleteSelected: (() -> Void)? = nil

    @EnvironmentObject var preferencesVM: PreferencesVM

    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "bundleName", ascending: true)])
    var appCustomizations: FetchedResults<AppRule>

    @State private var ruleChangeVersion = 0

    let appIconSize: CGFloat = 18
    let keyboardIconSize: CGFloat = 16

    var body: some View {
        let _ = ruleChangeVersion
        let activeColumns = RuleActiveIconColumns(
            hideIndicator: appCustomizations.contains { $0.hideIndicator },
            forceEnglishPunctuation: appCustomizations.contains { $0.forceEnglishPunctuation },
            restoreStrategy: appCustomizations.contains { $0.doNotRestoreKeyboard || $0.doRestoreKeyboard },
            functionKeyMode: appCustomizations.contains { $0.functionKeyMode != nil },
            warningBeforeKeyboard: appCustomizations.contains {
                preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) && $0.forcedKeyboard != nil
            },
            forcedKeyboard: appCustomizations.contains { $0.forcedKeyboard != nil },
            warningOnly: appCustomizations.contains {
                preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: $0.bundleId) && $0.forcedKeyboard == nil
            }
        )
        let alignIcons = activeColumns.shouldAlign(inListWidth: listWidth)

        VStack(spacing: 0) {
            List(appCustomizations, id: \.self, selection: $selectedApp) { app in
                ApplicationPickerRow(
                    app: app,
                    isSelected: selectedApp.contains(app),
                    alignIcons: alignIcons,
                    activeColumns: activeColumns,
                    appIconSize: appIconSize,
                    keyboardIconSize: keyboardIconSize,
                    onDelete: {
                        if selectedApp.contains(app) {
                            for selected in selectedApp {
                                preferencesVM.removeAppCustomization(selected)
                            }
                            selectedApp.removeAll()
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
        .onAppear {
            if selectedApp.isEmpty, let app = appCustomizations.first {
                selectedApp = [app]
            }
        }
        .onReceive(preferencesVM.runtimeRuleChanges) {
            ruleChangeVersion &+= 1
        }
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
            } else {
                SwiftUI.Image(systemName: "app.dashed")
                    .resizable()
                    .frame(width: appIconSize, height: appIconSize)
            }

            Text(app.displayName)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                let hasWarning = preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: app.bundleId)

                RuleIconSlot(isVisible: app.hideIndicator, aligned: alignIcons && activeColumns.hideIndicator) {
                    RuleSettingIcon(
                        systemName: "eye.slash.circle.fill",
                        color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                RuleIconSlot(isVisible: app.forceEnglishPunctuation, aligned: alignIcons && activeColumns.forceEnglishPunctuation) {
                    RuleSettingIcon(
                        systemName: "circle.lefthalf.filled",
                        color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                RuleIconSlot(isVisible: app.doNotRestoreKeyboard || app.doRestoreKeyboard, aligned: alignIcons && activeColumns.restoreStrategy) {
                    if app.doNotRestoreKeyboard {
                        RuleSettingIcon(
                            systemName: KeyboardRestoreStrategy.UseDefaultKeyboardInstead.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
                    } else if app.doRestoreKeyboard {
                        RuleSettingIcon(
                            systemName: KeyboardRestoreStrategy.RestorePreviouslyUsedOne.systemImageName,
                            color: isSelected ? .primary : RuleSettingIconStyle.restoreStrategyColor
                        )
                        .opacity(isSelected ? 0.92 : 0.85)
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
                        } else {
                            RuleSettingIcon(
                                systemName: "play.circle.fill",
                                color: isSelected ? .primary : RuleSettingIconStyle.functionKeysColor
                            )
                            .opacity(isSelected ? 0.92 : 0.85)
                        }
                    }
                }

                RuleIconSlot(
                    isVisible: hasWarning && app.forcedKeyboard != nil,
                    aligned: alignIcons && activeColumns.warningBeforeKeyboard
                ) {
                    RuleWarningIcon()
                }

                if let forcedKeyboard = app.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: keyboardIconSize)
                        .foregroundColor(.primary)
                        .opacity(isSelected ? 0.92 : 0.85)
                        .frame(width: 22, height: RuleSettingIconStyle.size, alignment: .center)
                } else if hasWarning {
                    RuleWarningIcon()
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
        }
        .help(app.displayName)
        .contextMenu {
            Button(app.disabled ? "Enable".i18n() : "Disable".i18n()) {
                preferencesVM.setDisabled(app, !app.disabled)
            }
            Divider()
            Button("Delete".i18n(), role: .destructive, action: onDelete)
        }
    }
}
