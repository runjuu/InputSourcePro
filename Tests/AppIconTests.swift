import AppKit
import CoreData
import XCTest
@testable import Input_Source_Pro

@MainActor
final class AppIconTests: XCTestCase {
    func testOriginalDoesNotWriteToFinderAndBothChoicesHaveArtwork() throws {
        var controller = try makeController()
        controller.setFinderIcon = { _, _ in
            XCTFail("The default icon must leave the bundle untouched")
            return false
        }
        XCTAssertNil(controller.apply(.original))
        for choice in AppIconChoice.allCases {
            XCTAssertNotNil(choice.image)
        }
    }

    func testRelaunchSkipsInstalledIconAndReappliesAfterAnUpgrade() throws {
        var controller = try makeController()
        var dock: NSImage?
        controller.setDockIcon = { dock = $0 }
        XCTAssertNil(controller.apply(.liquidGlass))
        XCTAssertEqual(dock, try XCTUnwrap(AppIconChoice.liquidGlass.image))

        var relaunched = AppIconController(bundleURL: controller.bundleURL, defaults: controller.defaults, setDockIcon: { dock = $0 })
        let setIcon = relaunched.setFinderIcon
        var writes = 0
        relaunched.setFinderIcon = { image, path in
            writes += 1
            return setIcon(image, path)
        }
        XCTAssertNil(relaunched.apply(.liquidGlass))
        XCTAssertEqual(writes, 0)

        try FileManager.default.removeItem(at: controller.bundleURL)
        try FileManager.default.createDirectory(at: controller.bundleURL, withIntermediateDirectories: false)
        XCTAssertNil(relaunched.apply(.liquidGlass))
        XCTAssertEqual(writes, 1)
        XCTAssertNil(relaunched.apply(.original))
        XCTAssertEqual(dock, try XCTUnwrap(AppIconChoice.original.image))
        XCTAssertEqual(writes, 2)
        XCTAssertNil(relaunched.apply(.original))
        XCTAssertEqual(writes, 2)
    }

    func testResetAfterLaunchWithLiquidGlassUsesBundledDockIcon() throws {
        let firstLaunch = try makeController()
        XCTAssertNil(firstLaunch.apply(.liquidGlass))
        var dock = AppIconChoice.liquidGlass.image
        let relaunched = AppIconController(bundleURL: firstLaunch.bundleURL, defaults: firstLaunch.defaults, setDockIcon: { dock = $0 })
        XCTAssertNil(relaunched.apply(.original))
        XCTAssertEqual(dock, try XCTUnwrap(AppIconChoice.original.image))
    }

    func testUnsuccessfulRemovalCanBeRetriedEvenWhenFinderReportedSuccess() throws {
        var controller = try makeController()
        XCTAssertNil(controller.apply(.liquidGlass))
        let setIcon = controller.setFinderIcon
        controller.setFinderIcon = { _, _ in true }
        XCTAssertEqual(controller.apply(.original), .updateFailed)
        controller.setFinderIcon = setIcon
        XCTAssertNil(controller.apply(.original))
        XCTAssertFalse(FileManager.default.fileExists(atPath: controller.bundleURL.appendingPathComponent("Icon\r").path))
    }

    func testRetryFinishesPartialFinderResetAfterIconFileDisappears() throws {
        var controller = try makeController()
        XCTAssertNil(controller.apply(.liquidGlass))
        let setIcon = controller.setFinderIcon
        let icon = controller.bundleURL.appendingPathComponent("Icon\r")
        controller.setFinderIcon = { _, _ in
            try? FileManager.default.removeItem(at: icon)
            return false
        }
        XCTAssertEqual(controller.apply(.original), .updateFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: icon.path))

