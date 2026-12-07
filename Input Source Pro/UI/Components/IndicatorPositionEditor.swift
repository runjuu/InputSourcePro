import SwiftUI
import VisualEffects

struct IndicatorPositionEditor: View {
    @EnvironmentObject var preferencesVM: PreferencesVM
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 3)

    @State var hoveredAlignment: IndicatorPosition.Alignment? = nil

    let height: CGFloat = 230
    let windowPadding: CGFloat = 20

    var selectedAlignment: IndicatorPosition.Alignment {
        preferencesVM.preferences.indicatorPositionAlignment ?? .bottomRight
    }

    var position: IndicatorPosition {
        preferencesVM.preferences.indicatorPosition ?? .nearMouse
    }

    var alignmentHPadding: CGFloat {
        let offset = position == .windowCorner ? windowPadding : 0
        let minLength = position == .windowCorner ? height - offset * 2 : height
        let spacing = preferencesVM.calcSpacing(minLength: minLength)

        return spacing + offset
    }

    var alignmentVPadding: CGFloat {
        let offset = position == .windowCorner ? windowPadding : 0
        let minLength = position == .windowCorner ? height - offset * 2 : height
        let spacing = preferencesVM.calcSpacing(minLength: minLength)

        return spacing + offset
    }

    private var outerContainerCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return position == .windowCorner ? 16 : 10
        }
        return position == .windowCorner ? 9 : 6
    }

    private var concentricCornerRadius: CGFloat {
        let minLength = position == .windowCorner ? height - windowPadding * 2 : height
        let spacing = preferencesVM.calcSpacing(minLength: minLength)
        return max(4, outerContainerCornerRadius - spacing)
    }

    let items: [IndicatorPosition.Alignment] = [
        .topLeft, .topCenter, .topRight,
        .centerLeft, .center, .centerRight,
        .bottomLeft, .bottomCenter, .bottomRight,
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 0) {
            ForEach(items, id: \.self) { (alignment: IndicatorPosition.Alignment) in
                Button(action: {
                    let updateAlignment = {
                        preferencesVM.update {
                            $0.indicatorPositionAlignment = alignment
                        }
                    }
                    if reduceMotion {
                        updateAlignment()
                    } else {
                        withAnimation {
                            updateAlignment()
                        }
                    }
                }) {
                    IndicatorAlignmentItem(
                        alignment: alignment,
                        position: position,
                        isSelected: selectedAlignment == alignment,
                        content: {
                            let offset = offset(alignment: alignment)

                            alignment.indicator(cornerRadius: concentricCornerRadius)
                                .rotationEffect(alignment.rotate)
                                .offset(x: offset.x, y: offset.y)
                                .foregroundColor(Color.primary)
                        }
                    )
                    .frame(height: height / 3)
                }
                .buttonStyle(.plain)
                .help(alignment.name)
                .accessibilityLabel(alignment.name)
                .accessibilityAddTraits(selectedAlignment == alignment ? .isSelected : [])
                .accessibilityHidden(position == .nearMouse)
            }
            .opacity(position == .nearMouse ? 0 : 1)
            .allowsHitTesting(position != .nearMouse)
        }
        .background(
            IndicatorAlignmentView(
                alignment: position == .nearMouse ? .center : selectedAlignment
            ) {
                IndicatorView()
                    .fixedSize()
                    .padding(.horizontal, alignmentHPadding)
                    .padding(.vertical, alignmentVPadding)
            }
        )
        .background(
            windowIndicator()
        )
        .background(
            previewBackground
        )
    }

    @ViewBuilder
    private var previewBackground: some View {
        if #available(macOS 26.0, *) {
            FakeDesktopBackground()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            FakeDesktopBackground()
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    @ViewBuilder
    func windowIndicator() -> some View {
        if #available(macOS 26.0, *) {
            MockWindowView(dimTrafficLights: position == .windowCorner)
                .padding(windowPadding)
                .frame(height: height)
                .opacity(position == .windowCorner ? 1 : 0)
                .offset(x: 0, y: position == .windowCorner ? 0 : height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            MockWindowView(dimTrafficLights: position == .windowCorner)
                .padding(windowPadding)
                .frame(height: height)
                .opacity(position == .windowCorner ? 1 : 0)
                .offset(x: 0, y: position == .windowCorner ? 0 : height)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    func offset(alignment: IndicatorPosition.Alignment) -> (x: Double, y: Double) {
        switch alignment {
        case .center:
            return (0, 0)
        case .centerLeft:
            return (alignmentHPadding, 0)
        case .centerRight:
            return (-alignmentHPadding, 0)
        case .topLeft:
            return (alignmentHPadding, alignmentVPadding)
        case .topCenter:
            return (0, alignmentVPadding)
        case .topRight:
            return (-alignmentHPadding, alignmentVPadding)
        case .bottomLeft:
            return (alignmentHPadding, -alignmentVPadding)
        case .bottomCenter:
            return (0, -alignmentVPadding)
        case .bottomRight:
            return (-alignmentHPadding, -alignmentVPadding)
        }
    }
}

struct IndicatorAlignmentItem<Content: View>: View {
    let alignment: IndicatorPosition.Alignment

    let position: IndicatorPosition

    let isSelected: Bool

    let content: Content

    @State var isHovered: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(alignment: IndicatorPosition.Alignment, position: IndicatorPosition, isSelected: Bool, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.position = position
        self.isSelected = isSelected
        self.content = content()
    }

    var body: some View {
        IndicatorAlignmentView(alignment: alignment) {
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .opacity(isSelected ? 0 : 1)
        .opacity(isHovered ? 0.9 : 0.3)
        .animation(reduceMotion ? nil : .default, value: isSelected)
        .animation(reduceMotion ? nil : .default, value: isHovered)
        .onHover(perform: { isHovered = $0 })
    }
}

private extension IndicatorPosition.Alignment {
    var rotate: Angle {
        switch self {
        case .topLeft:
            return .degrees(-90)
        case .topRight:
            return .zero
        case .bottomLeft:
            return .degrees(180)
        case .bottomRight:
            return .degrees(90)
        case .center:
            return .degrees(45)
        case .centerLeft:
            return .zero
        case .centerRight:
            return .zero
        case .topCenter:
            return .zero
        case .bottomCenter:
            return .zero
        }
    }

    @ViewBuilder
    func indicator(cornerRadius: CGFloat) -> some View {
        switch self {
        case .center:
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .frame(width: 30, height: 30)
        case .topCenter, .bottomCenter:
            Capsule()
                .frame(width: 44, height: 9)
        case .centerLeft, .centerRight:
            Capsule()
                .frame(width: 9, height: 30)
        default:
            ConcentricCornerBadge(outerRadius: cornerRadius)
                .frame(width: 30, height: 30)
        }
    }
}

/// Top-right corner L-badge whose outer arc matches `outerRadius` so the four
/// corner alignment indicators stay concentric with their enclosing window or screen.
private struct ConcentricCornerBadge: Shape {
    var outerRadius: CGFloat
    let thickness: CGFloat = 8

    var animatableData: CGFloat {
        get { outerRadius }
        set { outerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(outerRadius, min(rect.width, rect.height) * 0.6)
        let innerR = max(2, r - thickness)
        let armCap = thickness / 2

        var path = Path()
        // Start at top-left inner end of horizontal arm
        path.move(to: CGPoint(x: rect.minX + armCap, y: rect.minY))
        // Top edge to top-right outer curve
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        // Right edge down to bottom-right cap
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - armCap))
        path.addArc(
            center: CGPoint(x: rect.maxX - armCap, y: rect.maxY - armCap),
            radius: armCap,
            startAngle: .degrees(0),
            endAngle: .degrees(180),
            clockwise: false
        )
        // Inner vertical edge up to inner curve
        path.addLine(to: CGPoint(x: rect.maxX - thickness, y: rect.minY + thickness + innerR))
        path.addArc(
            center: CGPoint(x: rect.maxX - thickness - innerR, y: rect.minY + thickness + innerR),
            radius: innerR,
            startAngle: .degrees(0),
            endAngle: .degrees(-90),
            clockwise: true
        )
        // Inner horizontal edge back to left cap
        path.addLine(to: CGPoint(x: rect.minX + armCap, y: rect.minY + thickness))
        path.addArc(
            center: CGPoint(x: rect.minX + armCap, y: rect.minY + armCap),
            radius: armCap,
            startAngle: .degrees(90),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
