import SwiftUI

struct AppRulesListColumn: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState
    @EnvironmentObject var rulesLayout: RulesLayoutState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ApplicationPicker(
                selectedApp: $rulesSelection.selectedApps,
                searchQuery: $rulesSelection.appSearchQuery,
                listWidth: rulesLayout.rulesListWidth,
                onAdd: selectApp,
                onDeleteSelected: removeApp
            )
            .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))

            RuleListBottomBar(
                onAdd: selectApp,
                onRemove: removeApp,
                isRemoveDisabled: rulesSelection.selectedApps.isEmpty
            ) {
                RunningApplicationsPicker(onSelect: selectRunningApp)
                    .fixedSize()
            }
        }
    }

    static func presentAddAppPanel(preferencesVM: PreferencesVM, rulesSelection: RulesSelectionState) {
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

        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            rulesSelection.appSearchQuery = ""
            rulesSelection.selectedApps = Set(panel.urls.map {
                preferencesVM.addAppCustomization($0, bundleId: $0.bundleId())
            })
        }

        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handleSelection)
        } else {
            handleSelection(panel.runModal())
        }
    }

    func selectApp() {
        Self.presentAddAppPanel(preferencesVM: preferencesVM, rulesSelection: rulesSelection)
    }

    func removeApp() {
        for app in rulesSelection.selectedApps {
            preferencesVM.removeAppCustomization(app)
        }
        rulesSelection.selectedApps.removeAll()
    }

    func selectRunningApp(_ app: NSRunningApplication) {
        rulesSelection.appSearchQuery = ""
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
