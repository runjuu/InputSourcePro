import SwiftUI

struct ColorBlocks: View {
    typealias Scheme = (a: Color, b: Color)

    let onSelectColor: (Scheme) -> Void

    let colors: [Scheme] = [
        (.init(hex: "#FFF"), .init(hex: "#000")),
        (.init(hex: "#FFF"), .init(hex: "#ef233c")),
        (.init(hex: "#FFF"), .init(hex: "#f77f00")),
        (.init(hex: "#000"), .init(hex: "#F6CB56")),
        (.init(hex: "#FFF"), .init(hex: "#2c6e49")),
        (.init(hex: "#FFF"), .init(hex: "#0c7489")),
        (.init(hex: "#FFF"), .init(hex: "#023e8a")),
        (.init(hex: "#FFF"), .init(hex: "#7209b7")),
    ]

    var body: some View {
        HStack {
            ForEach(Array(zip(colors.indices, colors)), id: \.0) { _, scheme in
                Spacer()
                ColorBlock(colorA: scheme.a, colorB: scheme.b)
                    .onTapGesture {
                        onSelectColor(scheme)
                    }
                Spacer()
            }
        }
    }
}

struct ColorBlock: View {
    let colorA: Color
    let colorB: Color

    var body: some View {
        if #available(macOS 26.0, *) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(colorB)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                )
                .overlay(
                    SwiftUI.Image(systemName: "textformat")
                        .foregroundColor(colorA)
                        .font(.system(size: 12, weight: .semibold))
                )
                .frame(width: 30, height: 22)
        } else {
            RoundedRectangle(cornerRadius: 4)
                .fill(colorB)
                .overlay(
                    SwiftUI.Image(systemName: "textformat")
                        .foregroundColor(colorA)
                        .font(.system(size: 12, weight: .semibold))
                )
                .frame(width: 28, height: 20)
        }
    }
}

private struct ColorPreset: Identifiable {
    let id: String
    let name: String
    let color: Color
    let foreground: Color
}

