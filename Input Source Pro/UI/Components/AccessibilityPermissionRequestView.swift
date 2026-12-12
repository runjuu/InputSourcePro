import SwiftUI

struct AccessibilityPermissionRequestView: View {
    @EnvironmentObject var permissionsVM: PermissionsVM
    @EnvironmentObject var preferencesVM: PreferencesVM

    @Binding var isPresented: Bool

    @State var isDisableTips: Bool = true

    var body: some View {
        VStack(alignment: .leading) {
            Text(.init("Enhanced Mode Permission Description".i18n()))
                .lineSpacing(4)

            HStack {
                Button(action: URL.howToEnableAccessbility.open) {
                    SwiftUI.Image(systemName: "questionmark")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(QuestionButtonStyle())
                .accessibilityLabel("Help".i18n())
                .help("Help".i18n())
                .disabled(isDisableTips)

                Spacer()

                Button("Cancel".i18n(), action: cancel)
                    .keyboardShortcut(.cancelAction)

                Button("Open Accessibility Settings".i18n()) {
                    NSWorkspace.shared.openAccessibilityPreferences()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top)
        }
        .padding()
        .lineLimit(nil)
        .frame(width: 400)
        .onChange(of: permissionsVM.isAccessibilityEnabled, perform: whenAccessibilityEnabled)
        .onAppear {
            DispatchQueue.main.async {
                isDisableTips = false
            }
        }
    }

    func cancel() {
        isPresented = false
    }

    func whenAccessibilityEnabled(_ isAccessibilityEnabled: Bool) {
        if isAccessibilityEnabled {
            isPresented = false
            preferencesVM.update {
                $0.isEnhancedModeEnabled = true
            }
        }
    }
}
