import SwiftUI

struct RulesSettingsView: View {
    @State var selectedApp = Set<AppRule>()

    @EnvironmentObject var preferencesVM: PreferencesVM

    var items: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map { PickerItem(id: $0.id, title: $0.name, toolTip: $0.id) }
    }

    var body: some View {
        let leftMinWidth = RuleSplitMetrics.appRulesLeftMinWidth

        RulesCardContainer {
            VStack(alignment: .leading, spacing: 0) {
                RulesSplitView(
                    leftMinWidth: leftMinWidth,
                    rightMinWidth: RuleSplitMetrics.detailMinWidth(),
                    idealLeftWidth: max(leftMinWidth, 270)
                ) {
                    VStack(alignment: .leading, spacing: 0) {
                        ApplicationPicker(selectedApp: $selectedApp)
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
                            .disabled(selectedApp.isEmpty)

                            RunningApplicationsPicker(onSelect: selectRunningApp)
                                .fixedSize()

                            Spacer(minLength: 0)
                        }
                        .padding(10)
                    }
                } right: {
                    ApplicationDetail(selectedApp: $selectedApp)
                }
            }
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
            selectedApp = Set(panel.urls.map {
                preferencesVM.addAppCustomization($0, bundleId: $0.bundleId())
            })
        }
    }

    func removeApp() {
        for app in selectedApp {
            preferencesVM.removeAppCustomization(app)
        }
        selectedApp.removeAll()
    }

    func selectRunningApp(_ app: NSRunningApplication) {
        if let appRule = preferencesVM.addAppCustomization(app) {
            selectedApp = Set([appRule])
        }
    }
}
