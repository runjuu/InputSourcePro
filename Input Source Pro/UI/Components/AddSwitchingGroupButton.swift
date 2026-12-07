import SwiftUI

struct AddSwitchingGroupButton: View {
    @State private var isActive = false
    @State private var selections = Set<String>()

    let onSelect: ([InputSource]) -> Void

    var body: some View {
        Button("Add Switch Group".i18n(), systemImage: "plus.circle") {
            isActive = true
        }
        .sheet(isPresented: $isActive) {
            let sources = InputSource.sources
            let listHeight = min(CGFloat(max(sources.count, 1)) * 38, 260)

            VStack(alignment: .leading, spacing: 18) {
                header

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(sources.enumerated()), id: \.element.persistentIdentifier) { index, inputSource in
                            let isSelected = selections.contains(inputSource.persistentIdentifier)

                            SwitchGroupInputSourceRow(
                                inputSource: inputSource,
                                isSelected: isSelected
                            ) {
                                toggleSelection(for: inputSource)
                            }

                            if index < sources.count - 1 {
                                SettingsRowDivider()
                            }
                        }
                    }
                }
                .scrollBounceBehaviorBasedOnSize()
                .frame(height: listHeight)
                .background(Color.settingsCardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.settingsCardBorder, lineWidth: 1)
                )

                footer
            }
            .padding(24)
            .frame(width: 440)
            .onChange(of: isActive) { active in
                if !active {
                    selections.removeAll()
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            SwiftUI.Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("Select Input Sources".i18n())
                    .font(.title3.weight(.semibold))

                Text("Add a switch group to allow switching between multiple input sources using the same hotkey. Select at least two input sources.".i18n())
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text(String(format: "%@ Selected".i18n(), "\(selections.count)"))
                .font(.callout.monospacedDigit())
                .foregroundColor(.secondary)

            Spacer()

            Button("Cancel".i18n()) {
                hide()
            }
            .keyboardShortcut(.cancelAction)

            Button("Add".i18n()) {
                add()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(selections.count < 2)
        }
    }

    private func toggleSelection(for inputSource: InputSource) {
        let id = inputSource.persistentIdentifier
        if selections.contains(id) {
            selections.remove(id)
        } else {
            selections.insert(id)
        }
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

private struct SwitchGroupInputSourceRow: View {
    let inputSource: InputSource
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Toggle("", isOn: .constant(isSelected))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .allowsHitTesting(false)

                InputSourceIconView(inputSource: inputSource, height: 16)

                Text(inputSource.name)
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.08)
                    : (isHovered ? Color.primary.opacity(0.035) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
