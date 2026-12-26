import SwiftUI

struct RuleListEditor: NSViewRepresentable {
    private let anchor = NSView()

    func makeNSView(context: Context) -> NSView { anchor }
    func updateNSView(_ nsView: NSView, context: Context) {}

    func commitMarkedText() {
        Self.commitMarkedText(in: anchor.window)
    }

    static func commitMarkedText(in window: NSWindow?) {
        guard let window,
              let editor = window.firstResponder as? NSTextView,
              editor.isFieldEditor, editor.hasMarkedText(),
              !(editor.delegate is NSSearchField)
        else { return }
        window.makeFirstResponder(nil)
    }

    func selection<ID: Hashable>(_ selection: Binding<Set<ID>>) -> Binding<Set<ID>> {
        Binding(
            get: { selection.wrappedValue },
            set: { ids in
                guard ids != selection.wrappedValue else { return }
                commitMarkedText()
                selection.wrappedValue = ids
            }
        )
    }
}

struct AppRulesListColumn: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState
    @EnvironmentObject var rulesLayout: RulesLayoutState
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "bundleName", ascending: true)])
    private var appCustomizations: FetchedResults<AppRule>
    @State private var ruleChangeVersion = 0
    @State private var selectionQuery: String?
    @State private var showBulkDeleteConfirmation = false

    private func filteredApps(in snapshot: RuleListSnapshot) -> [AppRule] {
        let query = rulesSelection.appSearchQuery
        let retained = selectionQuery == query ? rulesSelection.selectedApps : []
        return appCustomizations.filter {
            retained.contains($0) || RuleSearchFilter.matches(
                query: query,
                fields: [$0.displayName, $0.bundleId, snapshot.keyboard(for: $0.inputSourceId)?.name]
            )
        }
    }

    private var visibleSelection: Set<AppRule> {
        rulesSelection.selectedApps.intersection(filteredApps(in: RuleListSnapshot()))
    }

    var body: some View {
        let _ = ruleChangeVersion
        let snapshot = RuleListSnapshot()
        let apps = filteredApps(in: snapshot)
        VStack(alignment: .leading, spacing: 0) {
            ApplicationPicker(
                filteredApps: apps,
                snapshot: snapshot,
                hasApps: !appCustomizations.isEmpty,
                selectedApp: $rulesSelection.selectedApps,
                searchQuery: $rulesSelection.appSearchQuery,
                listWidth: rulesLayout.rulesListWidth,
                onAdd: selectApp,
                onDeleteSelected: requestRemoveApps
            )
            .border(width: 1, edges: [.bottom], color: Color(NSColor.gridColor))

            RuleListBottomBar(
                onAdd: selectApp,
                onRemove: requestRemoveApps,
                isRemoveDisabled: rulesSelection.selectedApps.isEmpty
            ) {
                RunningApplicationsPicker(onSelect: selectRunningApp)
                    .fixedSize()
            }
        }
        .reconcileRuleSelection(
            $rulesSelection.selectedApps,
            visible: apps,
            query: rulesSelection.appSearchQuery,
            selectionQuery: $selectionQuery
        )
        .onReceive(preferencesVM.runtimeRuleChanges) {
            ruleChangeVersion &+= 1
        }
        .alert(
            String(format: "Delete %@ Apps?".i18n(), "\(rulesSelection.selectedApps.count)"),
            isPresented: $showBulkDeleteConfirmation
        ) {
            Button("Cancel".i18n(), role: .cancel) {}
            Button("Delete".i18n(), role: .destructive) {
                removeAppsNow()
            }
        } message: {
            Text("Delete Multiple Apps Message".i18n())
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

    func requestRemoveApps() {
        let count = visibleSelection.count
        guard count > 0 else { return }
        if RuleDeletionPolicy.requiresConfirmation(count: count) {
            showBulkDeleteConfirmation = true
        } else {
            removeAppsNow()
        }
    }

    func removeAppsNow() {
        for app in visibleSelection {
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