        var finishedReset = false
        controller.setFinderIcon = { image, path in
            XCTAssertNil(image)
            finishedReset = setIcon(image, path)
            return finishedReset
        }
        XCTAssertNil(controller.apply(.original))
        XCTAssertTrue(finishedReset)
    }

    func testTwoCopiesCanRestoreTheirOwnIconsUsingSharedPreferences() throws {
        let first = try makeController()
        var second = try makeController()
        second.defaults = first.defaults
        XCTAssertNil(first.apply(.liquidGlass))
        XCTAssertNil(second.restore(.liquidGlass))
        XCTAssertNil(second.apply(.original))
        XCTAssertNil(first.restore(.original))
        for copy in [first, second] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.bundleURL.appendingPathComponent("Icon\r").path))
        }
    }

    func testRenamedCopyRemainsResettableAfterReinstallAtOldPath() throws {
        let app = try makeController()
        let originalURL = app.bundleURL
        let renamedURL = originalURL.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".app")
        let files = FileManager.default
        XCTAssertNil(app.apply(.liquidGlass))
        try files.moveItem(at: originalURL, to: renamedURL)
        defer { try? files.removeItem(at: renamedURL) }
        try files.createDirectory(at: originalURL, withIntermediateDirectories: false)
        XCTAssertNil(app.restore(.liquidGlass))
        XCTAssertNil(app.apply(.original))

        var renamed = app
        renamed.bundleURL = renamedURL
        XCTAssertNil(renamed.restore(.original))
        XCTAssertFalse(files.fileExists(atPath: renamedURL.appendingPathComponent("Icon\r").path))
    }

    func testExistingAndIndependentlyReplacedFinderIconsSurviveBothChoices() throws {
        for previouslyApplied in [false, true] {
            var controller = try makeController()
            if previouslyApplied {
                XCTAssertNil(controller.apply(.liquidGlass))
            }
            let custom = try XCTUnwrap(NSImage(systemSymbolName: "star", accessibilityDescription: nil))
            XCTAssertTrue(NSWorkspace.shared.setIcon(custom, forFile: controller.bundleURL.path, options: []))
            controller.setFinderIcon = { _, _ in
                XCTFail("An independent Finder icon must be preserved")
                return false
            }
            XCTAssertEqual(controller.apply(.original), previouslyApplied ? .customFinderIcon : nil)
            XCTAssertEqual(controller.apply(.liquidGlass), .customFinderIcon)
        }
    }

    func testInPlaceResourceForkEditIsAlsoPreserved() throws {
        let controller = try makeController()
        XCTAssertNil(controller.apply(.liquidGlass))
        let file = controller.bundleURL.appendingPathComponent("Icon\r")
        let result = Data([1, 2, 3]).withUnsafeBytes {
            setxattr(file.path, "com.apple.ResourceFork", $0.baseAddress, $0.count, 0, 0)
        }
        XCTAssertEqual(result, 0)
        XCTAssertEqual(controller.apply(.original), .customFinderIcon)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testFailedFinderUpdatesKeepDockWorkingAndCanBeRetried() throws {
        var controller = try makeController()
        let setIcon = controller.setFinderIcon
        var dock: NSImage?
        controller.setDockIcon = { dock = $0 }
        controller.setFinderIcon = { _, _ in false }
        XCTAssertEqual(controller.apply(.liquidGlass), .updateFailed)
        XCTAssertEqual(dock, try XCTUnwrap(AppIconChoice.liquidGlass.image))

        controller.setFinderIcon = setIcon
        XCTAssertNil(controller.apply(.liquidGlass))
        controller.setFinderIcon = { _, _ in false }
        XCTAssertEqual(controller.apply(.original), .updateFailed)
        XCTAssertEqual(dock, try XCTUnwrap(AppIconChoice.original.image))
        controller.setFinderIcon = setIcon
        XCTAssertNil(controller.apply(.original))
    }

    func testPreferencesRoundTripUndoRedoAndOlderBackups() throws {
        let defaults = UserDefaults.standard
        let domain = defaults.persistentDomain(forName: try XCTUnwrap(Bundle.main.bundleIdentifier))
        let key = "appIconChoice"
        defer {
            defaults.set(domain?[key], forKey: key)
            defaults.set(domain?[UpdateChannelSettings.preferenceKey], forKey: UpdateChannelSettings.preferenceKey)
        }
        defaults.removeObject(forKey: key)
        let container = NSPersistentContainer(name: "Main", managedObjectModel: PreferencesVM.managedObjectModel)
        var controller = try makeController()
        var dock: NSImage?
        controller.setDockIcon = { dock = $0 }
        let vm = PreferencesVM(permissionsVM: PermissionsVM(), container: container, appIconController: controller)
        XCTAssertEqual(vm.preferences.appIconChoice, .original)
        XCTAssertNil(dock, "Launching with the default choice must preserve the existing Dock icon")
        defaults.set("futureIcon", forKey: key)
        XCTAssertEqual(vm.preferences.appIconChoice, .original)

        vm.binding(\.appIconChoice).wrappedValue = .liquidGlass
        XCTAssertEqual(Preferences().appIconChoice, .liquidGlass)
        let menuBarIcon = vm.preferences.isShowIconInMenuBar
        let encoded = try JSONEncoder().encode(SettingsBackupPreferences(vm.preferences))
        let restored = try JSONDecoder().decode(SettingsBackupPreferences.self, from: encoded)
        XCTAssertEqual(restored.appIconChoice, .liquidGlass)
        vm.undoManager.undo()
        XCTAssertEqual(vm.preferences.appIconChoice, .original)
        XCTAssertEqual(dock, AppIconChoice.original.image)
        vm.undoManager.redo()
        XCTAssertEqual(vm.preferences.appIconChoice, .liquidGlass)
        XCTAssertEqual(dock, AppIconChoice.liquidGlass.image)

        let old = try JSONDecoder().decode(SettingsBackupPreferences.self, from: Data("{}".utf8))
        vm.update { old.apply(to: &$0) }
        XCTAssertEqual(vm.preferences.appIconChoice, .liquidGlass)
        let unknown = Data(#"{"appIconChoice":"futureIcon"}"#.utf8)
        let future = try JSONDecoder().decode(SettingsBackupPreferences.self, from: unknown)
        vm.update { future.apply(to: &$0) }
        XCTAssertEqual(vm.preferences.appIconChoice, .original)

        var imported = SettingsBackupPreferences()
        imported.appIconChoice = restored.appIconChoice
        vm.update { imported.apply(to: &$0) }
        XCTAssertEqual(vm.preferences.appIconChoice, .liquidGlass)
        XCTAssertEqual(vm.preferences.isShowIconInMenuBar, menuBarIcon)
        XCTAssertEqual(dock, AppIconChoice.liquidGlass.image)
        XCTAssertNil(vm.appIconIssue)

        let custom = try XCTUnwrap(NSImage(systemSymbolName: "star", accessibilityDescription: nil))
        XCTAssertTrue(NSWorkspace.shared.setIcon(custom, forFile: controller.bundleURL.path, options: []))
        vm.retryAppIconUpdate()
        XCTAssertEqual(vm.appIconIssue, .customFinderIcon)
        XCTAssertTrue(NSWorkspace.shared.setIcon(nil, forFile: controller.bundleURL.path, options: []))
        vm.retryAppIconUpdate()
        XCTAssertNil(vm.appIconIssue)
        XCTAssertTrue(FileManager.default.fileExists(atPath: controller.bundleURL.appendingPathComponent("Icon\r").path))
    }

    private func makeController() throws -> AppIconController {
        let name = "AppIconTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: name)
            try FileManager.default.removeItem(at: bundle)
        }
        return AppIconController(bundleURL: bundle, defaults: defaults, setDockIcon: { _ in })
    }
}
