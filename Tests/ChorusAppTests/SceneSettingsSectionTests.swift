import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("設定頁場景區塊")
struct SceneSettingsSectionTests {
    @Test("可新增場景，用同一個 UserDefaults 重開後仍在")
    func createdSceneSurvivesReload() {
        let name = "scene-settings-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let state = AppState(instance: instance)
        let captured = state.automation.captureCurrentScene(named: "閱讀")
        #expect(SceneCreation.validationError(name: "閱讀", existing: state.sceneStore.scenes) == nil)
        let scene = SceneCreation.scene(
            named: "閱讀",
            captured: captured,
            arrangement: .arrangement(.leftRight),
            hideOthers: false
        )
        state.sceneStore.save(scene)

        let reopened = SceneStore(defaults: instance.defaults)
        let saved = reopened.scene(named: "閱讀")
        #expect(saved?.requests.contains {
            $0.action == .arrangeWindows && $0.value == "leftRight"
        } == true)
        #expect(saved?.requests.contains { $0.action == .hideApps } != true)
    }

    @Test("空白名稱與同名都不改既有場景")
    func failedCreateDoesNotOverwrite() {
        let name = "scene-settings-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let state = AppState(instance: instance)
        let original = ControlScene(
            name: "電影",
            requests: [ControlRequest(verb: .set, target: .system, property: .autoBrightness, value: "off")]
        )
        state.sceneStore.save(original)
        let before = state.sceneStore.scenes

        #expect(SceneCreation.validationError(name: "   ", existing: before) == "名稱不能空白")
        #expect(SceneCreation.validationError(name: "電影", existing: before) == "已有同名場景，沒有覆寫")
        #expect(state.sceneStore.scenes == before)

        let reopened = SceneStore(defaults: instance.defaults)
        #expect(reopened.scenes == before)
    }

    @Test("排列與隱藏其他 App 互斥，不會同時寫進場景")
    func arrangementAndHideAreExclusive() {
        let captured = ControlScene(name: "會議", requests: [])
        let arranged = SceneCreation.scene(
            named: "會議",
            captured: captured,
            arrangement: .arrangement(.quarters),
            hideOthers: true
        )
        #expect(arranged.requests.contains { $0.action == .arrangeWindows && $0.value == "quarters" })
        #expect(!arranged.requests.contains { $0.action == .hideApps })

        let hidden = SceneCreation.scene(
            named: "會議",
            captured: captured,
            arrangement: .none,
            hideOthers: true
        )
        #expect(hidden.requests.contains { $0.action == .hideApps && $0.value == "others" })
        #expect(!hidden.requests.contains { $0.action == .arrangeWindows })
    }
}
