import SwiftUI

struct AddSwitchingGroupButton: View {
    @State var isActive = false
    @State var selections = Set<String>()

    let onSelect: ([InputSource]) -> Void

    var body: some View {
        Button("Add Switch Group".i18n(), systemImage: "plus.circle") {
            isActive = true
        }
        .sheet(isPresented: $isActive, content: {
            VStack(alignment: .leading) {
                Text("Select Input Sources".i18n())
                    .font(.title)
                    .padding(.bottom, 4)

                Text("Add a switch group to allow switching between multiple input sources using the same hotkey. Select at least two input sources.".i18n())
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .frame(width: 500)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(InputSource.sources, id: \.persistentIdentifier) { inputSource in
                        Toggle(isOn: Binding(
                            get: { selections.contains(inputSource.persistentIdentifier) },
                            set: { isSelected in
                                if isSelected {
                                    selections.insert(inputSource.persistentIdentifier)
                                } else {
                                    selections.remove(inputSource.persistentIdentifier)
                                }
                            }
                        )) {
                            HStack(spacing: 8) {
                                InputSourceIconView(inputSource: inputSource, height: 14)
                                Text(inputSource.name)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .padding(.vertical)

                HStack {
                    Spacer()

                    Button("Cancel".i18n()) { hide() }
                        .keyboardShortcut(.cancelAction)
                    Button("Add".i18n()) { add() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(selections.count < 2)
                }
            }
            .padding()
        })
    }

    func add() {
        onSelect(InputSource.sources.filter { selections.contains($0.persistentIdentifier) })
        hide()
    }

    func hide() {
        isActive = false
        selections.removeAll()
    }
}

struct MultipleSelectionRow: View {
    var title: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(self.title)
                if self.isSelected {
                    Spacer()
                    Image(systemName: "checkmark")
                }
            }
        }
    }
}
