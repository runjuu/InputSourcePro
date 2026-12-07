import SwiftUI

struct TroubleshootingSettingsView: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    @State var isShowCJKVFixEnableFailedView = false

    var body: some View {
        let isCJKVFixEnabledBinding = Binding(
            get: { preferencesVM.preferences.isCJKVFixEnabled },
            set: { onToggleCJKVFix($0) }
        )
        let cJKVFixStrategyBinding = Binding(
            get: { preferencesVM.preferences.cJKVFixStrategy },
            set: { onSelectCJKVFixStrategy($0) }
        )

        ScrollView {
            VStack(spacing: 18) {
                SettingsSection(title: "") {
                    VStack(alignment: .leading, spacing: 12) {
                        if #available(macOS 26.0, *) {
                            HStack(spacing: 12) {
                                Text("Enabled CJKV Fix".i18n())
                                    .font(.headline)

                                Spacer()

                                EnhancedModeRequiredBadge()

                                Toggle("", isOn: isCJKVFixEnabledBinding)
                                    .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                    .labelsHidden()
                                    .accessibilityLabel("Enabled CJKV Fix".i18n())
                            }
                        } else {
                            HStack {
                                Toggle("", isOn: isCJKVFixEnabledBinding)
                                    .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .accessibilityLabel("Enabled CJKV Fix".i18n())

                                Text("Enabled CJKV Fix".i18n())
                                    .font(.headline)

                                Spacer()

                                EnhancedModeRequiredBadge()
                            }
                        }

                        Text(.init("Enabled CJKV Fix Description".i18n()))
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 6) {
                            Picker("", selection: cJKVFixStrategyBinding) {
                                ForEach(CJKVFixStrategy.allCases) { strategy in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(strategy.name)

                                        Text(.init(strategy.explanation))
                                            .font(.body)
                                            .foregroundColor(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .tag(strategy)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.radioGroup)
                            .accessibilityLabel("CJKV Fix Method".i18n())
                            .disabled(!preferencesVM.preferences.isEnhancedModeEnabled)
                        }
                    }
                    .padding()
                }
                
                SettingsSection(title: "") {
                    CursorLagFixView()
                }

                SettingsSection(title: "") {
                    FeedbackButton()
                }
            }
            .padding()
        }
        .settingsScrollBackground()
        .sheet(isPresented: $isShowCJKVFixEnableFailedView) {
            CJKVFixEnableFailedView(isPresented: $isShowCJKVFixEnableFailedView)
        }
    }

    func onToggleCJKVFix(_ isCJKVFixEnabled: Bool) {
        if isCJKVFixEnabled {
            let selectedStrategy = preferencesVM.preferences.cJKVFixStrategy

            if selectedStrategy == .previousInputSourceShortcut,
               InputSourceSwitcher.getPreviousInputSourceShortcut() == nil {
                isShowCJKVFixEnableFailedView = true
            } else {
                preferencesVM.update {
                    $0.isCJKVFixEnabled = true
                    $0.cJKVFixStrategy = selectedStrategy
                }
            }
        } else {
            preferencesVM.update {
                $0.isCJKVFixEnabled = false
            }
        }
    }

    func onSelectCJKVFixStrategy(_ cJKVFixStrategy: CJKVFixStrategy) {
        if preferencesVM.preferences.isCJKVFixEnabled,
           cJKVFixStrategy == .previousInputSourceShortcut,
           InputSourceSwitcher.getPreviousInputSourceShortcut() == nil {
            isShowCJKVFixEnableFailedView = true
            return
        }

        preferencesVM.update {
            $0.cJKVFixStrategy = cJKVFixStrategy
        }
    }
}

enum CursorSettingStatus {
    case enabled
    case disabled
    case undefined
    case unknown
}
