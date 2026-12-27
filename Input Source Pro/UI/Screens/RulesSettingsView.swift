import Combine
import SwiftUI

struct RuleListEditor: View {
    private struct Anchor: NSViewRepresentable {
        let view = NSView()

        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }

    private let anchor = Anchor()
    private let selectionChanges = PassthroughSubject<() -> Void, Never>()

    var body: some View {
        anchor.onReceive(selectionChanges) { apply in apply() }
    }

    func revealSelection<ID: Hashable>(_ selection: Binding<Set<ID>>, in proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            guard let window = anchor.view.window, let id = selection.wrappedValue.first else { return }
            // AppKit replaces estimated row heights after the first scroll lays out the new row.
            window.layoutIfNeeded()
            proxy.scrollTo(id, anchor: .center)
            DispatchQueue.main.async {
                guard selection.wrappedValue.contains(id) else { return }
                window.layoutIfNeeded()
                proxy.scrollTo(id)
            }
        }
    }

    func commitMarkedText() {
        Self.commitMarkedText(in: anchor.view.window)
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
                selectionChanges.send {
                    guard ids != selection.wrappedValue else { return }
                    commitMarkedText()
                    selection.wrappedValue = ids
                }
            }
        )
    }
}

struct RuleSelectionSync<Selection: Equatable>: ViewModifier {
    let selection: Selection
    let sync: (Selection?) -> Void
    @State private var previous: Selection?

    func body(content: Content) -> some View {
        content.onReceive(Just(selection)) { current in
            guard previous != current else { return }
            sync(previous)
            previous = current
        }
    }
}

struct AppRulesListColumn: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState
    @EnvironmentObject var rulesLayout: RulesLayoutState
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "bundleName", ascending: true)])
    private var appCustomizations: FetchedResults<AppRule>
    @State private var ruleChangeVersion = 0
    @State private var editor = RuleListEditor()
    @State private var selectionQuery: String?
    @State private var appsPendingDeletion: Set<AppRule>?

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
                selectedApp: editor.selection($rulesSelection.selectedApps),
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
            listID: rulesSelection.appListID,
            editor: editor,
            query: rulesSelection.appSearchQuery,
            selectionQuery: $selectionQuery
        )
        .onReceive(preferencesVM.runtimeRuleChanges) {
            ruleChangeVersion &+= 1
        }
        .alert(
            String(format: "Delete %@ Apps?".i18n(), "\(appsPendingDeletion?.count ?? 0)"),
            isPresented: Binding(
                get: { appsPendingDeletion != nil },
                set: { if !$0 { appsPendingDeletion = nil } }
            ),
            presenting: appsPendingDeletion
        ) { apps in
            Button("Cancel".i18n(), role: .cancel) {}
            Button("Delete".i18n(), role: .destructive) {
                removeAppsNow(apps)
            }
        } message: { _ in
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
            let apps = panel.urls.map {
                preferencesVM.addAppCustomization($0, bundleId: $0.bundleId())
            }
            rulesSelection.selectAddedApps(Set(apps))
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
        let apps = visibleSelection
        guard !apps.isEmpty else { return }
        if RuleDeletionPolicy.requiresConfirmation(count: apps.count) {
            appsPendingDeletion = apps
        } else {
            removeAppsNow(apps)
        }
    }

    private func removeAppsNow(_ apps: Set<AppRule>) {
        for app in apps where app.managedObjectContext != nil && !app.isDeleted {
            preferencesVM.removeAppCustomization(app)
        }
        rulesSelection.selectedApps.subtract(apps)
    }

    func selectRunningApp(_ app: NSRunningApplication) {
        rulesSelection.appSearchQuery = ""
        if let appRule = preferencesVM.addAppCustomization(app) {
            rulesSelection.selectAddedApps([appRule])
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
