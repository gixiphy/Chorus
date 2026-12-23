import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("執行器視窗動作", .serialized)
struct AutomationExecutorWindowActionTests {
    @Test("三個動作經 JSON 往返後回結構化結果")
    func jsonRoundTripStructuredResults() async throws {
        let fixture = makeFixture()
        let arrange = try await executeJSON(fixture, action: "arrangeWindows", value: "leftRight")
        #expect(arrange.ok)
        #expect(arrange.results?.first?.property == "arrangeWindows")
        #expect(fixture.fake.setFrameLog.count == 2)

        let hide = try await executeJSON(fixture, action: "hideApps", value: "others")
        #expect(hide.ok)
        #expect(hide.results?.first?.property == "hideApps")
        #expect(fixture.hidden == [30])

        let restore = try await executeJSON(fixture, action: "restoreWindows", value: "last")
        #expect(restore.ok)
        #expect(restore.results?.first?.property == "restoreWindows")
    }

    @Test("未啟用、未授權、沒有視窗、沒有還原紀錄都回 unsupported")
    func explicitFailures() async {
        let fixture = makeFixture()
        fixture.state.settings.windowArrangementEnabled = false
        let disabled = await fixture.state.automation.executeAsync(request(.arrangeWindows, "leftRight"))
        #expect(disabled.error?.code == "unsupported")
        #expect(disabled.error?.message.contains("未啟用") == true)

        fixture.state.settings.windowArrangementEnabled = true
        fixture.fake.permissionRevoked = true
        let permission = await fixture.state.automation.executeAsync(request(.arrangeWindows, "leftRight"))
        #expect(permission.error?.code == "unsupported")
        #expect(permission.error?.message.contains("輔助使用") == true)

        fixture.fake.permissionRevoked = false
        fixture.fake.focusedToken = nil
        let missing = await fixture.state.automation.executeAsync(request(.arrangeWindows, "leftRight"))
        #expect(missing.error?.code == "unsupported")
        #expect(missing.error?.message.contains("沒有可排列") == true)

        fixture.fake.focusedToken = "w1"
        let noRestore = await fixture.state.automation.executeAsync(request(.restoreWindows, "last"))
        #expect(noRestore.error?.code == "unsupported")
        #expect(noRestore.error?.message.contains("沒有可還原") == true)
    }

    @Test("找不到螢幕或 App 回 targetNotFound")
    func missingTargets() async {
        let fixture = makeFixture()
        let display = await fixture.state.automation.executeAsync(
            request(.arrangeWindows, "leftRight,display=missing")
        )
        #expect(display.error?.code == "targetNotFound")
        #expect(display.error?.hint?.contains("可用") == true)

        let app = await fixture.state.automation.executeAsync(
            request(.arrangeWindows, "leftRight,primary=com.example.missing")
        )
        #expect(app.error?.code == "targetNotFound")
    }

    @Test("peer 不存在、離線、已連線都在解析前 unsupported")
    func peerAlwaysUnsupported() async {
        let fixture = makeFixture()
        let missing = ControlRequest(
            verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows, peer: "nobody"
        )
        let missingResponse = await fixture.state.automation.executeAsync(missing)
        #expect(missingResponse.error?.code == "unsupported")

        fixture.state.pairedPeers.add(
            PairedPeer(peerID: "peer-1", deviceName: "Studio", pairedAt: Date()),
            psk: Data([1, 2, 3])
        )
        let offline = ControlRequest(
            verb: .perform, target: .system, value: "leftRight,foo=1", action: .arrangeWindows, peer: "Studio"
        )
        let offlineResponse = await fixture.state.automation.executeAsync(offline)
        #expect(offlineResponse.error?.code == "unsupported")

        fixture.state.automation.debugPeerConnectedOverride["peer-1"] = true
        let connected = ControlRequest(
            verb: .perform, target: .system, value: "others", action: .hideApps, peer: "Studio"
        )
        let connectedResponse = await fixture.state.automation.executeAsync(connected)
        #expect(connectedResponse.error?.code == "unsupported")
        #expect(fixture.fake.setFrameLog.isEmpty)
        #expect(fixture.hidden.isEmpty)
    }

    @Test("混合場景可執行視窗動作，巢狀 runScene 仍略過，且不顯示預覽")
    func sceneRunsWindowActionsWithoutPreview() async {
        let fixture = makeFixture()
        fixture.state.sceneStore.save(ControlScene(name: "排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "工作", action: .runScene),
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
            ControlRequest(verb: .perform, target: .system, value: "com.example.other", action: .hideApps),
        ]))

