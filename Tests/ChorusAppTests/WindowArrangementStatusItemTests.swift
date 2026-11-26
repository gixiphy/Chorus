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

        // Formal production path must pass NSStatusBarHosting into the installer.
        // Omitting windowArrangementHosting falls back to RecordingStatusHosting — fail.
        let installerSource = try SourceText.load(
            repoRelative: "Chorus/App/MenuBarExtrasInstaller.swift"
        )
        let activeInstaller = SourceText.withoutComments(installerSource)
        let compactInstaller = SourceText.compact(installerSource)
        #expect(activeInstaller.contains("windowArrangementController"))
        #expect(activeInstaller.contains("WindowArrangementStatusItemController"))
        #expect(activeInstaller.contains("let windowHost = NSStatusBarHosting()"))
        #expect(compactInstaller.contains("windowArrangementHosting:windowHost"))
        #expect(compactInstaller.contains("MenuBarExtrasInstaller(sharedSystemBar:true)")
            || activeInstaller.contains("convenience init(sharedSystemBar: Bool)"))

        let appStateSource = try SourceText.load(repoRelative: "Chorus/App/AppState.swift")
        let compactAppState = SourceText.compact(appStateSource)
        #expect(compactAppState.contains("MenuBarExtrasInstaller(sharedSystemBar:true)"))

        let controllerSource = try SourceText.load(
            repoRelative: "Chorus/WindowManagement/WindowArrangementStatusItemController.swift"
        )
        let activeController = SourceText.withoutComments(controllerSource)
        let compactController = SourceText.compact(controllerSource)
        #expect(activeController.contains("WindowArrangementMenuSection("))
        #expect(activeController.contains("showsAsStandalonePanel: true"))
        #expect(activeController.contains("window-arrangement-panel"))
        #expect(activeController.contains("openWindowArrangementSettings")
            || activeController.contains("onOpenSettings"))
        #expect(compactController.contains(
            "setButtonAction(target:self,action:#selector(togglePopover))"
        ))
        #expect(compactController.contains(
            "popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)"
        ))

        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        // Production installer path — not AppState's XCTest RecordingStatusHosting.
        let installer = MenuBarExtrasInstaller(sharedSystemBar: true)
        #expect(installer.recordingWindowArrangementHosting == nil)

        let name = "win-arr-item-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let suite = "win-arr-formal-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = false

        let controller = installer.windowArrangementController
        controller.attach(
            appState: state,
            settings: settings,
            onOpenSettings: { state.openWindowArrangementSettings() }
        )
        defer {
            settings.windowArrangementEnabled = false
            controller.preferencesChanged()
        }

        #expect(controller.statusHandleForTesting == nil)
        #expect(controller.statusItemButtonForTesting() == nil)

        settings.windowArrangementEnabled = true
        controller.preferencesChanged()

        var formal: NSStatusItemHandle?
        for _ in 0..<80 {
            formal = controller.statusHandleForTesting as? NSStatusItemHandle
            if formal?.item.button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let handle = try #require(formal)
        let button = try #require(handle.item.button)
        #expect(button.window != nil)
        #expect(installer.recordingWindowArrangementHosting == nil)
        #expect(controller.statusHandleForTesting as? NSStatusItemHandle === handle)
        #expect(controller.statusItemButtonForTesting() === button)

        // Formal button must carry the controller's target/action — not a test-only click.
        #expect(button.target === controller)
        #expect(button.action == #selector(WindowArrangementStatusItemController.togglePopover))

        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        // Click the real status-item button. performClickForTesting / content-only must fail.
        button.performClick(nil)

        var popoverShown = false
        for _ in 0..<3 where !popoverShown {
            button.window?.orderFrontRegardless()
            for _ in 0..<40 {
                if controller.popoverIsShownForTesting() {
                    popoverShown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(15))
            }
            if !popoverShown {
                button.performClick(nil)
            }
        }
        #expect(popoverShown)
        #expect(controller.popoverIsShownForTesting())
        #expect(controller.popoverAnchorButtonForTesting() === button)
        #expect(controller.popoverContentViewForTesting() != nil)
        // Close formal popover before other probes so the status-item host stays quiet.
        button.performClick(nil)
        for _ in 0..<40 {
            if !controller.popoverIsShownForTesting() { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!controller.popoverIsShownForTesting())

        // Chorus MenuBarView must not paint the old disclosure section.
        // Enable on the AppState store that feeds the composite menu — the
        // independent panel SettingsStore alone must not satisfy this AX lock.
        // A wrapper that re-adds WindowArrangementMenuSection only when
        // windowArrangementEnabled is true would otherwise slip past.
        state.settings.windowArrangementEnabled = true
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
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        let installer = MenuBarExtrasInstaller(sharedSystemBar: true)
        #expect(installer.recordingWindowArrangementHosting == nil)

        let name = "win-arr-off-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let suite = "win-arr-off-formal-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = false

        let controller = installer.windowArrangementController
        controller.attach(
            appState: state,
            settings: settings,
            onOpenSettings: {}
        )
        defer {
            settings.windowArrangementEnabled = false
            controller.preferencesChanged()
        }

        settings.windowArrangementEnabled = true
        controller.preferencesChanged()
        var formal: NSStatusItemHandle?
        for _ in 0..<80 {
            formal = controller.statusHandleForTesting as? NSStatusItemHandle
            if formal?.item.button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let handle = try #require(formal)
        #expect(handle.item.button?.window != nil)
        #expect(installer.recordingWindowArrangementHosting == nil)

        settings.windowArrangementEnabled = false
        controller.preferencesChanged()
        for _ in 0..<80 {
            if controller.statusHandleForTesting == nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.statusHandleForTesting == nil)
        #expect(controller.statusItemButtonForTesting() == nil)
        #expect(installer.recordingWindowArrangementHosting == nil)
    }
}
