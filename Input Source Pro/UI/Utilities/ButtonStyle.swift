import SwiftUI

struct GhostButton<Icon: View>: ButtonStyle {
    @State var isHover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let icon: Icon

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            icon

            if isHover {
                configuration.label
                    .scaleEffect(0.9)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .opacity(isHover ? 1 : 0.6)
        .background(Color.gray.opacity(configuration.isPressed ? 0.6 : isHover ? 0.3 : 0))
        .clipShape(Capsule())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
        .onHover { hover in
            if reduceMotion {
                isHover = hover
            } else {
                withAnimation {
                    isHover = hover
                }
            }
        }
    }
}

struct SectionButtonStyle: ButtonStyle {
    func makeBody(configuration: Self.Configuration) -> some View {
        if #available(macOS 26.0, *) {
            configuration.label
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(configuration.isPressed ? Color.gray.opacity(0.08) : Color.clear)
                .foregroundColor(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        } else {
            configuration.label
                .padding()
                .frame(maxWidth: .infinity)
                .background(configuration.isPressed ? Color.gray.opacity(0.05) : Color.clear)
                .foregroundColor(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
    }
}
