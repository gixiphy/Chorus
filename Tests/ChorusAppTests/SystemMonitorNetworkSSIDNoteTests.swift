import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SystemMonitorNetworkSSIDNote")
@MainActor
struct SystemMonitorNetworkSSIDNoteTests {
    private let omittedSSIDNote = "不顯示網路名稱（需要定位權限，Chorus 不讀）"

    @Test("network panel omits SSID note while keeping rate and Wi-Fi rows")
    func networkPanelOmitsSSIDNoteWhileKeepingRateAndWiFiRows() async throws {
        let extendedSource = try SourceText.load(
            repoRelative: "Chorus/UI/SystemMonitorExtendedRows.swift"
        )
        let plainTextSource = try SourceText.load(
            repoRelative: "Packages/ChorusCore/Sources/ChorusCore/SystemMonitorPlainText.swift"
        )
        let detailSource = try SourceText.load(
            repoRelative: "Chorus/UI/SystemMonitorDetailView.swift"
        )
        let activeExtended = SourceText.withoutComments(extendedSource)
        let activePlainText = SourceText.withoutComments(plainTextSource)
        let activeDetail = SourceText.withoutComments(detailSource)

        #expect(!activeExtended.contains(omittedSSIDNote))
        #expect(!activeExtended.contains("wifiSSIDOmitted"))
        #expect(!activePlainText.contains(omittedSSIDNote))
        #expect(!activePlainText.contains("wifiSSIDOmitted"))
        #expect(!activeDetail.contains(omittedSSIDNote))

        // Keep download / upload / interface / Wi-Fi signal copy intact.
        #expect(activeDetail.contains("SystemMonitorDetailStrings.networkDownload"))
        #expect(activeDetail.contains("SystemMonitorDetailStrings.networkUpload"))
        #expect(activeDetail.contains("detailRow(\"主要介面\""))
        #expect(activeExtended.contains("SystemMonitorDetailStrings.networkSignal"))
        #expect(activeExtended.contains("dBm"))
        #expect(activeExtended.contains("ch "))
        #expect(activeExtended.contains("Mbps"))

        let snapshot = SystemMonitorSnapshot(
            network: NetworkRate(downBytesPerSecond: 2_400_000, upBytesPerSecond: 340_000),
            wifi: WiFiSignal(
                rssi: -55,
                noise: -90,
                channel: 36,
                band: "5 GHz",
                txRateMbps: 600
            ),
            primaryInterface: "en0"
        )
        let detailView = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.network, .wifiSignal],
            snapshot: snapshot,
            panelExpanded: .constant([.network]),
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: true,
            maxScrollHeight: 900
        )
        let hosting = NSHostingView(rootView: detailView)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 900)
        )
        defer { window.close() }

        var down: String?
        var up: String?
        for _ in 0..<80 {
            hosting.layoutSubtreeIfNeeded()
            window.layoutIfNeeded()
            down = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-下行",
                in: hosting
            )
            up = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-上行",
                in: hosting
            )
            if down != nil, up != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }

        let texts = AccessibilityRenderProbe.texts(in: hosting)
        let drawn = AccessibilityRenderProbe.textFieldStrings(in: hosting)
        #expect(!texts.contains(where: { $0.contains(omittedSSIDNote) }))
        #expect(!drawn.contains(where: { $0.contains(omittedSSIDNote) }))
        #expect(!AccessibilityRenderProbe.containsText(omittedSSIDNote, in: hosting))

        let resolvedDown = try #require(down)
        let resolvedUp = try #require(up)
        #expect(!resolvedDown.isEmpty)
        #expect(!resolvedUp.isEmpty)
    }
}
