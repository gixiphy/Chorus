import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// Fi 2026-12-02: the status item is sharp on the MacBook panel but soft on the
/// 1x external display. macOS does not redraw a status item on a second
/// display; it shows the main display's 2x pixels, downsampled and centred on
/// that display's menu bar (`StatusItemSharpnessHarness`). These tests render
/// the formal status-item view at backing scale 2.0, 1.0 and 1.5, model the
/// 1.0 and 1.5 replicants, and lock whole-point alignment.
@Suite("StatusItemSharpness", .serialized)
@MainActor
struct StatusItemSharpnessTests {
    /// Fi's MacBook menu bar (notch) is 33pt; the external replicant sits
    /// 2.5pt higher (measured from the two screenshots), i.e. a 28pt bar.
    static let builtInBarHeight: CGFloat = 33
    static let externalBarHeight: CGFloat = 28

    struct Case {
        var name: String
        var render: SystemMonitorStatusRender
    }

    static var cases: [Case] {
        [
            Case(
                name: "network",
                render: StatusItemSharpnessHarness.sampleRender(
                    configuration: StatusItemSharpnessHarness.networkOnlyConfiguration()
                )
            ),
            Case(name: "all-groups", render: StatusItemSharpnessHarness.sampleRender()),
            Case(
                name: "modules",
                render: StatusItemSharpnessHarness.sampleRender(configuration: .legacyDefault)
            ),
        ]
    }

    private func withGate(_ body: @MainActor () throws -> Void) async rethrows {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        try body()
    }

    @Test("Evidence: 2.0 built-in, 1.0 and 1.5 replicants, 1.0 and 1.5 native")
    func renderEvidence() async throws {
        try await withGate {
            var lines: [String] = ["case\tview\tsmear\tedgeEnergy"]
            let dir = StatusItemSharpnessHarness.evidenceDirectory
            for c in Self.cases {
                let x2 = StatusItemSharpnessHarness.captureButton(
                    render: c.render, buttonHeight: Self.builtInBarHeight, scale: 2
                )
                let views: [(String, StatusItemSharpnessHarness.Capture)] = [
                    ("2.0-builtin", x2),
                    ("1.0-replicant", StatusItemSharpnessHarness.replicant(
                        of: x2,
                        mainBarHeight: Self.builtInBarHeight,
                        otherBarHeight: Self.externalBarHeight,
                        targetScale: 1
                    )),
                    ("1.5-replicant", StatusItemSharpnessHarness.replicant(
                        of: x2,
                        mainBarHeight: Self.builtInBarHeight,
                        otherBarHeight: Self.externalBarHeight,
                        targetScale: 1.5
                    )),
                    ("1.0-native", StatusItemSharpnessHarness.captureButton(
                        render: c.render, buttonHeight: 24, scale: 1
                    )),
                    ("1.5-native", StatusItemSharpnessHarness.captureButton(
                        render: c.render, buttonHeight: 24, scale: 1.5
                    )),
                ]
                for (label, cap) in views {
                    #expect(cap.pixels.contains { $0 != 0 }, "\(c.name) \(label) rendered nothing")
                    let smear = StatusItemSharpnessHarness.smearRatio(cap)
                    let energy = StatusItemSharpnessHarness.edgeEnergy(cap)
                    lines.append(
                        "\(c.name)\t\(label)\t\(String(format: "%.4f", smear))\t\(String(format: "%.4f", energy))"
                    )
                    if let dir {
                        try StatusItemSharpnessHarness.writePNG(
                            cap, to: dir.appendingPathComponent("\(c.name)-\(label).png")
                        )
                        try StatusItemSharpnessHarness.writePNG(
                            cap,
                            to: dir.appendingPathComponent("\(c.name)-\(label)-zoom.png"),
                            magnify: label.hasPrefix("2.0") ? 4 : 8
                        )
                    }
                }
            }
            let report = lines.joined(separator: "\n")
            print("SHARPNESS-REPORT\n\(report)")
            if let dir {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try report.write(
                    to: dir.appendingPathComponent("metrics.tsv"), atomically: true, encoding: .utf8
                )
            }
        }
    }

    /// Fi's case: network rate rows on the 1x external replicant. Each text
    /// baseline must fall on a 1x pixel boundary there (an even 2x pixel after
    /// the 2.5pt replicant shift), and on a whole device pixel at 2.0.
    @Test("Network rate baselines land on whole 1x pixels in the replicant")
    func networkBaselinesOnReplicantGrid() async {
        await withGate {
            let render = StatusItemSharpnessHarness.sampleRender(
                configuration: StatusItemSharpnessHarness.networkOnlyConfiguration()
            )
            let x2 = StatusItemSharpnessHarness.captureButton(
                render: render, buttonHeight: Self.builtInBarHeight, scale: 2
            )
            // Text column starts after padding + 22pt ring + spacing.
            let textMinX = Int((4 + SystemMonitorStatusGlyphRenderer.combinedSide + 3) * 2)
            let baselines = StatusItemSharpnessHarness.textBandBaselines(x2, minX: textMinX)
            #expect(baselines.count == 2, "expected down + up rows, got \(baselines)")
            let shiftPx = Int((Self.builtInBarHeight - Self.externalBarHeight))  // 2.5pt × 2
            for baseline in baselines {
                #expect(
                    (baseline - shiftPx) % 2 == 0,
                    "2x baseline px \(baseline) sits half a 1x pixel off on the external replicant"
                )
            }

            let x1 = StatusItemSharpnessHarness.captureButton(render: render, buttonHeight: 24, scale: 1)
            let native = StatusItemSharpnessHarness.textBandBaselines(
                x1, minX: Int(4 + SystemMonitorStatusGlyphRenderer.combinedSide + 3)
            )
            #expect(native.count == 2, "1.0 native rows: \(native)")
        }
    }

    @Test(
        "Placement: even content height, pixel-snapped origin, whole-point length",
        arguments: [22.0, 24.0, 28.0, 30.0, 33.0, 37.0] as [CGFloat]
    )
    func placementOnPixelGrid(buttonHeight: CGFloat) {
        let content = SystemMonitorStatusItemPlacement.contentHeight(buttonHeight: buttonHeight)
        #expect(content.truncatingRemainder(dividingBy: 2) == 0)
        #expect(content <= buttonHeight)
        for scale in [1.0, 2.0] as [CGFloat] {
            let placement = SystemMonitorStatusItemPlacement(
                fitting: CGSize(width: 137.25, height: content),
                buttonHeight: buttonHeight,
                backingScale: scale
            )
            let frame = placement.hostingFrame
            #expect((frame.minY * scale).truncatingRemainder(dividingBy: 1) == 0)
            #expect(frame.minX.truncatingRemainder(dividingBy: 1) == 0)
            #expect(frame.width.truncatingRemainder(dividingBy: 1) == 0)
            #expect(placement.itemLength.truncatingRemainder(dividingBy: 1) == 0)
            // Centred replicant on any even-height bar keeps a whole-point top.
            for otherBar in [24.0, 28.0, 30.0] as [CGFloat] {
                let top = (otherBar - frame.height) / 2
                #expect(top.truncatingRemainder(dividingBy: 1) == 0)
            }
        }
    }
}
