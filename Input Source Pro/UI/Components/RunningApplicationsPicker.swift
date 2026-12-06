import AppKit
import SwiftUI

struct RunningApplicationsPicker: View {
    @EnvironmentObject var preferencesVM: PreferencesVM

    let onSelect: (NSRunningApplication) -> Void

    init(onSelect: @escaping (NSRunningApplication) -> Void) {
        self.onSelect = onSelect
    }

    var body: some View {
        RunningApplicationsPopUpButton(
            preferencesVM: preferencesVM,
            onSelect: onSelect
        )
    }
}

private struct RunningApplicationsPopUpButton: NSViewRepresentable {
    final class Coordinator: NSObject, NSMenuDelegate {
        var parent: RunningApplicationsPopUpButton

        init(parent: RunningApplicationsPopUpButton) {
            self.parent = parent
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()

            let titleItem = NSMenuItem(title: "Add Running Apps".i18n(), action: nil, keyEquivalent: "")
            menu.addItem(titleItem)

            let apps = parent.preferencesVM.filterApps(NSWorkspace.shared.runningApplications)
            for app in apps {
                let item = NSMenuItem(
                    title: app.ruleDisplayName,
                    action: #selector(selectApp(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = app
                item.image = Self.resizedAppIcon(for: app, size: 18)
                if #available(macOS 26.0, *),
                   item.responds(to: NSSelectorFromString("setPreferredImageVisibility:"))
                {
                    item.setValue(1, forKey: "preferredImageVisibility")
                }
                menu.addItem(item)
            }
        }

        @objc func selectApp(_ sender: NSMenuItem) {
            guard let app = sender.representedObject as? NSRunningApplication else { return }
            parent.onSelect(app)
        }

        private static func resizedAppIcon(for app: NSRunningApplication, size: CGFloat) -> NSImage {
            let targetSize = NSSize(width: size, height: size)

            if let sourceIcon = app.bundleURL.map({ NSWorkspace.shared.icon(forFile: $0.path) }) ?? app.icon {
                let rendered = NSImage(size: targetSize, flipped: false) { bounds in
                    sourceIcon.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
                    return true
                }
                rendered.isTemplate = false
                return rendered
            }

            if let fallback = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) {
                let config = NSImage.SymbolConfiguration(pointSize: size - 2, weight: .regular)
                let configured = fallback.withSymbolConfiguration(config) ?? fallback
                configured.isTemplate = true
                return configured
            }

            return NSImage(size: targetSize)
        }
    }

    let preferencesVM: PreferencesVM
    let onSelect: (NSRunningApplication) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.autoenablesItems = false
        button.menu?.delegate = context.coordinator
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.addItem(withTitle: "Add Running Apps".i18n())
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        if nsView.numberOfItems == 0 {
            nsView.addItem(withTitle: "Add Running Apps".i18n())
        } else {
            nsView.item(at: 0)?.title = "Add Running Apps".i18n()
        }
    }
}
