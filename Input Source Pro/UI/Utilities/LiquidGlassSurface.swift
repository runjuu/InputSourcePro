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
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(disabled)
            .accessibilityLabel(accessibilityLabelText ?? title)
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
            let fontWidth: Font.Width = label.count >= 3
                ? .compressed
                : (label.count > 1 ? .condensed : .standard)

            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary)

                Text(label)
                    .font(.system(size: fontSize, weight: .semibold))
                    .fontWidth(fontWidth)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 1.5)
                    .scaleEffect(x: label.condensedHorizontalScale, y: 1.0)
                    .foregroundColor(.black)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: width, height: height)
        } else if #available(macOS 26.0, *),
                  let cutoutGlyph = inputSource.extractedBadgeGlyph
        {
            let width = round(height * 1.35)
            let radius = height * 0.32

            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary)

                SwiftUI.Image(nsImage: cutoutGlyph)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundColor(.black)
                    .frame(maxWidth: width * 0.68, maxHeight: height * 0.68)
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

struct SliderTickPoint: Identifiable {
    let id: Double
    let value: Double
    let label: String

    init(value: Double, label: String) {
        self.id = value
        self.value = value
        self.label = label
    }
}

struct TickedSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let ticks: [SliderTickPoint]
    var accessibilityLabelText: String? = nil

    @State private var isEditing = false
    @State private var lastSnappedTick: Double? = nil

    private func matchedTick(for currentValue: Double) -> Double? {
        ticks.first(where: { abs($0.value - currentValue) < 0.001 })?.value
    }

    private func handleEditingChanged(_ editing: Bool) {
        isEditing = editing
        lastSnappedTick = editing ? matchedTick(for: value) : nil
    }

    private func handleValueChange(_ newValue: Double) {
        guard isEditing else { return }
        let matched = matchedTick(for: newValue)
        if matched != lastSnappedTick {
            if matched != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            }
            lastSnappedTick = matched
        }
    }

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                VStack(spacing: 2) {
                    Slider(
                        value: $value,
                        in: range,
                        label: { EmptyView() },
                        ticks: {
                            SliderTickContentForEach(ticks.map(\.value), id: \.self) { tickValue in
                                SwiftUI.SliderTick(tickValue)
                            }
                        },
                        onEditingChanged: handleEditingChanged
                    )
                    .labelsHidden()
                    .accessibilityLabel(accessibilityLabelText ?? "")

                    SliderTickLabels(
                        ticks: ticks.map {
                            LegacySliderTick(
                                label: $0.label,
                                fraction: CGFloat(($0.value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound))
                            )
                        },
                        selectedFraction: CGFloat((value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound))
                    )
                }
            } else {
                VStack(spacing: 4) {
                    Slider(value: $value, in: range, onEditingChanged: handleEditingChanged)
                        .accessibilityLabel(accessibilityLabelText ?? "")

                    SliderTickLabels(
                        ticks: ticks.map {
                            LegacySliderTick(
                                label: $0.label,
                                fraction: CGFloat(($0.value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound))
                            )
                        },
                        selectedFraction: CGFloat((value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound))
                    )
                }
            }
        }
        .onChange(of: value) { newValue in
            handleValueChange(newValue)
        }
    }
}

struct EditableSliderValueBadge: View {
    let value: Double
    let range: ClosedRange<Double>
    let unit: String
    var decimalPlaces: Int = 0
    var minWidth: CGFloat = 54
    let onCommit: (Double) -> Void

    @State private var isEditing = false
    @State private var isHovered = false
    @State private var isCursorPushed = false
    @State private var draftText = ""
    @FocusState private var isFocused: Bool

