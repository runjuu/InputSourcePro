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
    static var settingsCardBackground: Color {
        Color(NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.darkAqua, .aqua]) {
            case .darkAqua?:
                return NSColor.white.withAlphaComponent(0.055)
            default:
                return NSColor.black.withAlphaComponent(0.035)
            }
        })
    }

    static var settingsCardBorder: Color {
        Color(NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.darkAqua, .aqua]) {
            case .darkAqua?:
                return NSColor.white.withAlphaComponent(0.085)
            default:
                return NSColor.black.withAlphaComponent(0.07)
            }
        })
    }

    static var settingsHairline: Color {
        if #available(macOS 26.0, *) {
            return Color(NSColor(name: nil) { appearance in
                switch appearance.bestMatch(from: [.darkAqua, .aqua]) {
                case .darkAqua?:
                    return NSColor.white.withAlphaComponent(0.08)
                default:
                    return NSColor.black.withAlphaComponent(0.07)
                }
            })
        } else {
            return NSColor.border2.color
        }
    }
}

struct SettingsRowDivider: View {
    var body: some View {
        if #available(macOS 26.0, *) {
            Rectangle()
                .fill(Color.settingsHairline)
                .frame(height: 1)
                .padding(.horizontal, 14)
        } else {
            Rectangle()
                .fill(NSColor.border2.color)
                .frame(height: 1)
        }
    }
}

struct SettingsToggleRow<Accessory: View>: View {
    let title: String
    @Binding var isOn: Bool
    var disabled: Bool = false
    var accessibilityLabelText: String? = nil
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        if #available(macOS 26.0, *) {
            HStack(spacing: 12) {
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 12)

                accessory()

                toggleControl
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        } else {
            HStack {
                toggleControl

                Text(title)

                Spacer()

                accessory()
            }
            .padding()
        }
    }

    @ViewBuilder
    private var toggleControl: some View {
        if let accessibilityLabelText {
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(disabled)
                .accessibilityLabel(accessibilityLabelText)
        } else {
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(disabled)
        }
    }
}

extension SettingsToggleRow where Accessory == EmptyView {
    init(
        title: String,
        isOn: Binding<Bool>,
        disabled: Bool = false,
        accessibilityLabelText: String? = nil
    ) {
        self.title = title
        self._isOn = isOn
        self.disabled = disabled
        self.accessibilityLabelText = accessibilityLabelText
        self.accessory = { EmptyView() }
    }
}

struct InputSourceIconView: View {
    let inputSource: InputSource
    var height: CGFloat = 16

    var body: some View {
        if #available(macOS 26.0, *),
           let label = inputSource.getSystemLabelName()
        {
            let width = round(height * 1.35)
            let radius = height * 0.32
            let fontSize = label.count > 1 ? height * 0.58 : height * 0.7

            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary)

                Text(label)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(.black)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: width, height: height)
        } else {
            SwiftUI.Image(nsImage: inputSource.icon ?? NSImage())
                .resizable()
                .scaledToFit()
                .frame(width: height, height: height)
        }
    }
}

func snappedSliderValue(_ value: Double, snapPoints: [Double], threshold: Double) -> Double {
    for target in snapPoints where abs(value - target) <= threshold {
        return target
    }
    return value
}

struct SliderTick: Identifiable {
    let id: String
    let label: String
    let fraction: CGFloat

    init(label: String, fraction: CGFloat) {
        self.id = "\(label)-\(fraction)"
        self.label = label
        self.fraction = fraction
    }
}

struct SliderTickLabels: View {
    let ticks: [SliderTick]
    let selectedFraction: CGFloat

    private var thumbInset: CGFloat {
        if #available(macOS 26.0, *) {
            return 18
        } else {
            return 10
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let usableWidth = max(0, geometry.size.width - thumbInset * 2)

            ZStack(alignment: .topLeading) {
                ForEach(ticks) { tick in
                    let isSelected = abs(tick.fraction - selectedFraction) < 0.02
                    let xCenter = thumbInset + usableWidth * tick.fraction

                    Text(tick.label)
                        .font(.caption)
                        .fontWeight(isSelected ? .medium : .regular)
                        .foregroundColor(isSelected ? .primary : .secondary)
                        .fixedSize()
                        .position(x: xCenter, y: geometry.size.height / 2)
                }
            }
        }
        .frame(height: 14)
    }
}
