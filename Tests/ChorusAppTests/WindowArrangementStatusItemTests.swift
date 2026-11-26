import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("WindowArrangementStatusItem", .serialized)
@MainActor
struct WindowArrangementStatusItemTests {
    @Test("dedicatedStatusItemOpensOwnPanelAndLeavesChorusMenu")
    func dedicatedStatusItemOpensOwnPanelAndLeavesChorusMenu() async throws {
        // Source: Chorus menu must not host WindowArrangementMenuSection.
        let menuSource = try SourceText.load(repoRelative: "Chorus/UI/MenuBarView.swift")
        let activeMenu = SourceText.withoutComments(menuSource)
        #expect(!activeMenu.contains("WindowArrangementMenuSection"))
        #expect(!activeMenu.contains("排列目前視窗"))

        let installerSource = try SourceText.load(
            repoRelative: "Chorus/App/MenuBarExtrasInstaller.swift"
        )
        let activeInstaller = SourceText.withoutComments(installerSource)
        #expect(activeInstaller.contains("windowArrangementController"))
        #expect(activeInstaller.contains("WindowArrangementStatusItemController"))

        let name = "win-arr-item-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let host = try #require(
            state.menuBarExtrasInstaller.recordingWindowArrangementHosting
        )
        #expect(host.handles.isEmpty)
        #expect(state.windowArrangementStatusItem.statusHandleForTesting == nil)

        // Enable → formal status-item create (not a test-only label).
        state.settings.windowArrangementEnabled = true
        state.windowArrangementStatusItem.preferencesChanged()
        for _ in 0..<40 {
            if !host.handles.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(host.handles.count == 1)
        #expect(host.label == "windowArrangement")
        #expect(state.windowArrangementStatusItem.statusHandleForTesting != nil)
        #expect(state.menuBarExtrasInstaller.makeOrder.contains("windowArrangement"))

        // Formal controller must host WindowArrangementMenuSection as its popover.
        let controllerSource = try SourceText.load(
            repoRelative: "Chorus/WindowManagement/WindowArrangementStatusItemController.swift"
        )
        let activeController = SourceText.withoutComments(controllerSource)
        #expect(activeController.contains("WindowArrangementMenuSection("))
        #expect(activeController.contains("showsAsStandalonePanel: true"))
        #expect(activeController.contains("window-arrangement-panel"))
        #expect(activeController.contains("openWindowArrangementSettings")
            || activeController.contains("onOpenSettings"))

        state.windowArrangementStatusItem.performClickForTesting()
        #expect(state.windowArrangementStatusItem.popoverContentViewForTesting() != nil)

        // Chorus MenuBarView must not paint the old disclosure section.
        let chorusHost = NSHostingView(rootView: MenuBarView().environment(state))
        let chorusWindow = AccessibilityRenderProbe.attachToWindow(
            chorusHost,
            size: CGSize(width: 300, height: 600)
        )
        defer { chorusWindow.close() }
        for _ in 0..<40 {
            chorusHost.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(
            !AccessibilityRenderProbe.containsText("排列目前視窗", in: chorusHost)
        )
        let ids = AccessibilityRenderProbe.identifiers(in: chorusHost)
        #expect(!ids.contains("window-arrangement-panel"))
        #expect(!ids.contains("window-arrangement-open-settings"))
    }

    @Test("openWindowArrangementSettingsSelectsTab")
    func openWindowArrangementSettingsSelectsTab() throws {
        let appSource = try SourceText.load(repoRelative: "Chorus/App/ChorusApp.swift")
        let activeApp = SourceText.withoutComments(appSource)
        let registrar = activeApp
            .components(separatedBy: "struct OpenSettingsRegistrar")
            .dropFirst()
            .first ?? ""
        let registrarCompact = registrar
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
        #expect(registrarCompact.contains("registerOpenSettingsFromEnvironment{openSettings()}"))

        let name = "win-arr-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // Do not register a test spy — empty scene closure must not pass source lock.
        #expect(state.openSettingsAction == nil)
        state.settingsSelectedTab = .dock
        state.openWindowArrangementSettings()
        #expect(state.settingsTabAtPresentForTesting == .windowArrangement)
        #expect(state.settingsSelectedTab == .windowArrangement)
        #expect(state.openWindowArrangementSettingsRequested == true)
    }

    @Test("disablingRemovesWindowArrangementStatusItem")
    func disablingRemovesWindowArrangementStatusItem() async throws {
        let name = "win-arr-off-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let host = try #require(
            state.menuBarExtrasInstaller.recordingWindowArrangementHosting
        )
        state.settings.windowArrangementEnabled = true
        state.windowArrangementStatusItem.preferencesChanged()
        for _ in 0..<40 {
            if !host.handles.isEmpty { break }
            await Task.yield()
        }
        #expect(host.handles.count == 1)
        let removedBefore = host.removed
        state.settings.windowArrangementEnabled = false
        state.windowArrangementStatusItem.preferencesChanged()
        for _ in 0..<40 {
            if host.handles.isEmpty { break }
            await Task.yield()
        }
        #expect(host.handles.isEmpty)
        #expect(host.removed == removedBefore + 1)
    }
}
