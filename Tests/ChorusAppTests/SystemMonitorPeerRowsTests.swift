import AppKit
import ChorusCore
import Testing
@testable import Chorus

@Suite("SystemMonitorPeerRows")
@MainActor
struct SystemMonitorPeerRowsTests {
    @Test("peerSummaryGlyphMatchesStatusRenderer()")
    func peerSummaryGlyphMatchesStatusRenderer() throws {
        SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
        let summary = SystemSummary(
            sampledAt: Date(),
            cpu: 26,
            gpu: 31,
            memoryUsedPercent: 80,
            diskUsedPercent: 76,
            networkDown: 51_000,
            networkUp: 16_000,
            batteryPercent: 91,
            isCharging: false,
            thermal: .nominal
        )
        let columns = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
        #expect(columns.count == 4)
        for column in columns {
            let rings = try #require(column.rings)
            let group = try #require(column.group)
            let before = SystemMonitorStatusGlyphRenderer.renderCountForTesting
            let image = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: group,
                rings: rings,
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            #expect(image.size.width == SystemMonitorStatusGlyphRenderer.combinedSide)
            #expect(image.size.height == SystemMonitorStatusGlyphRenderer.combinedSide)
            #expect(SystemMonitorStatusGlyphRenderer.renderCountForTesting == before + 1)
            switch group {
            case .cpuGPU, .memoryDisk:
                #expect(image.isTemplate)
            case .networkWiFi, .batteryThermal:
                #expect(!image.isTemplate)
            }
        }
        // Battery/thermal uses the same absolute palette as the local status item
        // (menu-bar primary + thermal accent) — not a separate orange/gray set.
        let battery = columns[3]
        let dark = SystemMonitorStatusGlyphRenderer.image(for: .init(
            group: .batteryThermal,
            rings: try #require(battery.rings),
            ring: .default,
            appearance: .dark,
            scale: 2
        ))
        let light = SystemMonitorStatusGlyphRenderer.image(for: .init(
            group: .batteryThermal,
            rings: try #require(battery.rings),
            ring: .default,
            appearance: .light,
            scale: 2
        ))
        #expect(dark.size == light.size)
        #expect(!dark.isTemplate && !light.isTemplate)
    }

    @Test("peerSummaryNetworkHasNoArrowGlyphs()")
    func peerSummaryNetworkHasNoArrowGlyphs() {
        let summary = SystemSummary(
            sampledAt: Date(),
            networkDown: 51_000,
            networkUp: 16_000
        )
        let network = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)[2]
        #expect(network.value == "51 KB/s")
        #expect(network.secondaryValue == "16 KB/s")
        #expect(!network.value.contains("↓"))
        #expect(!(network.secondaryValue ?? "").contains("↑"))
        #expect(network.pair?.down == "51 KB/s")
        #expect(network.pair?.up == "16 KB/s")
    }
}
