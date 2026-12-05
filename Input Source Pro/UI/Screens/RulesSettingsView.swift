import SwiftUI

struct RulesSettingsView: View {
    @State var selectedApp = Set<AppRule>()
    @State private var leftMinWidth: CGFloat = 250
    @State private var detailMinWidth: CGFloat = 240

    @EnvironmentObject var preferencesVM: PreferencesVM

    var items: [PickerItem] {
        [PickerItem.empty]
            + InputSource.sources.map { PickerItem(id: $0.id, title: $0.name, toolTip: $0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RulesSplitView(
                leftMinWidth: leftMinWidth,
                rightMinWidth: detailMinWidth,
                idealLeftWidth: max(leftMinWidth, 290)
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    ApplicationPicker(selectedApp: $selectedApp)
                        .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))

                    HStack(spacing: 5) {
                        Button(action: selectApp) {
                            SwiftUI.Image(systemName: "plus")
                                .frame(width: 14, height: 14)
                        }

                        Button(action: removeApp) {
                            SwiftUI.Image(systemName: "minus")
                                .frame(width: 14, height: 14)
                        }
                        .disabled(selectedApp.isEmpty)

                        RunningApplicationsPicker(onSelect: selectRunningApp)

                        Spacer(minLength: 0)
                    }
                    .background(
                        HStack(spacing: 5) {
                            SwiftUI.Image(systemName: "plus").frame(width: 14, height: 14)
                            SwiftUI.Image(systemName: "minus").frame(width: 14, height: 14)
                            RunningApplicationsPicker(onSelect: selectRunningApp)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .hidden()
                        .reportRuleLeftMinWidth(padding: 28)
                    )
                    .padding(10)
                }
                .onRuleLeftMinWidthChange { width in
                    if width > 0 {
                        leftMinWidth = max(250, min(width, 340))
                    }
                }
            } right: {
                ApplicationDetail(selectedApp: $selectedApp)
                    .onRuleDetailMinWidthChange { width in
                        if width > 0 {
                            detailMinWidth = max(240, min(width, 380))
                        }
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
