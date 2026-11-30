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
        for _ in 0..<4 where !popoverShown {
            button.window?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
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
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(30))
                if !controller.popoverIsShownForTesting() {
                    button.performClick(nil)
                }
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

        let priorHandle = try #require(handle)
        let priorItem = priorHandle.item
        let priorButton = priorItem.button
        let priorLength = priorItem.length
        settings.windowArrangementEnabled = false
        controller.preferencesChanged()
        for _ in 0..<80 {
            if controller.statusHandleForTesting == nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.statusHandleForTesting == nil)
        #expect(controller.statusItemButtonForTesting() == nil)
        // Soft-hide (clear icon/text, alpha 1, handle nil) while the item stays
        // registered must fail — length must drop and the button leave the bar.
        for _ in 0..<80 {
            if priorButton?.window?.isVisible != true { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect((priorButton?.alphaValue ?? 1) >= 0.99)
        #expect(priorButton?.isHidden != true)
        #expect(priorItem.length == 0 || priorItem.length < priorLength)
        #expect(priorButton?.window?.isVisible != true)
        #expect(installer.recordingWindowArrangementHosting == nil)
    }

    @Test("defaultVisible")
    func defaultVisible() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        let installer = MenuBarExtrasInstaller(sharedSystemBar: true)
        let name = "win-arr-default-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let suite = "win-arr-default-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(defaults.object(forKey: "chorus.windowArrangement.statusItemVisible") == nil)
        let settings = SettingsStore(defaults: defaults)
        #expect(settings.windowArrangementStatusItemVisible == true)
        settings.windowArrangementEnabled = true

        let controller = installer.windowArrangementController
        controller.attach(appState: state, settings: settings)
        defer {
            settings.windowArrangementEnabled = false
            controller.preferencesChanged()
        }
        controller.preferencesChanged()
        var button: NSButton?
        for _ in 0..<80 {
            button = controller.statusItemButtonForTesting()
            if button?.window != nil, button?.image != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let shown = try #require(button)
        #expect(shown.window != nil)
        #expect(shown.image != nil)
    }

    @Test("toggleOffRemovesItemAndOnRestores")
    func toggleOffRemovesItemAndOnRestores() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        let name = "win-arr-toggle-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // AppState under test uses NSStatusBarHosting for window arrangement.
        let controller = state.windowArrangementStatusItem
        #expect(state.menuBarExtrasInstaller.recordingWindowArrangementHosting == nil)

        state.settings.windowArrangementEnabled = true
        state.settings.windowArrangementStatusItemVisible = true
        controller.preferencesChanged()
        defer {
            state.settings.windowArrangementEnabled = false
            controller.preferencesChanged()
        }
        for _ in 0..<80 {
            if controller.statusItemButtonForTesting()?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.statusHandleForTesting as? NSStatusItemHandle != nil)

        let host = NSHostingView(
            rootView: WindowArrangementSettingsView().environment(state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 560, height: 800)
        )
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.visibleButton(
                forIdentifier: "window-arrangement-status-item-toggle",
                in: host
            ) != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }

        let priorHandle = try #require(controller.statusHandleForTesting as? NSStatusItemHandle)
        let priorItem = priorHandle.item
        let priorButton = priorItem.button
        let priorLength = priorItem.length

        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "window-arrangement-status-item-toggle",
                in: host
            )
        )
        for _ in 0..<80 {
            if controller.statusHandleForTesting == nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(controller.statusHandleForTesting == nil)
        #expect(controller.statusItemButtonForTesting() == nil)
        #expect(state.settings.windowArrangementStatusItemVisible == false)
        // Clearing the controller handle / zeroing alpha while leaving the item
        // registered must fail — the pre-close NSStatusItem must leave the bar.
        for _ in 0..<80 {
            if priorButton?.window?.isVisible != true { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect((priorButton?.alphaValue ?? 1) >= 0.99)
        #expect(priorButton?.isHidden != true)
        #expect(priorItem.length == 0 || priorItem.length < priorLength)
        #expect(priorButton?.window?.isVisible != true)

        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "window-arrangement-status-item-toggle",
                in: host
            )
        )
        var restored: NSButton?
        for _ in 0..<80 {
            restored = controller.statusItemButtonForTesting()
            if restored?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let button = try #require(restored)
        #expect(button.target === controller)
        #expect(
            button.action == #selector(WindowArrangementStatusItemController.togglePopover)
        )
        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        // Status-item scenes can thrash after toggle-off/on; retry show generously.
        var shown = false
        for attempt in 0..<6 where !shown {
            if attempt > 0 {
                try? await Task.sleep(for: .milliseconds(40))
            }
            button.window?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            if attempt % 2 == 0 {
                button.performClick(nil)
            } else {
                controller.performClickForTesting()
            }
            for _ in 0..<50 {
                if controller.popoverIsShownForTesting() {
                    shown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        #expect(shown)
    }

    @Test("persistsAcrossRelaunch")
    func persistsAcrossRelaunch() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        let suite = "win-arr-persist-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        do {
            let settings = SettingsStore(defaults: defaults)
            settings.windowArrangementEnabled = true
            settings.windowArrangementStatusItemVisible = false
            let installer = MenuBarExtrasInstaller(sharedSystemBar: true)
            let name = "win-arr-persist-a-\(UUID().uuidString)"
            let state = AppState(
                instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
            )
            let controller = installer.windowArrangementController
            controller.attach(appState: state, settings: settings)
            controller.preferencesChanged()
            #expect(controller.statusHandleForTesting == nil)
            settings.windowArrangementEnabled = false
            controller.preferencesChanged()
        }

        do {
            let settings = SettingsStore(defaults: defaults)
            #expect(settings.windowArrangementStatusItemVisible == false)
            let installer = MenuBarExtrasInstaller(sharedSystemBar: true)
            let name = "win-arr-persist-b-\(UUID().uuidString)"
            let state = AppState(
                instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
            )
            let controller = installer.windowArrangementController
            controller.attach(appState: state, settings: settings)
            settings.windowArrangementEnabled = true
            controller.preferencesChanged()
            #expect(controller.statusHandleForTesting == nil)

            settings.windowArrangementStatusItemVisible = true
            controller.preferencesChanged()
            for _ in 0..<80 {
                if controller.statusItemButtonForTesting()?.window != nil { break }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            #expect(controller.statusItemButtonForTesting()?.window != nil)
            settings.windowArrangementEnabled = false
            controller.preferencesChanged()
        }
    }

    @Test("otherStatusItemsUnaffected")
    func otherStatusItemsUnaffected() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        let name = "win-arr-others-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settings.windowArrangementEnabled = true
        state.settings.windowArrangementStatusItemVisible = true
        state.menuBarClockPreferences.settings.enabled = true
        state.systemMonitorPreferences.enabled = true
        state.windowArrangementStatusItem.preferencesChanged()
        state.menuBarClockStatusItem.preferencesChanged()
        state.systemMonitorStatusItem.preferencesChanged()

        for _ in 0..<40 {
            if state.windowArrangementStatusItem.statusHandleForTesting != nil,
               state.menuBarClockStatusItem.statusHandleForTesting != nil,
               state.systemMonitorStatusItem.statusItemHandleForTesting() != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let clockBefore = state.menuBarClockStatusItem.statusHandleForTesting
        let monitorBefore = state.systemMonitorStatusItem.statusItemHandleForTesting()
        #expect(clockBefore != nil)
        #expect(monitorBefore != nil)

        state.settings.windowArrangementStatusItemVisible = false
        state.windowArrangementStatusItem.preferencesChanged()
        for _ in 0..<40 {
            if state.windowArrangementStatusItem.statusHandleForTesting == nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(state.windowArrangementStatusItem.statusHandleForTesting == nil)
        #expect(state.menuBarClockStatusItem.statusHandleForTesting === clockBefore)
        #expect(state.systemMonitorStatusItem.statusItemHandleForTesting() === monitorBefore)

        state.settings.windowArrangementEnabled = false
        state.windowArrangementStatusItem.preferencesChanged()
        state.menuBarClockPreferences.settings.enabled = false
        state.menuBarClockStatusItem.preferencesChanged()
        state.systemMonitorPreferences.enabled = false
        state.systemMonitorStatusItem.preferencesChanged()
    }

    @Test("arrangementStillWorksWhenHidden")
    func arrangementStillWorksWhenHidden() {
        let suite = "win-arr-hidden-arrange-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = true
        settings.windowArrangementStatusItemVisible = false

        let ref = WindowRef(
            token: "w1",
            pid: 101,
            bundleID: "com.example.w1",
            appName: "Safari"
        )
        let fake = FakeWindowBackend(
            windows: [
                "w1": .init(
                    ref: ref,
                    frame: LayoutRect(x: 100, y: 100, width: 700, height: 600)
                ),
            ],
            focusedToken: "w1",
            zOrder: []
        )
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let manager = WindowManager(
            settings: settings,
            worker: fake,
            captureTopology: { generation in
                ScreenTopology(
                    generation: generation,
                    screens: [
                        .init(
                            displayUUID: "A",
                            displayID: 1,
                            name: "Main",
                            frame: visible,
                            visibleFrame: visible,
                            isLandscape: true
                        ),
                    ],
                    primaryHeight: 900
                )
            }
        )
        manager.arrange(.leftRight, source: .shortcut)
        #expect(manager.lastReport != nil)
        #expect(settings.windowArrangementStatusItemVisible == false)
        #expect(settings.windowArrangementEnabled == true)
        #expect(!fake.setFrameLog.isEmpty)
    }
}
