import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockStatusItemController", .serialized)
@MainActor
struct DockStatusItemControllerTests {
    @Test("defaultsOnAndToggleCreatesAndRemovesWithoutTimer")
    func defaultsOnAndToggleCreatesAndRemovesWithoutTimer() async throws {
        let source = try SourceText.load(repoRelative: "Chorus/Dock/DockStatusItemController.swift")
        let active = SourceText.withoutComments(source)
        #expect(!active.contains("Task.sleep"))
        #expect(!active.contains("Timer"))
        #expect(!active.contains("milliseconds(500)"))
        #expect(!active.contains("statusItemRefreshMilliseconds"))
        #expect(active.contains("previewOverlay"))

        let hosting = RecordingStatusHosting(label: "dock") { _ in }
        let controller = DockStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        coordinator.isPrimaryInstance = true
        #expect(coordinator.settings.menuBarIconEnabled == true)

        controller.attach(coordinator: coordinator)
        #expect(hosting.created == 1)
        #expect(hosting.handles.count == 1)

        controller.performClickForTesting()
        #expect(controller.clickCountForTesting == 1)

        var settings = coordinator.settings
        settings.menuBarIconEnabled = false
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.handles.isEmpty)
        #expect(hosting.removed == 1)

        settings.menuBarIconEnabled = true
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.handles.count == 1)
        #expect(hosting.created == 2)
    }

    @Test("settingsUsesCheckboxDefaultOnLikeWindowArrangement")
    func settingsUsesCheckboxDefaultOnLikeWindowArrangement() throws {
        let viewSource = try SourceText.load(repoRelative: "Chorus/UI/DockOverlaySettingsSection.swift")
        let dockSettings = try SourceText.load(repoRelative: "Chorus/UI/DockSettingsView.swift")
        let active = SourceText.withoutComments(viewSource)
        let compact = SourceText.compact(viewSource)
        let dockActive = SourceText.withoutComments(dockSettings)
        #expect(active.contains("在選單列顯示 Dock 圖示"))
        #expect(active.contains("menuBarIconEnabled"))
        #expect(active.contains("dock-menu-bar-icon-toggle"))
        #expect(active.contains("checkboxWithTitle"))
        #expect(compact.contains("NSButton(checkboxWithTitle:"))
        #expect(!active.contains("Toggle(\"在選單列顯示 Dock 圖示\""))
        #expect(active.contains("關閉後選單列不顯示這個圖示；Dock 疊層仍可用快捷鍵叫出。"))
        #expect(active.contains("啟用快捷鍵疊層"))
        // Must live inside the overlay card, not a separate DockSettings section.
        #expect(!dockActive.contains("在選單列顯示 Dock 圖示"))
        #expect(!active.contains("預設關閉"))
        #expect(DockSettings.default.menuBarIconEnabled == true)
    }

    @Test("clickOpensSameOverlayPathAsHotkey")
    func clickOpensSameOverlayPathAsHotkey() async throws {
        let presenter = FakeDockOverlayPresenter()
        let controller = DockOverlayController(
            center: HotKeyCenter(),
            presenter: presenter,
            permissions: FakePermissionChecking(trusted: true),
            fnTriggerInstaller: FakeFnTriggerInstalling(),
            entriesProvider: { (DockOverlayFixtures.manyEntries(3), 1) },
            perform: { _ in .launched },
            notice: { _ in }
        )
        defer { controller.shutdown() }

        let coordinator = DockCoordinator()
        coordinator.isPrimaryInstance = true
        coordinator.attach(overlayController: controller)
        var dock = DockSettings.default
        dock.menuBarIconEnabled = true
        dock.overlayEnabled = true
        coordinator.applySettings(dock)

        let hosting = RecordingStatusHosting(label: "dock") { _ in }
        let status = DockStatusItemController(hosting: hosting)
        status.attach(coordinator: coordinator)
        #expect(hosting.handles.count == 1)

        status.performClickForTesting()
        for _ in 0..<40 where !presenter.shown.isEmpty {
            break
        }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(!presenter.shown.isEmpty || controller.sessionIsActive)
    }
}
