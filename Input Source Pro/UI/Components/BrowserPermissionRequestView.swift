import SwiftUI

struct BrowserPermissionRequestView: View {
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var preferencesVM: PreferencesVM

    @Binding var isPresented: Bool

    @State var isDisableTips: Bool = true

    var onSuccess: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Permission Required".i18n())
                .font(.headline)

            Text("Browser Rules Accessibility Permission Description".i18n())
                .foregroundColor(.secondary)
                .lineSpacing(3)

            if permissionsVM.isAccessibilityEnabled {
                Label("Authorized".i18n(), systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
            }

            HStack {
                Button(action: URL.howToEnableBrowserRule.open) {
                    SwiftUI.Image(systemName: "questionmark")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(QuestionButtonStyle())
                .accessibilityLabel("Help".i18n())
                .help("Help".i18n())
                .disabled(isDisableTips)

                Spacer()

                Button("Cancel".i18n(), action: close)
                    .keyboardShortcut(.cancelAction)

                if permissionsVM.isAccessibilityEnabled {
                    Button("Done".i18n(), action: close)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Open Accessibility Settings".i18n(), action: openAccessibilityPreferences)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 440)
        .settingsModalBackground()
        .onAppear {
            DispatchQueue.main.async {
                isDisableTips = false
            }
        }
        .onChange(of: permissionsVM.isAccessibilityEnabled) { isEnabled in
            if isEnabled {
                onAuthorizeSuccess()
            }
        }
    }

    func close() {
        isPresented = false
    }

    func openAccessibilityPreferences() {
        NSWorkspace.shared.openAccessibilityPreferences()
    }

    func onAuthorizeSuccess() {
        onSuccess()
        close()
    }
}
