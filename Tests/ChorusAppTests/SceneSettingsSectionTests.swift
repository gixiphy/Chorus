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

    @Test("主 App 與內建或外接螢幕能寫進場景，重開後仍能解回")
    func primaryAndDisplayRoundTrip() throws {
        let name = "scene-settings-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let state = AppState(instance: instance)
        let captured = state.automation.captureCurrentScene(named: "閱讀")
        let builtin = SceneCreation.scene(
            named: "閱讀",
            captured: captured,
            arrangement: .arrangement(.leftRight),
            hideOthers: false,
            primaryBundleID: "com.example.editor",
            display: .builtin
        )
        state.sceneStore.save(builtin)

        let external = SceneCreation.scene(
            named: "外接",
            captured: state.automation.captureCurrentScene(named: "外接"),
            arrangement: .auto,
            hideOthers: false,
            primaryBundleID: "com.example.browser",
            display: .uuid("DISPLAY-1")
        )
        state.sceneStore.save(external)

        let reopened = SceneStore(defaults: instance.defaults)
        let savedBuiltin = try #require(reopened.scene(named: "閱讀")?.requests.first { $0.action == .arrangeWindows }?.value)
        let parsedBuiltin = try WindowActionCoding.parseArrange(savedBuiltin)
        #expect(parsedBuiltin.primary == .bundleID("com.example.editor"))
        #expect(parsedBuiltin.display == .builtin)

        let savedExternal = try #require(reopened.scene(named: "外接")?.requests.first { $0.action == .arrangeWindows }?.value)
        let parsedExternal = try WindowActionCoding.parseArrange(savedExternal)
        #expect(parsedExternal.layout == .auto)
        #expect(parsedExternal.primary == .bundleID("com.example.browser"))
        #expect(parsedExternal.display == .uuid("DISPLAY-1"))
    }

    @Test("排列加隱藏清單時兩個動作都在，且隱藏在前")
    func hideListPrecedesArrangement() {
        let scene = SceneCreation.scene(
            named: "工作",
            captured: ControlScene(name: "工作", requests: []),
            arrangement: .arrangement(.leftRight),
            hideOthers: false,
            hiddenBundleIDs: ["com.example.chat", "com.example.mail"]
        )
        let actions = scene.requests.compactMap(\.action)
        #expect(actions == [.hideApps, .arrangeWindows])
        #expect(scene.requests.first?.value == "com.example.chat+com.example.mail")
    }

    @Test("主 App 在隱藏清單時回錯誤，不寫入")
    func primaryCannotAlsoBeHidden() {
        let problem = SceneCreation.selectionError(
            arrangement: .arrangement(.leftRight),
            primaryBundleID: "com.example.editor",
            hiddenBundleIDs: ["com.example.editor"]
        )
        #expect(problem == "主 App 不能同時隱藏")
        #expect(SceneCreation.selectionError(
            arrangement: .arrangement(.leftRight),
            primaryBundleID: "com.example.editor",
            hiddenBundleIDs: ["com.example.chat"]
        ) == nil)
    }

    @Test("沒選排列時，主 App 與螢幕不寫入")
    func primaryAndDisplayOmittedWithoutArrangement() {
        let scene = SceneCreation.scene(
            named: "只隱藏",
            captured: ControlScene(name: "只隱藏", requests: []),
            arrangement: .none,
            hideOthers: false,
            primaryBundleID: "com.example.editor",
            display: .builtin,
            hiddenBundleIDs: ["com.example.chat"]
        )
        #expect(!scene.requests.contains { $0.action == .arrangeWindows })
        #expect(scene.requests.contains { $0.action == .hideApps && $0.value == "com.example.chat" })
        #expect(!scene.requests.contains { ($0.value ?? "").contains("primary=") })
        #expect(!scene.requests.contains { ($0.value ?? "").contains("display=") })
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

    @Test("FU-1 清單字串都緊接在 String(localized: 後面")
    func listedStringsUseLocalized() throws {
        let files = [
            "Chorus/UI/SceneSettingsSection.swift",
            "Chorus/Automation/AutomationExecutor.swift",
            "Chorus/WindowManagement/WindowManager.swift",
        ]
        let source = try files
            .map { try SourceText.withoutComments(SourceText.load(repoRelative: $0)) }
            .joined(separator: "\n")
        let literals = [
            "\"名稱不能空白\"",
            "\"已有同名場景，沒有覆寫\"",
            "\"隱藏失敗\"",
            "\"找不到 App\"",
            "\"略過\"",
            "\"視窗位置與隱藏的 App 無法還原\"",
            "\"\\(app.name)：無法取消隱藏\"",
            "\"\\(record.appName)：超過還原時間\"",
            "\"\\(record.appName)：視窗已關閉或讀不到位置\"",
            "\"\\(record.appName)：場景後位置未知\"",
            "\"\\(record.appName)：已被移動，略過\"",
            "\"\\(record.appName)：還原後位置不符\"",
            "\"\\(record.appName)：原螢幕已移除，已放到目前螢幕\"",
            "\"\\(record.appName)：還原寫入失敗\"",
        ]
        for literal in literals {
            var searchStart = source.startIndex
            var count = 0
            while let range = source.range(of: literal, range: searchStart..<source.endIndex) {
                count += 1
                let prefix = source[..<range.lowerBound]
                #expect(
                    prefix.hasSuffix("String(localized: "),
                    "\(literal) 必須緊接在 String(localized: 後面"
                )
                searchStart = range.upperBound
            }
            #expect(count > 0, "找不到 \(literal)")
        }

        let windowManager = try SourceText.withoutComments(
            SourceText.load(repoRelative: "Chorus/WindowManagement/WindowManager.swift")
        )
        #expect(windowManager.contains("reason: \"已被移動，略過\""))
        #expect(!windowManager.contains("reason: String(localized: \"已被移動，略過\")"))
    }

    @Test("13 個排列名稱與 WindowCommand.title 一致且不重複")
    func arrangementTitlesMatchWindowCommand() {
        #expect(WindowArrangement.allCases.count == 13)
        var titles: [String] = []
        for arrangement in WindowArrangement.allCases {
            let command = WindowCommand.allCases.first { $0.arrangement == arrangement }
            #expect(command != nil)
            let title = SceneCreation.title(for: arrangement)
            #expect(title == command?.title)
            titles.append(title)
        }
        #expect(Set(titles).count == 13)
        #expect(titles.count == 13)
    }
}
