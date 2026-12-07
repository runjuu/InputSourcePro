import SwiftUI

struct EnhancedModeRequiredBadge: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var permissionsVM: PermissionsVM
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isShowAccessibilityRequest = false

    var body: some View {
        Button(action: enableEnhancedMode) {
            Text("Enhanced Mode Required".i18n())
                .lineLimit(1)
        }
        .buttonStyle(EnhanceModeRequiredButtonStyle())
        .fixedSize()
        .disabled(preferencesVM.preferences.isEnhancedModeEnabled)
        .accessibilityHidden(preferencesVM.preferences.isEnhancedModeEnabled)
        .opacity(preferencesVM.preferences.isEnhancedModeEnabled ? 0 : 1)
        .animation(reduceMotion ? nil : .easeInOut, value: preferencesVM.preferences.isEnhancedModeEnabled)
        .sheet(isPresented: $isShowAccessibilityRequest) {
            AccessibilityPermissionRequestView(isPresented: $isShowAccessibilityRequest)
        }
    }

    private func enableEnhancedMode() {
        if permissionsVM.isAccessibilityEnabled {
            preferencesVM.update {
                $0.isEnhancedModeEnabled = true
            }
        } else {
            isShowAccessibilityRequest = true
        }
    }
}

struct EnhanceModeRequiredButtonStyle: ButtonStyle {
    func makeBody(configuration: Self.Configuration) -> some View {
        configuration.label
            .font(.footnote)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.yellow)
            .foregroundColor(Color.black.opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct ExperimentalBadge: View {
    var description: String? = nil

    @State private var isPresented = false

    var body: some View {
        if let description {
            Button(action: { isPresented.toggle() }) {
                badgeLabel
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isPresented, arrowEdge: .top) {
                Text(description)
                    .font(.body)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(width: 300, alignment: .leading)
            }
        } else {
            badgeLabel
        }
    }

    private var badgeLabel: some View {
        Text("Experimental".i18n())
            .lineLimit(1)
            .font(.footnote)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.purple.opacity(0.85))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize()
    }
}
