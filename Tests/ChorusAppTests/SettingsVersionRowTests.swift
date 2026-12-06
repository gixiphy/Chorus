import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@MainActor
@Suite("SettingsVersionRow")
struct SettingsVersionRowTests {
    @Test("VR-1 Bundle.main exposes ChorusBuildTag wiring")
    func vr1BuildTagWiring() {
        let info = Bundle.main.infoDictionary
        #expect(info?["ChorusBuildTag"] is String)
        let expected = ProcessInfo.processInfo.environment["CHORUS_EXPECT_BUILD_TAG"]
        let tag = SettingsVersionRow.buildTag(for: .main)
        if let expected, !expected.isEmpty {
            #expect(tag == expected)
            #expect(SettingsVersionRow.displayText(for: .main).contains("測試版 \(expected)"))
        } else {
            #expect(tag == nil)
            #expect(!SettingsVersionRow.displayText(for: .main).contains("測試版"))
        }
    }

    @Test(
        "VR-2 candidate app version row",
        .enabled(if: ProcessInfo.processInfo.environment["CHORUS_CANDIDATE_APP"] != nil)
    )
    func vr2CandidateVersionRow() throws {
        let path = try #require(ProcessInfo.processInfo.environment["CHORUS_CANDIDATE_APP"])
        let out = try #require(ProcessInfo.processInfo.environment["CHORUS_VR_OUT"])
        let outURL = URL(fileURLWithPath: out, isDirectory: true)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let bundle = try #require(Bundle(url: URL(fileURLWithPath: path)))
        #expect(SettingsVersionRow.displayText(for: bundle) == "1.16.1 (build 170) · 測試版 stats-color-t1")

        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let hosting = NSHostingView(rootView: SettingsVersionRow(bundle: bundle).frame(width: 420, height: 40))
            hosting.appearance = NSAppearance(named: appearance)
            let window = AccessibilityRenderProbe.attachToWindow(
                hosting,
                size: CGSize(width: 420, height: 40)
            )
            defer { window.close() }
            for _ in 0..<20 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                hosting.layoutSubtreeIfNeeded()
            }
            let axValue = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "settings-version-value",
                in: hosting
            )
            #expect(axValue?.contains("測試版 stats-color-t1") == true)

            let image = SystemMonitorStyleFixtures.imageFromView(hosting)
            try SystemMonitorStyleFixtures.writePNG(
                image,
                to: outURL.appendingPathComponent("version-row-candidate-\(name).png")
            )
        }
    }

    @Test("VR-3 formal path has no test tag")
    func vr3FormalPathNoTag() {
        let text = SettingsVersionRow.displayText(for: .main)
        #expect(!text.contains("測試版"))
        #expect(SettingsVersionRow.buildTag(for: .main) == nil || ProcessInfo.processInfo.environment["CHORUS_EXPECT_BUILD_TAG"] != nil)
        if ProcessInfo.processInfo.environment["CHORUS_EXPECT_BUILD_TAG"] == nil {
            let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
            #expect(text == "\(short) (build \(build))")

            let hosting = NSHostingView(
                rootView: Form { SettingsVersionRow(bundle: .main) }.frame(width: 480, height: 80)
            )
            let window = AccessibilityRenderProbe.attachToWindow(
                hosting,
                size: CGSize(width: 480, height: 80)
            )
            defer { window.close() }
            for _ in 0..<20 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                hosting.layoutSubtreeIfNeeded()
            }
            let expected = "\(short) (build \(build))"
            #expect(SettingsVersionRow.displayText(for: .main) == expected)
            let axValue = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "settings-version-value",
                in: hosting
            )
            #expect(axValue == expected)
            #expect(axValue?.contains("測試版") != true)
        }
    }
}
