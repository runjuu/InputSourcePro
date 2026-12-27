import SwiftUI

struct PreferencesSidebarView: View {
    static let iconSize: CGFloat = 20
    static let iconSpacing: CGFloat = 8

    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        let selectionBinding = Binding<NavigationVM.Nav?>(
            get: { navigationVM.selection },
            set: { newValue in
                if let newValue {
                    navigationVM.selection = newValue
                }
            }
        )

        List(selection: selectionBinding) {
            ForEach(NavigationVM.Nav.grouped, id: \.id) { group in
                if group.title.isEmpty {
                    ForEach(group.nav) { nav in
                        sidebarRow(for: nav)
                    }
                } else {
                    Section(group.title.i18n()) {
                        ForEach(group.nav) { nav in
                            sidebarRow(for: nav)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .hideSidebarScrollBackground()
        .safeAreaInset(edge: .bottom) {
            SidebarSyncFooterView(
                settingsSync: preferencesVM.settingsSync,
                versionText: "\(preferencesVM.versionStr) (\(preferencesVM.buildStr))",
                onOpenSyncSettings: { navigationVM.openSettingsSync() }
            )
        }
    }

    private func sidebarRow(for nav: NavigationVM.Nav) -> some View {
        HStack(spacing: Self.iconSpacing) {
            SidebarIconBadge(systemName: nav.icon, gradient: nav.iconGradient)
            Text(nav.displayName)
                .lineLimit(1)
        }
        .tag(nav)
    }
}

struct PreferencesDetailView: View {
    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        Group {
            if !isRulesTab(navigationVM.selection) {
                navigationVM.selection.getView()
            } else {
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.managedObjectContext, preferencesVM.container.viewContext)
        .modifier(FeedbackModal())
    }

    private func isRulesTab(_ nav: NavigationVM.Nav) -> Bool {
        nav == .appRules || nav == .browserRules || nav == .terminalRules
    }
}

struct RulesListColumnView: View {
    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM

    var body: some View {
        Group {
            switch navigationVM.selection {
            case .appRules:
                AppRulesListColumn()
            case .browserRules:
                BrowserRulesListColumn()
            case .terminalRules:
                TerminalRulesListColumn()
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.managedObjectContext, preferencesVM.container.viewContext)
    }
}

struct RulesDetailColumnView: View {
    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var rulesSelection: RulesSelectionState

    var body: some View {
        let isShowBrowserPermissionRequest = Binding(
            get: { rulesSelection.pendingBrowserPermission != nil },
            set: { isPresented in
                if !isPresented {
                    rulesSelection.pendingBrowserPermission = nil
                }
            }
        )

        Group {
            switch navigationVM.selection {
            case .appRules:
                ApplicationDetail(
                    selectedApp: $rulesSelection.selectedApps,
                    onAdd: { AppRulesListColumn.presentAddAppPanel(preferencesVM: preferencesVM, rulesSelection: rulesSelection) }
                )
            case .browserRules:
                BrowserRuleDetailPane(
                    selectedRules: $rulesSelection.selectedBrowserRules,
                    onAdd: { BrowserRulesListColumn.addNewRule(preferencesVM: preferencesVM, rulesSelection: rulesSelection) }
                )
            case .terminalRules:
                TerminalRuleDetailPane(
                    selectedRuleIds: $rulesSelection.selectedTerminalRuleIds,
                    onAdd: { TerminalRulesListColumn.addNewRule(preferencesVM: preferencesVM, rulesSelection: rulesSelection) }
                )
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.managedObjectContext, preferencesVM.container.viewContext)
        .sheet(isPresented: isShowBrowserPermissionRequest) {
            BrowserPermissionRequestView(
                isPresented: isShowBrowserPermissionRequest,
                onSuccess: {
                    guard let browser = rulesSelection.pendingBrowserPermission else { return }
                    BrowserTogglesPopoverView.setBrowser(browser, enabled: true, in: preferencesVM)
                    rulesSelection.pendingBrowserPermission = nil
                }
            )
        }
        .modifier(FeedbackModal())
    }
}

private struct SidebarSyncFooterView: View {
    @ObservedObject var settingsSync: SettingsSyncManager
    let versionText: String
    let onOpenSyncSettings: () -> Void

    private var isError: Bool {
        if case .error = settingsSync.status {
            return true
        }
        return false
    }

    var body: some View {
        if settingsSync.status.isEnabled {
            VStack(spacing: 4) {
                Button(action: onOpenSyncSettings) {
                    Text(settingsSync.status.shortLabel)
                        .font(.footnote)
                        .lineLimit(1)
                        .foregroundColor(isError ? .red : .secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(settingsSync.statusTooltip)
                .accessibilityLabel(settingsSync.status.shortLabel)

                Text(versionText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        } else {
            Text(versionText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        }
    }
}

private struct SidebarIconBadge: View {
    let systemName: String
    let gradient: (Color, Color)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [gradient.0, gradient.1],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.white.opacity(0.2), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)

            SwiftUI.Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: PreferencesSidebarView.iconSize, height: PreferencesSidebarView.iconSize)
    }
}

private extension View {
    @ViewBuilder
    func hideSidebarScrollBackground() -> some View {
        if #available(macOS 13.0, *) {
            scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

extension NavigationVM.Nav {
    var icon: String {
        switch self {
        case .general:
            return "slider.horizontal.3"

        case .appRules:
            return "square.grid.2x2"

        case .browserRules:
            return "safari"

        case .terminalRules:
            return "terminal"

        case .position:
            return "arrow.up.and.down.and.arrow.left.and.right"

        case .appearance:
            return "paintbrush"

        case .inputSourcesColorScheme:
            return "paintpalette"

        case .keyboardShortcut:
            return "command"

        case .troubleshooting:
            return "ladybug"

        case .about:
            return "info.circle"
        }
    }

    var iconGradient: (Color, Color) {
        switch self {
        case .general:
            return (Color(hex: "#8E8E93"), Color(hex: "#636366"))
        case .appRules:
            return (Color(hex: "#4DA3FF"), Color(hex: "#007AFF"))
        case .browserRules:
            return (Color(hex: "#3AC8FA"), Color(hex: "#0A84FF"))
        case .terminalRules:
            return (Color(hex: "#545458"), Color(hex: "#2C2C2E"))
        case .position:
            return (Color(hex: "#7D7AFF"), Color(hex: "#5856D6"))
        case .appearance:
            return (Color(hex: "#FF6B8B"), Color(hex: "#FF2D55"))
        case .inputSourcesColorScheme:
            return (Color(hex: "#C678FF"), Color(hex: "#AF52DE"))
        case .keyboardShortcut:
            return (Color(hex: "#FFB340"), Color(hex: "#FF9500"))
        case .troubleshooting:
            return (Color(hex: "#FF6961"), Color(hex: "#E03E36"))
        case .about:
            return (Color(hex: "#40C8E0"), Color(hex: "#0097B2"))
        }
    }

    var displayName: String {
        switch self {
        case .inputSourcesColorScheme:
            return "Color Scheme".i18n()
        default:
            return rawValue.i18n()
        }
    }

    @ViewBuilder
    func getView() -> some View {
        switch self {
        case .general:
            GeneralSettingsView()

        case .appRules:
            RulesSettingsView()

        case .browserRules:
            BrowserRulesSettingsView()

        case .terminalRules:
            TerminalRulesSettingsView()

        case .position:
            PositionSettingsView()

        case .appearance:
            AppearanceSettingsView()

        case .inputSourcesColorScheme:
            InputSourcesAppearanceSettingsView()

        case .keyboardShortcut:
            KeyboardsSettingsView()

        case .troubleshooting:
            TroubleshootingSettingsView()

        case .about:
            AboutSettingsView()
        }
    }
}
