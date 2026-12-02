import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// Renders settings > 系統狀態 in light and dark for review evidence (no installed App involved).
/// PNGs go to `CHORUS_SYSSTATUS_EVIDENCE_DIR` when set, else a temp folder.
@Suite("SystemStatusSettingsEvidence", .serialized)
@MainActor
struct SystemStatusSettingsEvidenceTests {
    private static let evidenceEnvKey = "CHORUS_SYSSTATUS_EVIDENCE_DIR"

    private static func outputDirectory() -> URL {
        let env = ProcessInfo.processInfo.environment[evidenceEnvKey] ?? ""
        let url = env.isEmpty
            ? FileManager.default.temporaryDirectory
                .appendingPathComponent("chorus-sysstatus-\(UUID().uuidString)", isDirectory: true)
            : URL(fileURLWithPath: env, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func makeState() -> AppState {
        let state = AppState(
            instance: InstanceConfig(arguments: [
                "/Chorus", "--instance", "sysstatus-evidence-\(UUID().uuidString)", "--fake-taps",
            ])
        )
        state.systemMonitorPreferences.enabled = true
        var configuration = state.systemMonitorPreferences.configuration
        configuration.enabledMetrics.formUnion(SystemMonitorConfiguration.defaultPanelModuleOrder)
        configuration.restoreDefaultPanelModuleOrder()
        state.systemMonitorPreferences.configuration = configuration
        state.settingsSelectedTab = .systemMonitor
        return state
    }

    private static func render<V: View>(
        _ view: V,
        size: CGSize,
        appearance: NSAppearance.Name,
        to url: URL
    ) throws -> NSView {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        let window = AccessibilityRenderProbe.attachToWindow(hosting, size: size)
        window.appearance = NSAppearance(named: appearance)
        defer { window.close() }
        for _ in 0..<30 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            hosting.layoutSubtreeIfNeeded()
        }
        let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: url)
        return hosting
    }

    @Test("系統狀態 tab top shows one twelve-item 面板模組 list (light + dark)")
    func settingsWindowEvidence() throws {
        let directory = Self.outputDirectory()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let state = Self.makeState()
            let url = directory.appendingPathComponent("sysstatus-panel-modules-\(name).png")
            _ = try Self.render(
                SystemMonitorSettingsTab().environment(state),
                size: CGSize(width: 740, height: 860),
                appearance: appearance,
                to: url
            )
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("full 系統狀態 tab without the untitled two-switch section below the list (light + dark)")
    func fullTabEvidence() throws {
        let directory = Self.outputDirectory()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let state = Self.makeState()
            let url = directory.appendingPathComponent("sysstatus-tab-full-\(name).png")
            _ = try Self.render(
                SystemMonitorSettingsTab()
                    .environment(state)
                    .scrollDisabled(true),
                size: CGSize(width: 740, height: 1900),
                appearance: appearance,
                to: url
            )
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
