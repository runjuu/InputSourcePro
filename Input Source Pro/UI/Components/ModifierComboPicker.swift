import AppKit
import SwiftUI

struct ModifierComboDraft {
    private(set) var keys: Set<SingleModifierKey> = []

    init(_ selection: ModifierCombo? = nil) {
        for key in selection?.orderedKeys ?? [] {
            set(key, isOn: true)
        }
    }

    var combo: ModifierCombo? {
        keys.isEmpty ? nil : ModifierCombo(keys: keys)
    }

    func isDisabled(_ key: SingleModifierKey) -> Bool {
        !keys.contains(key) && keys.contains { $0.modifierFlag == key.modifierFlag }
    }

    mutating func set(_ key: SingleModifierKey, isOn: Bool) {
        if isOn {
            guard !isDisabled(key) else { return }
            keys.insert(key)
        } else {
            keys.remove(key)
        }
    }
}

struct ModifierComboPicker: View {
    @Binding var selection: ModifierCombo?

    @State private var isPresented = false
    @State private var draft = ModifierComboDraft()

    private let columns: [GridItem] = [
        GridItem(.flexible(), alignment: .leading),
        GridItem(.flexible(), alignment: .leading),
    ]

    private func binding(for item: SingleModifierKey) -> Binding<Bool> {
        Binding(
            get: { draft.keys.contains(item) },
            set: { draft.set(item, isOn: $0) }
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
            draft = ModifierComboDraft(selection)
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
                            .disabled(draft.isDisabled(item))
                            .help(item.name)
                    }
                }

                Divider()

                HStack {
                    Button("Clear Shortcut".i18n()) {
                        draft = ModifierComboDraft()
                    }
                    .disabled(draft.keys.isEmpty)

                    Spacer()

                    Button("Cancel".i18n()) {
                        isPresented = false
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Save".i18n()) {
                        selection = draft.combo
                        isPresented = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.combo == selection)
                }
                .controlSize(.small)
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
        let cell = PopoverTriggerCell(textCell: title, pullsDown: false)
        cell.setAccessibilityLabel("Choose modifier combination".i18n())
        button.cell = cell
        button.addItem(withTitle: title)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.lineBreakMode = .byTruncatingTail
        updateNSView(button, context: context)
        return button
    }

    func updateNSView(_ button: PopoverTriggerPopUpButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
        button.toolTip = toolTip
        button.cell?.setAccessibilityValue(toolTip ?? title)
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
        performClick(nil)
    }

    override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        onTrigger?()
    }
}

private final class PopoverTriggerCell: NSPopUpButtonCell {
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let button = controlView as? PopoverTriggerPopUpButton else { return false }
        button.performClick(nil)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        accessibilityPerformPress()
    }
}
