import SwiftUI

extension View {
    @ViewBuilder
    func settingsScrollBackground() -> some View {
        if #available(macOS 26.0, *) {
            self
        } else {
            background(NSColor.background1.color)
        }
    }

    @ViewBuilder
    func settingsModalBackground() -> some View {
        if #available(macOS 26.0, *) {
            self
        } else {
            background(NSColor.background.color)
        }
    }
}

extension Color {
    static var settingsHairline: Color {
        if #available(macOS 26.0, *) {
            return Color(nsColor: .separatorColor).opacity(0.6)
        } else {
            return NSColor.border2.color
        }
    }
}
