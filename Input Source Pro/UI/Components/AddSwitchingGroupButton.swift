import SwiftUI

struct AddSwitchingGroupButton: View {
    @State private var isActive = false

    let onSelect: ([InputSource]) -> Void

    var body: some View {
        Button("Add Switch Group".i18n(), systemImage: "plus.circle") {
            isActive = true
        }
        .popover(isPresented: $isActive, arrowEdge: .top) {
            SwitchGroupEditorPopover(
                title: "Add Switch Group".i18n(),
                confirmTitle: "Add".i18n(),
                initialSelections: [],
                onConfirm: { selected in
                    onSelect(selected)
                    isActive = false
                },
                onCancel: {
                    isActive = false
                }
            )
        }
    }
}

struct SwitchGroupEditorPopover: View {
    let title: String
    let confirmTitle: String
    let initialSelections: Set<String>
    let onConfirm: ([InputSource]) -> Void
    let onCancel: () -> Void

    @State private var selections: Set<String>

    init(
        title: String,
        confirmTitle: String,
        initialSelections: Set<String>,
        onConfirm: @escaping ([InputSource]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.confirmTitle = confirmTitle
        self.initialSelections = initialSelections
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        self._selections = State(initialValue: initialSelections)
    }

    var body: some View {
        let sources = InputSource.sources

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)

                Text("Select at least two input sources.".i18n())
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if sources.count > 8 {
                ScrollView {
                    checkboxList(for: sources)
                }
                .scrollBounceBehaviorBasedOnSize()
                .frame(height: 220)
            } else {
                checkboxList(for: sources)
            }

            Divider()

            HStack(spacing: 8) {
                Text(String(format: "%@ Selected".i18n(), "\(selections.count)"))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)

                Spacer(minLength: 8)

                Button("Cancel".i18n()) {
                    onCancel()
                }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)

                Button(confirmTitle) {
                    onConfirm(sources.filter { selections.contains($0.persistentIdentifier) })
                }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(selections.count < 2 || selections == initialSelections)
            }
        }
        .padding(14)
        .frame(minWidth: 240, maxWidth: 300, alignment: .leading)
    }

    @ViewBuilder
    private func checkboxList(for sources: [InputSource]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sources, id: \.persistentIdentifier) { inputSource in
                Toggle(
                    isOn: Binding(
                        get: { selections.contains(inputSource.persistentIdentifier) },
                        set: { isOn in
                            if isOn {
                                selections.insert(inputSource.persistentIdentifier)
                            } else {
                                selections.remove(inputSource.persistentIdentifier)
                            }
                        }
                    )
                ) {
                    HStack(spacing: 6) {
                        InputSourceIconView(inputSource: inputSource, height: 16)
                        Text(inputSource.name)
                            .lineLimit(1)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }
}
