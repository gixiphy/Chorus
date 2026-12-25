import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("場景逐筆解碼")
struct SceneStoreDecodeTests {
    @Test("好、壞、好三筆：好的仍在且原文另存")
    func keepsGoodScenesAndStashesBad() throws {
        let defaults = UserDefaults(suiteName: "scene-decode-\(UUID().uuidString)")!
        let goodA = ControlScene(name: "甲", requests: [])
        let goodB = ControlScene(name: "乙", requests: [])
        let encoder = JSONEncoder()
        let a = try JSONSerialization.jsonObject(with: encoder.encode(goodA))
        let b = try JSONSerialization.jsonObject(with: encoder.encode(goodB))
        let bad: [String: Any] = [
            "name": "壞",
            "requests": [["verb": "perform", "action": "notARealAction"]],
        ]
        let data = try JSONSerialization.data(withJSONObject: [a, bad, b])
        defaults.set(data, forKey: "chorus.automation.scenes")

        let store = SceneStore(defaults: defaults)
        #expect(store.scenes.map(\.name) == ["甲", "乙"])
        let unreadable = defaults.stringArray(forKey: SceneStore.unreadableKey) ?? []
        #expect(!unreadable.isEmpty)
        #expect(unreadable.contains { $0.contains("壞") || $0.contains("notARealAction") })

        let reopened = SceneStore(defaults: defaults)
        #expect(reopened.scenes.map(\.name) == ["甲", "乙"])
        let again = defaults.stringArray(forKey: SceneStore.unreadableKey) ?? []
        #expect(again == unreadable)
    }

    @Test("整份損壞也另存，不覆寫成空清單")
    func wholeBlobCorruptionIsStashed() {
        let defaults = UserDefaults(suiteName: "scene-corrupt-\(UUID().uuidString)")!
        let original = Data("這不是陣列".utf8)
        defaults.set(original, forKey: "chorus.automation.scenes")

        let store = SceneStore(defaults: defaults)
        #expect(store.scenes.isEmpty)
        let unreadable = defaults.stringArray(forKey: SceneStore.unreadableKey) ?? []
        #expect(unreadable.contains("這不是陣列"))
        #expect(defaults.data(forKey: "chorus.automation.scenes") == original)
    }
}
