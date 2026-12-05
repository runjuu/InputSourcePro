import SwiftUI

struct ApplicationPicker: View {
    @Binding var selectedApp: Set<AppRule>

    @EnvironmentObject var preferencesVM: PreferencesVM

    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "bundleName", ascending: true)])
    var appCustomizations: FetchedResults<AppRule>

    let appIconSize: CGFloat = 18
    let keyboardIconSize: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            List(appCustomizations, id: \.self, selection: $selectedApp) { app in
                ApplicationPickerRow(
                    app: app,
                    isSelected: selectedApp.contains(app),
                    appIconSize: appIconSize,
                    keyboardIconSize: keyboardIconSize
                )
            }
            .hideRuleListScrollBackground()
        }
        .onAppear {
            if let app = appCustomizations.first {
                selectedApp.update(with: app)
            }
        }
    }
}

private struct ApplicationPickerRow: View {
    @ObservedObject var app: AppRule

    @EnvironmentObject var preferencesVM: PreferencesVM

    let isSelected: Bool
    let appIconSize: CGFloat
    let keyboardIconSize: CGFloat

    var body: some View {
        HStack {
            Toggle("", isOn: Binding(
                get: { !app.disabled },
                set: { isEnabled in
                    preferencesVM.setDisabled(app, !isEnabled)
                }
            ))
            .labelsHidden()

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
                if app.hideIndicator {
                    RuleSettingIcon(
                        systemName: "eye.slash.circle.fill",
                        color: isSelected ? .primary : RuleSettingIconStyle.indicatorColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                if app.forceEnglishPunctuation {
                    RuleSettingIcon(
                        systemName: "circle.lefthalf.filled",
                        color: isSelected ? .primary : RuleSettingIconStyle.punctuationColor
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

                if preferencesVM.needDisplayEnhancedModePrompt(bundleIdentifier: app.bundleId) {
                    RuleSettingIcon(
                        systemName: "exclamationmark.triangle.fill",
                        color: isSelected ? .primary : Color(red: 1.0, green: 0.84, blue: 0.0)
                    )
                    .opacity(isSelected ? 0.92 : 0.85)
                }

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

                if let forcedKeyboard = app.forcedKeyboard {
                    InputSourceIconView(inputSource: forcedKeyboard, height: keyboardIconSize)
                        .foregroundColor(.primary)
                        .opacity(isSelected ? 0.92 : 0.85)
                }
            }
        }
        .help(app.displayName)
    }
}
