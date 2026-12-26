import SwiftUI

struct EnhancedModeToggle: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM

    @State var isShowAccessibilityRequest = false

    var body: some View {
        let isDetectSpotlightLikeAppBinding = Binding(
            get: { preferencesVM.preferences.isEnhancedModeEnabled },
            set: { onNeedDetectSpotlightLikeApp($0) }
        )

        Group {
            if #available(macOS 26.0, *) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Enhanced Mode".i18n())

                        Text(.init("Enhanced Mode Description".i18n()))
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    Toggle("Enhanced Mode".i18n(), isOn: isDetectSpotlightLikeAppBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Toggle("Enhanced Mode".i18n(), isOn: isDetectSpotlightLikeAppBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Enhanced Mode".i18n())

                        Text(.init("Enhanced Mode Description".i18n()))
                            .font(.system(size: 12))
                            .opacity(0.8)
                    }

                    Spacer()
                }
                .padding()
            }
        }
        .sheet(isPresented: $isShowAccessibilityRequest) {
            AccessibilityPermissionRequestView(isPresented: $isShowAccessibilityRequest)
        }
    }

    func onNeedDetectSpotlightLikeApp(_ isDetectSpotlightLikeApp: Bool) {
        preferencesVM.update {
            if isDetectSpotlightLikeApp {
                if permissionsVM.isAccessibilityEnabled {
                    $0.isEnhancedModeEnabled = true
                } else {
                    isShowAccessibilityRequest = true
                }
            } else {
                $0.isEnhancedModeEnabled = false
            }
        }
    }
}
