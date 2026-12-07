import SwiftUI

struct AdditionalCursorSupportView: View {
    @ObservedObject private var helper = CaretHelperManager.shared
    @State private var showSetup = false
    @State private var confirmUninstall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Additional cursor support".i18n())
                    Text("Help the indicator follow the text cursor in more apps.".i18n())
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if helper.status.installed {
                    Button("Uninstall…".i18n()) { confirmUninstall = true }
                        .disabled(helper.isBusy)
                }
                if !helper.status.isReady {
                    Button((helper.error != nil ? "Review setup…" : "Set up…").i18n()) {
                        showSetup = true
                    }
                    .disabled(helper.isBusy || !helper.canActivate)
                }
            }
            if let operation = helper.operation {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(operation.title).font(.callout)
                }
                .accessibilityElement(children: .combine)
            } else if let error = helper.error {
                warningBanner(error)
            } else if helper.status.installed && !helper.status.enabled {
                warningBanner("Permission required. Choose Set up to enable Cursor Helper.".i18n())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .task { await helper.refresh() }
        .sheet(isPresented: $showSetup) {
            CaretHelperSheet()
        }
        .alert("Uninstall cursor helper?".i18n(), isPresented: $confirmUninstall) {
            Button("Cancel".i18n(), role: .cancel) {}
            Button("Uninstall".i18n(), role: .destructive) {
                Task { await helper.uninstall() }
            }
        } message: {
            Text("This turns off additional cursor support and removes the helper from this Mac. Standard cursor tracking will remain available.".i18n())
        }
    }

    private func warningBanner(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SwiftUI.Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundColor(.orange)
            Text(message)
                .font(.callout)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.orange.opacity(0.22), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct CaretHelperSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var helper = CaretHelperManager.shared
    @State private var attemptedSetup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up additional cursor support".i18n())
                .font(.headline)
            if helper.isActive {
                Label("Additional cursor support is on.".i18n(), systemImage: "checkmark.circle")
            } else {
                Text("Install Cursor Helper to keep the indicator next to the text cursor in more apps.".i18n())
                Text("macOS treats the helper as an input method, so its permission dialog warns about access to what you type. Cursor Helper uses the cursor’s position and does not read or record your text.".i18n())
                    .foregroundColor(.secondary)
            }

            if let operation = helper.operation {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(operation.title)
                }
                .accessibilityElement(children: .combine)
                if operation == .permission {
                    Text("In System Settings, choose Allow to enable Cursor Helper.".i18n())
                        .foregroundColor(.secondary)
                }
            } else if let error = helper.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }

            HStack {
                Spacer()
                Button((attemptedSetup ? "Close" : "Cancel").i18n()) {
                    helper.cancelPermissionRequest()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(helper.isBusy && helper.operation != .permission)
                if !helper.isActive {
                    Button((attemptedSetup ? "Try again" : (helper.status.installed ? "Continue setup" : "Install and continue")).i18n()) {
                        attemptedSetup = true
                        Task { await helper.setup() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(helper.isBusy || !helper.canActivate)
                } else {
                    Button("Done".i18n()) { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            if attemptedSetup && !helper.status.enabled && helper.error != nil && !helper.isBusy {
                Text("If the permission dialog did not appear, close System Settings and try again.".i18n())
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 460)
        .settingsModalBackground()
        .interactiveDismissDisabled(helper.isBusy)
    }
}