private let systemColorPresets: [ColorPreset] = [
    ColorPreset(id: "blue", name: "Blue", color: Color(hex: "#007AFF"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "purple", name: "Purple", color: Color(hex: "#AF52DE"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "pink", name: "Pink", color: Color(hex: "#FF2D55"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "red", name: "Red", color: Color(hex: "#FF3B30"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "orange", name: "Orange", color: Color(hex: "#FF9500"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "yellow", name: "Yellow", color: Color(hex: "#FFCC00"), foreground: .black.opacity(0.78)),
    ColorPreset(id: "green", name: "Green", color: Color(hex: "#34C759"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "graphite", name: "Graphite", color: Color(hex: "#8E8E93"), foreground: .white.opacity(0.88)),
    ColorPreset(id: "black", name: "Black", color: Color(hex: "#1C1C1E"), foreground: .white.opacity(0.88)),
]

private func colorsApproximatelyEqual(_ lhs: Color, _ rhs: Color) -> Bool {
    guard let a = NSColor(lhs).usingColorSpace(.sRGB),
          let b = NSColor(rhs).usingColorSpace(.sRGB)
    else { return false }

    return abs(a.redComponent - b.redComponent) < 0.03
        && abs(a.greenComponent - b.greenComponent) < 0.03
        && abs(a.blueComponent - b.blueComponent) < 0.03
        && abs(a.alphaComponent - b.alphaComponent) < 0.05
}

struct SystemColorSchemeRow: View {
    enum Selection: Equatable {
        case `default`, preset(String), custom
    }

    @Binding var background: Color
    @Binding var foreground: Color
    let defaultBackground: Color
    let defaultForeground: Color
    let onSelect: (_ background: Color, _ foreground: Color) -> Void
    let onSwap: () -> Void
    var isDefaultOverride: Bool? = nil
    var onSelectDefault: (() -> Void)? = nil

    @State private var showCustomPicker = false

    var selection: Selection {
        if isDefaultOverride ?? (colorsApproximatelyEqual(background, defaultBackground)
            && colorsApproximatelyEqual(foreground, defaultForeground)) {
            return .default
        }
        if let preset = systemColorPresets.first(where: {
            colorsApproximatelyEqual(background, $0.color)
                && colorsApproximatelyEqual(foreground, $0.foreground)
        }) {
            return .preset(preset.id)
        }
        return .custom
    }

    var body: some View {
        let selected = selection
        HStack(alignment: .top, spacing: 12) {
            Text("Colors".i18n())
                .padding(.top, 2)

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                defaultSwatchButton(isSelected: selected == .default)

                ForEach(systemColorPresets) { preset in
                    presetSwatchButton(preset, isSelected: selected == .preset(preset.id))
                }

                multicolorSwatchButton(isSelected: selected == .custom)
            }
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func selectedCaption(_ text: String, isSelected: Bool) -> some View {
        if isSelected {
            Text(text)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize()
                .offset(y: 28)
                .allowsHitTesting(false)
        }
    }

    private func defaultSwatchButton(isSelected: Bool) -> some View {
        Button(action: {
            NSColorPanel.shared.close()
            if let onSelectDefault {
                onSelectDefault()
            } else {
                onSelect(defaultBackground, defaultForeground)
            }
        }) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.65), Color.gray.opacity(0.25)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    Circle()
                        .stroke(Color.primary.opacity(0.22), lineWidth: 0.75)
                )
                .frame(width: 20, height: 20)
                .padding(2)
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .help("Default".i18n())
        .accessibilityLabel("Default".i18n())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .top) {
            selectedCaption("Default".i18n(), isSelected: isSelected)
        }
    }

    private func presetSwatchButton(_ preset: ColorPreset, isSelected: Bool) -> some View {
        Button(action: {
            NSColorPanel.shared.close()
            onSelect(preset.color, preset.foreground)
        }) {
            Circle()
                .fill(preset.color)
                .overlay(
                    Circle()
                        .stroke(Color.primary.opacity(0.16), lineWidth: 0.5)
                )
                .frame(width: 20, height: 20)
                .padding(2)
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .help(preset.name.i18n())
        .accessibilityLabel(preset.name.i18n())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .top) {
            selectedCaption(preset.name.i18n(), isSelected: isSelected)
        }
    }

    private func multicolorSwatchButton(isSelected: Bool) -> some View {
        Button(action: { showCustomPicker.toggle() }) {
            Circle()
                .fill(
                    AngularGradient(
                        colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                        center: .center
                    )
                )
                .overlay(
                    Circle()
                        .stroke(Color.primary.opacity(0.16), lineWidth: 0.5)
                )
                .frame(width: 20, height: 20)
                .padding(2)
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .help("Custom".i18n())
        .accessibilityLabel("Custom".i18n())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            selectedCaption("Custom".i18n(), isSelected: isSelected)
        }
        .popover(isPresented: $showCustomPicker, arrowEdge: .bottom) {
            SystemColorSchemeCustomPickerContent(background: $background, foreground: $foreground, onSwap: onSwap)
        }
    }
}

struct SystemColorSchemeCustomPickerContent: View {
    @Binding var background: Color
    @Binding var foreground: Color
    let onSwap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom".i18n())
                .font(.headline)

            HStack {
                Text("Background".i18n())
                Spacer()
                ColorPicker("", selection: $background)
                    .labelsHidden()
                    .accessibilityLabel("Background".i18n())
            }

            HStack {
                Text("Color".i18n())
                Spacer()
                ColorPicker("", selection: $foreground)
                    .labelsHidden()
                    .accessibilityLabel("Color".i18n())
            }

            Button("Swap Colors".i18n()) {
                NSColorPanel.shared.close()
                onSwap()
            }
            .frame(maxWidth: .infinity)
        }
        .padding(14)
        .frame(width: 180)
        .onDisappear {
            NSColorPanel.shared.close()
        }
    }
}
