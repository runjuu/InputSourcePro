import SwiftUI

@MainActor
class NavigationVM: ObservableObject {
    enum Nav: String, CaseIterable, Identifiable {
        var id: String { rawValue }

        case general = "General"

        case appRules = "App Rules"
        case browserRules = "Browser Rules"
        case terminalRules = "Terminal Rules"

        case position = "Position"
        case appearance = "Appearance"

        case inputSourcesColorScheme = "Input Sources Color Scheme"
        case keyboardShortcut = "Hot Keys"

        case troubleshooting = "Troubleshooting"
        case about = "About"

        static var grouped: [(id: String, title: String, nav: [Nav])] {
            [
                ("general", "", [.general, .keyboardShortcut]),
                ("rule", "Rules", [.appRules, .browserRules, .terminalRules]),
                ("theme", "Indicator", [.position, .appearance]),
                ("others", "Others", [.troubleshooting, .about]),
            ]
        }
    }

    @Published var selection: Nav = .general
    @Published var scrollToSettingsSyncRequestID: UUID?

    func openSettingsSync() {
        selection = .general
        scrollToSettingsSyncRequestID = UUID()
    }
}