        let response = await fixture.state.automation.executeAsync(request(.runScene, "排列"))
        #expect(response.ok)
        #expect(response.results?.contains { $0.property == "skipped" } == true)
        #expect(response.results?.contains { $0.property == "arrangeWindows" } == true)
        #expect(response.results?.contains { $0.property == "hideApps" } == true)
        #expect(fixture.fake.setFrameLog.isEmpty == false)
        #expect(fixture.hidden == [30])
        #expect(fixture.manager.arrangementPreview == nil)
    }

    @Test("視窗動作排在 trialDisplayMode 之後時一般與限時場景都預檢失敗")
    func windowActionAfterTrialRejected() async {
        let fixture = makeFixture()
        let requests = [
            ControlRequest(verb: .perform, target: .system, value: "1920x1080", action: .trialDisplayMode),
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]
        fixture.state.sceneStore.save(ControlScene(name: "順序", requests: requests))

        let normal = await fixture.state.automation.executeAsync(request(.runScene, "順序"))
        #expect(normal.error?.code == "badValue")
        #expect(fixture.fake.setFrameLog.isEmpty)

        fixture.state.sceneStore.save(ControlScene(name: "先跑", requests: [
            ControlRequest(verb: .set, target: .system, property: .autoBrightness, value: "off"),
        ]))
        let started = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "先跑", action: .runScene, duration: "30s")
        )
        #expect(started.ok)
        #expect(fixture.state.focus.session?.sceneName == "先跑")

        let timed = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "順序", action: .runScene, duration: "30s")
        )
        #expect(timed.error?.code == "badValue")
        #expect(fixture.state.focus.session?.sceneName == "先跑")
        #expect(fixture.fake.setFrameLog.isEmpty)
        fixture.state.focus.end(reason: .manual)
    }

    @Test("限時場景內帶 peer 的視窗動作不查詢 peer")
    func timedScenePeerWindowActionDoesNotQuery() async {
        let fixture = makeFixture()
        fixture.state.pairedPeers.add(
            PairedPeer(peerID: "peer-1", deviceName: "Studio", pairedAt: Date()),
            psk: Data([1])
        )
        fixture.state.automation.debugPeerConnectedOverride["peer-1"] = true
        fixture.state.sceneStore.save(ControlScene(name: "遠端視窗", requests: [
            ControlRequest(
                verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows, peer: "Studio"
            ),
        ]))

        let started = Date()
        let response = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "遠端視窗", action: .runScene, duration: "20s")
        )
        #expect(Date().timeIntervalSince(started) < 0.8)
        #expect(response.ok)
        #expect(response.results?.contains { $0.property == "error" } == true)
        #expect(fixture.fake.setFrameLog.isEmpty)
        fixture.state.focus.end(reason: .manual)
    }

    private func executeJSON(
        _ fixture: Fixture,
        action: String,
        value: String
    ) async throws -> ControlResponse {
        let payload = ControlRequest(verb: .perform, target: .system, value: value, action: ControlAction(rawValue: action))
        let data = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(ControlRequest.self, from: data)
        let response = await fixture.state.automation.executeAsync(decoded)
        let encoded = try JSONEncoder().encode(response)
        return try JSONDecoder().decode(ControlResponse.self, from: encoded)
    }

    private func request(_ action: ControlAction, _ value: String) -> ControlRequest {
        ControlRequest(verb: .perform, target: .system, value: value, action: action)
    }

    private func makeFixture() -> Fixture {
        let name = "win-action-\(UUID().uuidString)"
        let state = AppState(instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"]))
        state.settings.windowArrangementEnabled = true
        state.settings.windowArrangementGap = 8
        let windows: [String: FakeWindowBackend.Window] = [
            "w1": .init(
                ref: WindowRef(token: "w1", pid: 101, bundleID: "com.example.w1", appName: "Safari"),
                frame: LayoutRect(x: 40, y: 40, width: 500, height: 400)
            ),
            "w2": .init(
                ref: WindowRef(token: "w2", pid: 102, bundleID: "com.example.w2", appName: "Finder"),
                frame: LayoutRect(x: 80, y: 60, width: 500, height: 400)
            ),
        ]
        let fake = FakeWindowBackend(windows: windows, focusedToken: "w1", zOrder: ["w2"])
        let hidden = HiddenBox()
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let manager = WindowManager(
            settings: state.settings,
            worker: fake,
            captureTopology: { generation in
                ScreenTopology(
                    generation: generation,
                    screens: [
                        .init(
                            displayUUID: "A",
                            displayID: 1,
                            name: "Main",
                            frame: visible,
                            visibleFrame: visible,
                            isLandscape: true
                        ),
                    ],
                    primaryHeight: 900
                )
            },
            now: { 100 },
            pidForBundleID: { bundleID in
                fake.windows.values.first { $0.ref.bundleID == bundleID }?.ref.pid
            },
            isBuiltinDisplay: { $0 == 1 },
            listRunningApps: {
                [
                    .init(pid: 10, bundleID: "com.example.front", name: "Front", isHidden: false, isRegular: true),
                    .init(pid: 30, bundleID: "com.example.other", name: "Other", isHidden: false, isRegular: true),
                ]
            },
            hideRunningApp: { pid in
                hidden.pids.append(pid)
                return true
            },
            frontmostBundleID: { "com.example.front" }
        )
        state.automation.windowManager = manager
        return Fixture(state: state, manager: manager, fake: fake, hiddenBox: hidden)
    }
}

@MainActor
private struct Fixture {
    let state: AppState
    let manager: WindowManager
    let fake: FakeWindowBackend
    let hiddenBox: HiddenBox

    var hidden: [pid_t] { hiddenBox.pids }
}

private final class HiddenBox: @unchecked Sendable {
    var pids: [pid_t] = []
}
