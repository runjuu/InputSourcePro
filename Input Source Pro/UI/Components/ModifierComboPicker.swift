import AppKit
import SwiftUI

struct ModifierComboPicker: View {
    @Binding var selection: ModifierCombo?

    @State private var isPresented = false

    private let columns: [GridItem] = [
        GridItem(.flexible(), alignment: .leading),
        GridItem(.flexible(), alignment: .leading),
    ]

    private func modifierGroup(for key: SingleModifierKey) -> Int {
        switch key {
        case .leftShift, .rightShift:
            return 0
        case .leftControl, .rightControl:
            return 1
        case .leftOption, .rightOption:
            return 2
        case .leftCommand, .rightCommand:
            return 3
        }
    }

    private func counterpart(for key: SingleModifierKey) -> SingleModifierKey {
        switch key {
        case .leftShift:
            return .rightShift
        case .rightShift:
            return .leftShift
        case .leftControl:
            return .rightControl
        case .rightControl:
            return .leftControl
        case .leftOption:
            return .rightOption
        case .rightOption:
            return .leftOption
        case .leftCommand:
            return .rightCommand
        case .rightCommand:
            return .leftCommand
        }
    }

    private func normalizedKeys(_ keys: Set<SingleModifierKey>) -> Set<SingleModifierKey> {
        var normalized: Set<SingleModifierKey> = []

        for key in keys.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let group = modifierGroup(for: key)
            if !normalized.contains(where: { modifierGroup(for: $0) == group }) {
                normalized.insert(key)
            }
        }

        return normalized
    }

    private var selectedKeys: Set<SingleModifierKey> {
        normalizedKeys(selection?.keys ?? [])
    }

    private func isDisabled(_ key: SingleModifierKey) -> Bool {
        !selectedKeys.contains(key) && selectedKeys.contains(counterpart(for: key))
    }

    private func binding(for item: SingleModifierKey) -> Binding<Bool> {
        Binding(
            get: { selectedKeys.contains(item) },
            set: { isOn in
                var next = selectedKeys
                if isOn {
                    next.remove(counterpart(for: item))
                    next.insert(item)
                } else {
                    next.remove(item)
                }
                let normalized = normalizedKeys(next)
                selection = normalized.isEmpty ? nil : ModifierCombo(keys: normalized)
            }
        )
    }

    private var selectionLabel: String {
        selection?.symbolDisplayName ?? "None".i18n()
    }

    var body: some View {
        PopUpPopoverTriggerButton(
            title: selectionLabel,
            toolTip: selection?.displayName
        ) {
            isPresented.toggle()
        }
        .frame(maxWidth: .infinity)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose modifier combination".i18n())
                    .font(.headline)

                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(SingleModifierKey.allCases, id: \.self) { item in
                        Toggle(item.shortName, isOn: binding(for: item))
                            .toggleStyle(.checkbox)
                            .disabled(isDisabled(item))
                            .help(item.name)
                    }
                }

                Divider()

                HStack {
                    Spacer()

                    Button("Clear Shortcut".i18n()) {
                        selection = nil
                    }
                    .controlSize(.small)
                    .disabled(selection == nil)
                }
            }
            .padding(14)
            .frame(minWidth: 210, alignment: .leading)
        }
    }
}

private struct PopUpPopoverTriggerButton: NSViewRepresentable {
    let title: String
    let toolTip: String?
    let onTrigger: () -> Void

    func makeNSView(context: Context) -> PopoverTriggerPopUpButton {
        let button = PopoverTriggerPopUpButton(frame: .zero, pullsDown: false)
        button.addItem(withTitle: title)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.lineBreakMode = .byTruncatingTail
        button.isEnabled = context.environment.isEnabled
        button.toolTip = toolTip
        button.onTrigger = onTrigger
        return button
    }

    func updateNSView(_ button: PopoverTriggerPopUpButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
        button.toolTip = toolTip
        button.onTrigger = onTrigger

        if button.itemTitle(at: 0) != title {
            button.item(at: 0)?.title = title
            button.selectItem(at: 0)
        }
    }
}

private final class PopoverTriggerPopUpButton: NSPopUpButton {
    var onTrigger: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onTrigger?()
    }

    override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        onTrigger?()
    }
}
