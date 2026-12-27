import SwiftUI
import VisualEffects

struct MockWindowView: View {
    var dimTrafficLights: Bool = false

    var body: some View {
        if #available(macOS 26.0, *) {
            windowBody(cornerRadius: 16, modernStyle: true)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 4)
        } else {
            windowBody(cornerRadius: 9, modernStyle: false)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .shadow(color: Color.black.opacity(0.2), radius: 5, x: 3, y: 3)
        }
    }

    private func windowBody(cornerRadius: CGFloat, modernStyle: Bool) -> some View {
        ZStack {
            VisualEffectBlur(
                material: .windowBackground,
                blendingMode: .withinWindow,
                state: .active
            )

            VStack {
                HStack(spacing: modernStyle ? 6 : 8) {
                    trafficLight(Color(NSColor.close), modernStyle: modernStyle)
                    trafficLight(Color(NSColor.minimise), modernStyle: modernStyle)
                    trafficLight(Color(NSColor.maximise), modernStyle: modernStyle)
                    Spacer()
                }
                .opacity(dimTrafficLights ? 0.22 : (modernStyle ? 0.88 : 1.0))
                .animation(.easeInOut(duration: 0.2), value: dimTrafficLights)

                Spacer()
            }
            .padding(modernStyle ? 11 : 10)
        }
    }

    @ViewBuilder
    private func trafficLight(_ color: Color, modernStyle: Bool) -> some View {
        if modernStyle {
            Circle()
                .fill(color)
                .overlay(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.35), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    Circle()
                        .stroke(Color.black.opacity(0.14), lineWidth: 0.5)
                )
                .frame(width: 9, height: 9)
        } else {
            Circle()
                .frame(width: 10, height: 10)
                .foregroundColor(color)
        }
    }
}
