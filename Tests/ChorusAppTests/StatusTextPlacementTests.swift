import AppKit
import Testing
@testable import Chorus

@Suite("StatusTextPlacement")
struct StatusTextPlacementTests {
    @Test("Text baselines are whole points for every status-item font")
    func baselinesAreWholePoints() {
        for height in [11.0, 12.0, 14.0, 16.0, 24.0, 32.0] as [CGFloat] {
            for (size, weight) in [
                (8.0, NSFont.Weight.regular), (9, .medium), (9, .regular),
                (10, .semibold), (11, .medium), (12, .medium),
            ] as [(CGFloat, NSFont.Weight)] {
                let b = StatusTextPlacement.centredBaseline(fontSize: size, weight: weight, in: height)
                #expect(b.truncatingRemainder(dividingBy: 1) == 0)
            }
            for b in StatusTextPlacement.stackedBaselines([(8, .regular), (11, .medium)], in: height) {
                #expect(b.truncatingRemainder(dividingBy: 1) == 0)
            }
        }
    }
}
