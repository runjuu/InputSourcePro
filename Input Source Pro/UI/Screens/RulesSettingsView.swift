import SwiftUI

struct AppRulesListColumn: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState
    @EnvironmentObject var rulesLayout: RulesLayoutState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ApplicationPicker(
                selectedApp: $rulesSelection.selectedApps,
                listWidth: rulesLayout.rulesListWidth
            )
            .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))

            HStack(spacing: 5) {
                Button(action: selectApp) {
                    SwiftUI.Image(systemName: "plus")
                        .frame(width: 14, height: 14)
                }
                .fixedSize()

                Button(action: removeApp) {
                    SwiftUI.Image(systemName: "minus")
                        .frame(width: 14, height: 14)
                }
                .fixedSize()
                .disabled(rulesSelection.selectedApps.isEmpty)

                RunningApplicationsPicker(onSelect: selectRunningApp)
                    .fixedSize()

                Spacer(minLength: 0)
            }
            .padding(10)
        }
    }

    func selectApp() {
        let panel = NSOpenPanel()

        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]

        if let applicationPath = NSSearchPathForDirectoriesInDomains(
            .applicationDirectory,
            .localDomainMask,
            true
        ).first {
            panel.directoryURL = URL(fileURLWithPath: applicationPath, isDirectory: true)
        }

        if panel.runModal() == .OK {
            rulesSelection.selectedApps = Set(panel.urls.map {
                preferencesVM.addAppCustomization($0, bundleId: $0.bundleId())
            })
        }
    }

    func removeApp() {
        for app in rulesSelection.selectedApps {
            preferencesVM.removeAppCustomization(app)
        }
        rulesSelection.selectedApps.removeAll()
    }

    func selectRunningApp(_ app: NSRunningApplication) {
        if let appRule = preferencesVM.addAppCustomization(app) {
            rulesSelection.selectedApps = Set([appRule])
        }
    }
}

struct RulesSettingsView: View {
    @StateObject private var rulesSelection = RulesSelectionState()
    @StateObject private var rulesLayout = RulesLayoutState()

    var body: some View {
        HStack(spacing: 0) {
            AppRulesListColumn()
                .frame(width: RuleSplitMetrics.rulesListMinWidth)
            Divider()
            ApplicationDetail(selectedApp: $rulesSelection.selectedApps)
        }
        .environmentObject(rulesSelection)
        .environmentObject(rulesLayout)
    }
}
