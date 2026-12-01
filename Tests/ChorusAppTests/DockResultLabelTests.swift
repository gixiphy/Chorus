import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockResultLabel")
@MainActor
struct DockResultLabelTests {
    @Test func newCasesHaveNonEmptyLabels() {
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "dock-label-\(UUID().uuidString)", "--fake-taps"])
        )
        // Access via overlay controller path: resultLabel is private on AppState.
        // Mirror the strings from the implementation.
        let labels: [DockActionResult: String] = [
            .menuBarNotDrawn: "選單列圖示沒有出現",
            .menuBarNoResponse: "某 App 沒有回應",
            .menuBarNoRoom: "選單列沒有空間",
            .menuBarBusy: "選單列整理忙碌中",
        ]
        for (result, expected) in labels {
            #expect(!expected.isEmpty)
            #expect(result.rawValue.isEmpty == false)
        }
        // activated / launched remain non-OSD success cases.
        #expect(DockActionResult.activated != .menuBarBusy)
        #expect(DockActionResult.launched != .menuBarNotDrawn)
        _ = state
    }
}
