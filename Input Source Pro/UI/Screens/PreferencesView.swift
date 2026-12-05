import SwiftUI
import VisualEffects

@available(macOS 26.0, *)
struct PreferencesSidebarView: View {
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
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Text("\(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        }
    }

    private func sidebarRow(for nav: NavigationVM.Nav) -> some View {
        HStack(spacing: 8) {
            SidebarIconBadge(systemName: nav.icon, gradient: nav.iconGradient)
            Text(nav.displayName)
                .lineLimit(1)
        }
        .tag(nav)
    }
}

@available(macOS 26.0, *)
struct PreferencesDetailView: View {
    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM

    @State private var asyncSelection: NavigationVM.Nav = .general

    var body: some View {
        asyncSelection.getView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.managedObjectContext, preferencesVM.container.viewContext)
            .onChange(of: navigationVM.selection) { _ in
                asyncSelection = navigationVM.selection
            }
            .onAppear {
                asyncSelection = navigationVM.selection
            }
            .modifier(FeedbackModal())
    }
}

@available(macOS 26.0, *)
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
        .frame(width: 20, height: 20)
    }
}

struct PreferencesView: View {
    @EnvironmentObject var navigationVM: NavigationVM
    @EnvironmentObject var preferencesVM: PreferencesVM
    @EnvironmentObject var indicatorVM: IndicatorVM

    @State private var asyncSelection: NavigationVM.Nav = .general

    var body: some View {
        legacyBody
            .frame(minWidth: 780, minHeight: 620)
            .environment(\.managedObjectContext, preferencesVM.container.viewContext)
            .onChange(of: navigationVM.selection) { _ in
                asyncSelection = navigationVM.selection
            }
            .onAppear {
                asyncSelection = navigationVM.selection
            }
            .modifier(FeedbackModal())
    }

    private var legacyBody: some View {
        return HStack(spacing: 0) {
            ZStack {
                VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow, state: .followsWindowActiveState)

                HStack {
                    VStack {
                        Button(action: {}) {
                            // Trap default focus ring
                            Text("Input Source Pro")
                        }

                        Spacer()
                    }
                    Spacer()
                }
                .opacity(0)

                VStack(spacing: 12) {
                    ForEach(NavigationVM.Nav.grouped, id: \.id) { group in
                        VStack(spacing: 2) {
                            if !group.title.isEmpty {
                                HStack {
                                    Text(group.title.i18n())
                                        .font(.system(size: 10))
                                        .opacity(0.6)
                                    Spacer()
                                }
                                .padding(.leading, 20)
                                .padding(.bottom, 2)
                            }

                            ForEach(group.nav) { nav in
                                let onSelect = { navigationVM.selection = nav }

                                Button(action: onSelect) {
                                    Text(nav.displayName)
                                }
                                .buttonStyle(
                                    NavButtonStyle(
                                        icon: nav.icon,
                                        isActive: navigationVM.selection == nav
                                    )
                                )
                            }
                        }
                    }

                    Spacer()

                    Text(" \(preferencesVM.versionStr) (\(preferencesVM.buildStr))")
                        .opacity(0.5)
                        .font(.system(size: 12))
                }
                .padding(.top, 40)
                .padding(.vertical)
            }
            .frame(width: 200)

            HStack {
                VStack(spacing: 0) {
                    HStack {
                        SwiftUI.Image(systemName: asyncSelection.icon)
                            .font(.system(size: 18, weight: .medium))
                            .opacity(0.8)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 0) {
                            Text("Input Source Pro")
                                .font(.system(size: 12, weight: .semibold))
                                .opacity(0.8)

                            Text(asyncSelection.displayName)
                                .font(.system(size: 11))
                                .opacity(0.6)
                        }

                        Spacer()
                    }
                    .frame(height: 52)
                    .padding(.horizontal)
                    .border(width: 1, edges: [.bottom], color: NSColor.border.color)

                    asyncSelection.getView()
                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)
            }
            .border(width: 1, edges: [.leading], color: NSColor.border.color)
        }
        .background(NSColor.background.color)
        .edgesIgnoringSafeArea(.top)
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

struct NavButtonStyle: ButtonStyle {
    let icon: String

    let isActive: Bool

    func makeBody(configuration: Self.Configuration) -> some View {
        HStack {
            VStack {
                SwiftUI.Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 15, height: 15)
                    .opacity(0.9)
            }

            configuration.label
                .lineLimit(1)

            Spacer()
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(isActive ? Color.gray.opacity(0.2) : Color.clear)
        .background(configuration.isPressed ? Color.gray.opacity(0.1) : Color.clear)
        .foregroundColor(Color.primary)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .padding(.horizontal, 10)
    }
}
