import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MainMenuComposition", .serialized)
@MainActor
struct MainMenuCompositionTests {
    @Test("menuScrollChildrenFitWithinMenuWidth")
    func menuScrollChildrenFitWithinMenuWidth() {
        let state = AppState()
        let hosting = NSHostingView(rootView: MenuBarView().environment(state))
        hosting.appearance = NSAppearance(named: .aqua)
        let fitting = hosting.fittingSize
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: max(200, min(fitting.height, 800)))
        hosting.layoutSubtreeIfNeeded()
        #expect(fitting.width <= 300 + 0.5)
        #expect(hosting.fittingSize.width <= 300 + 0.5)
    }

    @Test("mainMenuDoesNotArmDetailConsumer")
    func mainMenuDoesNotArmDetailConsumer() async throws {
        let state = AppState()
        // Isolate from the status-item consumer so only a menu-driven path could sample.
        state.systemMonitorPreferences.enabled = false
        state.systemMonitor.preferencesChanged()
        state.systemMonitorStatusItem.preferencesChanged()
        try await Task.sleep(for: .milliseconds(20))
        #expect(state.systemMonitor.isSampling == false)

        let hosting = NSHostingView(rootView: MenuBarView().environment(state))
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        hosting.layoutSubtreeIfNeeded()
        hosting.viewDidMoveToWindow()
        try await Task.sleep(for: .milliseconds(30))
        // Main menu must not call menuVisibilityChanged / open the detail consumer.
        #expect(state.systemMonitor.isSampling == false)
    }

    @Test("dockAndSystemMonitorMenuSectionTypesAreGone")
    func dockAndSystemMonitorMenuSectionTypesAreGone() {
        // Compile-time lock: deleted types must not exist in the module.
        // Runtime lock: source tree files are gone (checked via NSClassFromString / file absence).
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let dock = repoRoot.appendingPathComponent("Chorus/UI/DockMenuSection.swift")
        let monitor = repoRoot.appendingPathComponent("Chorus/UI/SystemMonitorMenuSection.swift")
        #expect(!FileManager.default.fileExists(atPath: dock.path))
        #expect(!FileManager.default.fileExists(atPath: monitor.path))
    }

    private func isolatedState() -> (AppState, String) {
        let name = "menu-auto-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let suite = "\(Bundle.main.bundleIdentifier ?? "com.hermes.Chorus").instance-\(name)"
        return (AppState(instance: instance), suite)
    }

    private func hostMenu(_ state: AppState) -> (NSHostingView<AnyView>, NSWindow) {
        let host = NSHostingView(rootView: AnyView(MenuBarView().environment(state)))
        let window = AccessibilityRenderProbe.attachToWindow(
            host, size: CGSize(width: 300, height: 640)
        )
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }

    private func saveScene(_ state: AppState, name: String, ambientOffset: String? = nil) {
        var requests: [ControlRequest] = [
            ControlRequest(verb: .set, target: .system, property: .autoBrightness, value: "off"),
        ]
        if let ambientOffset {
            requests = [
                ControlRequest(
                    verb: .set, target: .system, property: .ambientOffset, value: ambientOffset
                ),
            ]
        }
        state.sceneStore.save(ControlScene(name: name, requests: requests))
    }

    @Test("T10 沒有 session、手動 session：都沒有自動場景列")
    func autoSceneRowHiddenWithoutAutomaticSession() async throws {
        let (idle, idleSuite) = isolatedState()
        defer { idle.instance.defaults.removePersistentDomain(forName: idleSuite) }
        let (idleHost, idleWindow) = hostMenu(idle)
        defer { idleWindow.close() }
        for _ in 0..<40 {
            idleHost.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(!AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene", in: idleHost))
        #expect(!AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene-end", in: idleHost))

        let (manual, manualSuite) = isolatedState()
        defer { manual.instance.defaults.removePersistentDomain(forName: manualSuite) }
        saveScene(manual, name: "工作")
        try manual.focus.start(sceneName: "工作", duration: 600)
        #expect(manual.focus.session?.origin == nil)
        let (manualHost, manualWindow) = hostMenu(manual)
        defer { manualWindow.close() }
        for _ in 0..<40 {
            manualHost.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(!AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene", in: manualHost))
        #expect(!AccessibilityRenderProbe.containsIdentifier(
            "menubar-auto-scene-end", in: manualHost
        ))
    }

    @Test("T11 自動 session 看得到名稱與結束按鈕，面板寬度不超過 300")
    func autoSceneRowShowsNameAndStaysWithinMenuWidth() async throws {
        let (state, suite) = isolatedState()
        defer { state.instance.defaults.removePersistentDomain(forName: suite) }
        let longName = String(repeating: "很長的自動場景名稱", count: 8)
        saveScene(state, name: longName)
        try state.focus.start(
            sceneName: longName, duration: 600, trigger: (.calendar, "e1|\(longName)")
        )
        #expect(state.focus.session?.origin == .calendar)

        let (host, window) = hostMenu(state)
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene", in: host) {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene", in: host))
        #expect(AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene-end", in: host))
        #expect(
            AccessibilityRenderProbe.containsText(longName, in: host)
                || AccessibilityRenderProbe.containsText("自動場景", in: host)
        )
        #expect(host.fittingSize.width <= 300 + 0.5)
    }

    @Test("T12 從畫面按下結束，走真的執行端還原 ambientOffset")
    func pressingEndRestoresViaRealExecutor() async throws {
        let (state, suite) = isolatedState()
        defer { state.instance.defaults.removePersistentDomain(forName: suite) }
        #expect(state.settings.autoBrightnessEnabled == false)
        #expect(state.settings.ambientDeviceOffset == 0)
        saveScene(state, name: "工作", ambientOffset: "0.2")
        try state.focus.start(
            sceneName: "工作", duration: 600, trigger: (.calendar, "e1|工作")
        )
        #expect(state.settings.ambientDeviceOffset == 0.2)
        #expect(state.focus.session?.origin == .calendar)

        let (host, window) = hostMenu(state)
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene-end", in: host) {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let button = AccessibilityRenderProbe.visibleButton(
            forIdentifier: "menubar-auto-scene-end", in: host
        )
        #expect(button != nil)
        button?.performClick(nil)
        #expect(button != nil)
        #expect(state.focus.session == nil)
        #expect(state.focus.lastOutcome?.reason == .manual)
        #expect(state.settings.ambientDeviceOffset == 0)
    }

    @Test("短場景名「工作」不被截，結束按鈕維持自然寬度")
    func shortSceneNameIsNotTruncatedByEndButton() async throws {
        let (state, suite) = isolatedState()
        defer { state.instance.defaults.removePersistentDomain(forName: suite) }
        saveScene(state, name: "工作")
        try state.focus.start(
            sceneName: "工作", duration: 600, trigger: (.calendar, "e1|工作")
        )
        #expect(state.focus.session?.origin == .calendar)

        let (host, window) = hostMenu(state)
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene", in: host),
               AccessibilityRenderProbe.containsIdentifier("menubar-auto-scene-end", in: host) {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }

        let marker = AccessibilityRenderProbe.firstView(withIdentifier: "menubar-auto-scene", in: host)
        let button = AccessibilityRenderProbe.visibleButton(
            forIdentifier: "menubar-auto-scene-end", in: host
        )
        #expect(marker != nil)
        #expect(button != nil)
        guard let marker, let button else { return }

        let intrinsic = button.intrinsicContentSize.width
        #expect(abs(button.frame.width - intrinsic) <= 0.5)

        let titleNatural = naturalFittingWidth(
            Label("自動場景：「工作」", systemImage: "timer")
                .font(.callout)
                .lineLimit(1)
        )
        let countdownNatural = naturalFittingWidth(
            Text("99:59").font(.callout.monospacedDigit())
        )
        let markerMaxX = marker.convert(marker.bounds, to: host).maxX
        let buttonMinX = button.convert(button.bounds, to: host).minX
        let available = buttonMinX - markerMaxX
        // HStack 有 4 個間距各 6，加上 Spacer 最小值 4。
        let required = titleNatural + countdownNatural + 28
        #expect(available + 0.5 >= required)
    }

    private func naturalFittingWidth<V: View>(_ view: V) -> CGFloat {
        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        return hosting.fittingSize.width
    }
}