    private var formattedValue: String {
        let safeValue = value.isFinite ? value : range.lowerBound
        if decimalPlaces <= 0 {
            return "\(Int(safeValue.rounded()))"
        }
        let clamped = min(max(safeValue, range.lowerBound), range.upperBound)
        let scale = pow(10.0, Double(decimalPlaces))
        let rounded = (clamped * scale).rounded() / scale
        return String(format: "%.\(decimalPlaces)f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    }

    var body: some View {
        Group {
            if isEditing {
                HStack(spacing: 1) {
                    TextField("", text: $draftText)
                        .textFieldStyle(.plain)
                        .font(.callout.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .focused($isFocused)
                        .onSubmit(commitEdit)
                        .onExitCommand { isEditing = false }
                        .onChange(of: isFocused) { focused in
                            if !focused, isEditing {
                                commitEdit()
                            }
                        }

                    Text(unit)
                        .font(.callout.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 6)
                .frame(minWidth: minWidth)
                .frame(height: 25)
                .background(Color.primary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.7), lineWidth: 1.5)
                )
            } else {
                Button(action: beginEdit) {
                    Text("\(formattedValue)\(unit)")
                        .font(.callout.monospacedDigit())
                        .foregroundColor(.primary)
                        .padding(.horizontal, 8)
                        .frame(minWidth: minWidth)
                        .frame(height: 25)
                        .background(Color.primary.opacity(isHovered ? 0.11 : 0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.primary.opacity(isHovered ? 0.18 : 0), lineWidth: 1)
                        )
                        .noAnimation()
                }
                .buttonStyle(.plain)
                .onHover { hovered in
                    isHovered = hovered
                    updateCursor(pushed: hovered)
                }
                .help("Click to edit value".i18n())
                .accessibilityHint("Click to edit value".i18n())
            }
        }
        .frame(width: max(minWidth, 58))
        .onDisappear {
            updateCursor(pushed: false)
        }
    }

    private func updateCursor(pushed: Bool) {
        guard pushed != isCursorPushed else { return }
        if pushed {
            NSCursor.iBeam.push()
        } else {
            NSCursor.pop()
        }
        isCursorPushed = pushed
    }

    private func beginEdit() {
        updateCursor(pushed: false)
        isHovered = false
        draftText = formattedValue
        isEditing = true
        DispatchQueue.main.async {
            isFocused = true
        }
    }

    private func commitEdit() {
        defer { isEditing = false }
        let cleaned = draftText
            .replacingOccurrences(of: unit, with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = .current

        let parsed = formatter.number(from: cleaned)?.doubleValue ?? Double(cleaned)
        guard let parsed, parsed.isFinite else { return }
        let clamped = min(max(parsed, range.lowerBound), range.upperBound)
        onCommit(clamped)
    }
}

struct LegacySliderTick: Identifiable {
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
    let ticks: [LegacySliderTick]
    let selectedFraction: CGFloat

    private var thumbInset: CGFloat {
        10
    }

    var body: some View {
        GeometryReader { geometry in
            let usableWidth = max(0, geometry.size.width - thumbInset * 2)

            ZStack(alignment: .leading) {
                ForEach(ticks) { tick in
                    let isSelected = abs(tick.fraction - selectedFraction) < 0.02
                    let xCenter = thumbInset + usableWidth * tick.fraction

                    if tick.fraction <= 0.01 {
                        Text(tick.label)
                            .font(.caption)
                            .fontWeight(isSelected ? .medium : .regular)
                            .foregroundColor(isSelected ? .primary : .secondary)
                            .fixedSize()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if tick.fraction >= 0.99 {
                        Text(tick.label)
                            .font(.caption)
                            .fontWeight(isSelected ? .medium : .regular)
                            .foregroundColor(isSelected ? .primary : .secondary)
                            .fixedSize()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    } else {
                        Text(tick.label)
                            .font(.caption)
                            .fontWeight(isSelected ? .medium : .regular)
                            .foregroundColor(isSelected ? .primary : .secondary)
                            .fixedSize()
                            .position(x: xCenter, y: geometry.size.height / 2)
                    }
                }
            }
        }
        .frame(height: 14)
    }
}

struct LiquidGlassSegmentedOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String

    var id: Value { value }
}

struct LiquidGlassSegmentedPicker<Value: Hashable>: View {
    let options: [LiquidGlassSegmentedOption<Value>]
    @Binding var selection: Value
    var accessibilityLabel: String? = nil

    @Namespace private var thumbNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var hoveredValue: Value? = nil

    private func select(_ value: Value) {
        guard selection != value else { return }
        if reduceMotion {
            selection = value
        } else {
            withAnimation(.snappy(duration: 0.24, extraBounce: 0.04)) {
                selection = value
            }
        }
    }

    private func moveSelection(by delta: Int) {
        guard !options.isEmpty else { return }
        let currentIndex = options.firstIndex(where: { $0.value == selection }) ?? 0
        let nextIndex = min(max(currentIndex + delta, 0), options.count - 1)
        select(options[nextIndex].value)
    }

    @available(macOS 26.0, *)
    @ViewBuilder
    private func segmentView(for option: LiquidGlassSegmentedOption<Value>) -> some View {
        let isSelected = selection == option.value
        let isHovered = hoveredValue == option.value

        Text(option.title)
            .font(.subheadline.weight(isSelected ? .medium : .regular))
            .foregroundStyle(isSelected ? Color.primary : (isHovered ? Color.primary.opacity(0.85) : Color.secondary))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .padding(.horizontal, 10)
            .contentShape(Capsule())
            .background {
                segmentBackground(isSelected: isSelected, isHovered: isHovered)
            }
            .onHover { isHovering in
                if isHovering {
                    hoveredValue = option.value
                } else if hoveredValue == option.value {
                    hoveredValue = nil
                }
            }
            .onTapGesture {
                select(option.value)
            }
    }

    @available(macOS 26.0, *)
    @ViewBuilder
    private func segmentBackground(isSelected: Bool, isHovered: Bool) -> some View {
        if isSelected {
            Capsule()
                .fill(Color.primary.opacity(0.08))
                .glassEffect(.regular, in: Capsule())
                .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
        } else if isHovered {
            Capsule()
                .fill(Color.primary.opacity(0.06))
        }
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            HStack(spacing: 2) {
                ForEach(options) { option in
                    segmentView(for: option)
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.055), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.settingsCardBorder, lineWidth: 0.5)
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredValue)
            .contentShape(.focusEffect, Capsule())
            .focusable(interactions: .activate)
            .onKeyPress(.leftArrow) {
                moveSelection(by: layoutDirection == .rightToLeft ? 1 : -1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                moveSelection(by: layoutDirection == .rightToLeft ? -1 : 1)
                return .handled
            }
            .onKeyPress(.home) {
                if let first = options.first {
                    select(first.value)
                }
                return .handled
            }
            .onKeyPress(.end) {
                if let last = options.last {
                    select(last.value)
                }
                return .handled
            }
            .accessibilityRepresentation {
                Picker(
                    accessibilityLabel ?? "",
                    selection: Binding(get: { selection }, set: { select($0) })
                ) {
                    ForEach(options) { option in
                        Text(option.title).tag(option.value)
                    }
                }
                .pickerStyle(.segmented)
            }
            .frame(maxWidth: .infinity)
        } else {
            Picker(accessibilityLabel ?? "", selection: $selection) {
                ForEach(options) { option in
                    Text(option.title).tag(option.value)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .flexibleButtonSizing()
            .frame(maxWidth: .infinity)
        }
    }
}
