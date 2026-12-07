import SwiftUI

struct ItemSection<Content: View>: View {
    let content: Content

    init(@ViewBuilder _ content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack {
            Spacer()
            VStack {
                Spacer()
                content
                Spacer()
            }
            Spacer()
        }
        .itemSectionStyle()
    }
}

struct FakeDesktopBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            SwiftUI.Image(colorScheme == .dark ? "FakeDesktopDark" : "FakeDesktopLight")
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .allowsHitTesting(false)
    }
}

struct ItemSectionStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .background(
                    FakeDesktopBackground()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.settingsCardBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                )
        } else {
            content
                .background(
                    FakeDesktopBackground()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(NSColor.border2.color, lineWidth: 1)
                        .allowsHitTesting(false)
                )
        }
    }
}

extension View {
    func itemSectionStyle() -> some View {
        modifier(ItemSectionStyle())
    }
}
