import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("視窗場景日誌", .serialized)
struct WindowSceneJournalTests {
    @Test("先排到 B，限時場景排到 C，結束後回到 B")
    func restoresSceneStartNotOriginal() async {
        let fixture = makeFixture()
        let original = fixture.fake.windows["w1"]!.frame
        fixture.manager.apply(.leftHalf, source: .shortcut)
        let positionB = fixture.fake.windows["w1"]!.frame
        #expect(positionB != original)

        fixture.state.sceneStore.save(ControlScene(name: "排到四分", requests: [
            ControlRequest(verb: .perform, target: .system, value: "quarters", action: .arrangeWindows),
        ]))
        let started = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "排到四分", action: .runScene, duration: "30s")
        )
        #expect(started.ok)
        let positionC = fixture.fake.windows["w1"]!.frame
        #expect(positionC != positionB)

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.fake.windows["w1"]?.frame == positionB)
        #expect(fixture.fake.windows["w1"]?.frame != original)
        #expect(fixture.state.focus.lastOutcome?.failed.isEmpty == true)
    }

    @Test("使用者移動的視窗不寫回，並列入 failed")
    func userMovedWindowSkipped() async {
        let fixture = makeFixture()
        fixture.state.sceneStore.save(ControlScene(name: "排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "排列", action: .runScene, duration: "30s")
        )
        fixture.fake.windows["w1"]?.frame.x += 40
        let moved = fixture.fake.windows["w1"]!.frame
        let w1Writes = fixture.fake.setFrameLog.filter { $0.token == "w1" }.count

        fixture.state.focus.end(reason: .manual)

        #expect(fixture.fake.windows["w1"]?.frame == moved)
        #expect(fixture.fake.setFrameLog.filter { $0.token == "w1" }.count == w1Writes)
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("已被移動") } == true)
    }

    @Test("限時場景隱藏加排列結束後，視窗回原位，且只取消隱藏本場景隱藏的 App")
    func hideAndArrangeRestoresOnlySceneHiddenApps() async {
        let fixture = makeFixture(alreadyHidden: true, listedWindowApps: true)
        let originalW1 = fixture.fake.windows["w1"]!.frame
        let originalW2 = fixture.fake.windows["w2"]!.frame
        fixture.state.sceneStore.save(ControlScene(name: "隱藏排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "com.example.w2", action: .hideApps),
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        let started = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "隱藏排列", action: .runScene, duration: "30s")
        )
        #expect(started.ok)
        #expect(fixture.hidden == [102])
        #expect(fixture.fake.windows["w1"]?.frame != originalW1)
        #expect(fixture.fake.windows["w2"]?.frame == originalW2)

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.fake.windows["w1"]?.frame == originalW1)
        #expect(fixture.fake.windows["w2"]?.frame == originalW2)
        #expect(fixture.unhidden == [102])
        #expect(!fixture.unhidden.contains(20))
    }

    @Test("原本就隱藏的 App 不會被取消隱藏")
    func alreadyHiddenStaysHidden() async {
        let fixture = makeFixture(alreadyHidden: true)
        fixture.state.sceneStore.save(ControlScene(name: "隱藏", requests: [
            ControlRequest(verb: .perform, target: .system, value: "others", action: .hideApps),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "隱藏", action: .runScene, duration: "30s")
        )
        #expect(fixture.hidden == [30])
        #expect(!fixture.hidden.contains(20))

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.unhidden == [30])
        #expect(!fixture.unhidden.contains(20))
    }

    @Test("換一個 WindowManager 後明列無法還原")
    func missingJournalAfterRestart() async {
        let fixture = makeFixture()
        fixture.state.sceneStore.save(ControlScene(name: "排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "排列", action: .runScene, duration: "30s")
        )
        let replacement = WindowManager(
            settings: fixture.state.settings,
            worker: fixture.fake,
            captureTopology: fixture.managerCapture,
            now: { 100 }
        )
        fixture.state.automation.windowManager = replacement

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.state.focus.lastOutcome?.failed.contains("視窗位置與隱藏的 App 無法還原") == true)
        #expect(fixture.state.focus.lastOutcome?.restored == 0)
    }

    @Test("場景內 restoreWindows 之後 original 仍在")
    func restoreInsideSceneKeepsOriginal() async {
        let fixture = makeFixture()
        let original = fixture.fake.windows["w1"]!.frame
        fixture.manager.arrange(.leftRight, source: .shortcut)
        fixture.state.sceneStore.save(ControlScene(name: "還原群組", requests: [
            ControlRequest(verb: .perform, target: .system, value: "group", action: .restoreWindows),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "還原群組", action: .runScene, duration: "30s")
        )
        fixture.state.focus.end(reason: .manual)

        fixture.fake.focusedToken = "w1"
        fixture.manager.restoreLast(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == original)
    }

    @Test("一般 runScene 不開日誌")
    func normalSceneDoesNotOpenJournal() async {
        let fixture = makeFixture()
        fixture.state.sceneStore.save(ControlScene(name: "一般", requests: [
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        let response = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "一般", action: .runScene)
        )
        #expect(response.ok)
        #expect(fixture.manager.debugSceneJournalCount == 0)
    }

    @Test("場景內還原群組時，使用者移動過的視窗 original 仍在")
    func userMovedRestoreInsideSceneKeepsOriginal() async {
        let fixture = makeFixture()
        let original = fixture.fake.windows["w1"]!.frame
        fixture.manager.arrange(.leftRight, source: .shortcut)
        fixture.fake.windows["w1"]?.frame.x += 40
        let writesBeforeScene = fixture.fake.setFrameLog.filter { $0.token == "w1" }.count

        fixture.state.sceneStore.save(ControlScene(name: "還原群組", requests: [
            ControlRequest(verb: .perform, target: .system, value: "group", action: .restoreWindows),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "還原群組", action: .runScene, duration: "30s")
        )
        #expect(fixture.fake.setFrameLog.filter { $0.token == "w1" }.count == writesBeforeScene)

        fixture.state.focus.end(reason: .manual)
        fixture.fake.focusedToken = "w1"
        fixture.manager.restoreLast(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == original)
    }

    @Test("還原寫入失敗時保留紀錄")
    func failedJournalRestoreKeepsRecord() async {
        let fixture = makeFixture()
        let original = fixture.fake.windows["w1"]!.frame
        fixture.state.sceneStore.save(ControlScene(name: "排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "排列", action: .runScene, duration: "30s")
        )
        fixture.fake.setFrameFailures["w1"] = [.unsupported]

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.fake.windows["w1"]?.frame != original)
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("還原寫入失敗") } == true)

        fixture.fake.focusedToken = "w1"
        fixture.manager.restoreLast(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == original)
    }

    @Test("0.8 秒上限只在結束 App 時生效")
    func quitBudgetOnly() async {
        let clock = StepClock()
        let fixture = makeFixture(now: { clock.read() })
        fixture.state.sceneStore.save(ControlScene(name: "排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        _ = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "排列", action: .runScene, duration: "30s")
        )
        clock.step = 1
        fixture.state.focus.end(reason: .manual)
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("超過還原時間") } != true)

        let quitClock = StepClock()
        let quitFixture = makeFixture(now: { quitClock.read() })
        quitFixture.state.sceneStore.save(ControlScene(name: "排列", requests: [
            ControlRequest(verb: .perform, target: .system, value: "leftRight", action: .arrangeWindows),
        ]))
        _ = await quitFixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: "排列", action: .runScene, duration: "30s")
        )
        quitClock.step = 1
        quitFixture.state.focus.end(reason: .quit)
        #expect(quitFixture.state.focus.lastOutcome?.failed.contains { $0.contains("超過還原時間") } == true)
    }

    @Test("寫入失敗後還原整組仍回到最初位置")
    func failedJournalWriteStillRestoresGroup() async {
        let fixture = makeFixture()
        let originalW1 = fixture.fake.windows["w1"]!.frame
        let originalW2 = fixture.fake.windows["w2"]!.frame
        fixture.manager.arrange(.leftRight, source: .shortcut)
        await startTimedScene(fixture, name: "四分", value: "quarters")
        fixture.fake.setFrameFailures["w1"] = [.unsupported]

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("還原寫入失敗") } == true)

        fixture.fake.focusedToken = "w1"
        let result = fixture.manager.restoreGroup(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == originalW1)
        #expect(fixture.fake.windows["w2"]?.frame == originalW2)
        #expect(result.outcome == .restored)
    }

    @Test("寫入失敗但視窗已移動一半時，重讀後還原整組仍成功", arguments: [true, false])
    func failedWriteAfterPartialMoveStillRestoresGroup(recordBeforeScene: Bool) async {
        let fixture = makeFixture()
        let originalW1 = fixture.fake.windows["w1"]!.frame
        if recordBeforeScene {
            fixture.manager.arrange(.leftRight, source: .shortcut)
        }
        await startTimedScene(fixture, name: "四分", value: "quarters")
        fixture.fake.onBeforeSetFrame = { token in
            if token == "w1" {
                fixture.fake.windows["w1"]?.frame.x += 40
            }
        }
        fixture.fake.setFrameFailures["w1"] = [.unsupported]

        fixture.state.focus.end(reason: .manual)
        fixture.fake.onBeforeSetFrame = nil
        fixture.fake.setFrameFailures["w1"] = []
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("還原寫入失敗") } == true)

        fixture.fake.focusedToken = "w1"
        fixture.manager.restoreGroup(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == originalW1)
    }

    @Test("還原後位置不符時，拿掉限制後還原整組成功")
    func constrainedJournalRestoreStillRestoresGroup() async {
        let fixture = makeFixture()
        let originalW1 = fixture.fake.windows["w1"]!.frame
        fixture.manager.arrange(.leftRight, source: .shortcut)
        let sceneStart = fixture.fake.windows["w1"]!.frame
        await startTimedScene(fixture, name: "四分", value: "quarters")
        fixture.fake.windows["w1"]?.minSize = LayoutSize(
            width: sceneStart.width + 20,
            height: sceneStart.height + 20
        )

        fixture.state.focus.end(reason: .manual)
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("還原後位置不符") } == true)

        fixture.fake.windows["w1"]?.minSize = nil
        fixture.fake.focusedToken = "w1"
        fixture.manager.restoreGroup(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == originalW1)
    }

    @Test("場景中使用者移動的視窗，還原整組仍略過", arguments: [true, false])
    func userMovedWindowStillSkippedByRestoreGroup(recordBeforeScene: Bool) async {
        let fixture = makeFixture()
        if recordBeforeScene {
            fixture.manager.arrange(.leftRight, source: .shortcut)
        }
        await startTimedScene(fixture, name: "排列", value: "leftRight")
        fixture.fake.windows["w1"]?.frame.x += 40
        let moved = fixture.fake.windows["w1"]!.frame

        fixture.state.focus.end(reason: .manual)
        let writesAfterJournal = fixture.fake.setFrameLog.filter { $0.token == "w1" }.count

        fixture.fake.focusedToken = "w1"
        fixture.manager.restoreGroup(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == moved)
        #expect(fixture.fake.setFrameLog.filter { $0.token == "w1" }.count == writesAfterJournal)
        #expect(
            fixture.manager.lastReport?.items.contains {
                $0.token == "w1" && $0.status == .failed(reason: "已被移動，略過")
            } == true
        )
    }

    @Test("有失敗項時仍移除日誌，找不到日誌仍無法還原")
    func failedRestoreRemovesJournalAndMissingJournalStaysExplicit() async {
        let fixture = makeFixture()
        await startTimedScene(fixture, name: "排列", value: "leftRight")
        let journalID = fixture.state.focus.session?.snapshot.windowJournalID
        #expect(journalID != nil)
        #expect(fixture.manager.debugSceneJournalCount == 1)

        fixture.fake.setFrameFailures["w1"] = [.unsupported]
        fixture.state.focus.end(reason: .manual)
        #expect(fixture.state.focus.lastOutcome?.failed.contains { $0.contains("還原寫入失敗") } == true)
        #expect(fixture.manager.debugSceneJournalCount == 0)

        let writes = fixture.fake.setFrameLog.count
        let again = fixture.manager.restoreSceneJournal(journalID!, reason: .manual)
        #expect(again.restored == false)
        #expect(again.failed.contains("視窗位置與隱藏的 App 無法還原"))
        #expect(fixture.fake.setFrameLog.count == writes)
    }

    private func startTimedScene(_ fixture: JournalFixture, name: String, value: String) async {
        fixture.state.sceneStore.save(ControlScene(name: name, requests: [
            ControlRequest(verb: .perform, target: .system, value: value, action: .arrangeWindows),
        ]))
        let started = await fixture.state.automation.executeAsync(
            ControlRequest(verb: .perform, target: .system, value: name, action: .runScene, duration: "30s")
        )
        #expect(started.ok)
    }

    private func makeFixture(
        alreadyHidden: Bool = false,
        listedWindowApps: Bool = false,
        now: @escaping () -> TimeInterval = { 100 }
    ) -> JournalFixture {
        let name = "journal-\(UUID().uuidString)"
        let state = AppState(instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"]))
        state.settings.windowArrangementEnabled = true
        state.settings.windowArrangementGap = 8
        let fake = FakeWindowBackend(
            windows: [
                "w1": .init(
                    ref: WindowRef(token: "w1", pid: 101, bundleID: "com.example.w1", appName: "Safari"),
                    frame: LayoutRect(x: 40, y: 40, width: 500, height: 400)
                ),
                "w2": .init(
                    ref: WindowRef(token: "w2", pid: 102, bundleID: "com.example.w2", appName: "Finder"),
                    frame: LayoutRect(x: 120, y: 80, width: 500, height: 400)
                ),
            ],
            focusedToken: "w1",
            zOrder: ["w2"]
        )
        let hidden = PIDBox()
        let unhidden = PIDBox()
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let capture: @Sendable (UInt64) -> ScreenTopology = { generation in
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
        }
        let manager = WindowManager(
            settings: state.settings,
            worker: fake,
            captureTopology: capture,
            now: now,
            listRunningApps: {
                var apps: [AppHider.App] = [
                    .init(pid: 10, bundleID: "com.example.front", name: "Front", isHidden: false, isRegular: true),
                    .init(pid: 20, bundleID: "com.example.wasHidden", name: "WasHidden", isHidden: alreadyHidden, isRegular: true),
                    .init(pid: 30, bundleID: "com.example.other", name: "Other", isHidden: false, isRegular: true),
                ]
                if listedWindowApps {
                    apps.append(.init(
                        pid: 102, bundleID: "com.example.w2", name: "Finder", isHidden: false, isRegular: true
                    ))
                }
                return apps
            },
            hideRunningApp: { pid in
                hidden.pids.append(pid)
                return true
            },
            unhideRunningApp: { pid in
                unhidden.pids.append(pid)
                return true
            },
            frontmostBundleID: { "com.example.front" }
        )
        state.automation.windowManager = manager
        return JournalFixture(
            state: state,
            manager: manager,
            fake: fake,
            hiddenBox: hidden,
            unhiddenBox: unhidden,
            managerCapture: capture
        )
    }
}

@MainActor
private struct JournalFixture {
    let state: AppState
    let manager: WindowManager
    let fake: FakeWindowBackend
    let hiddenBox: PIDBox
    let unhiddenBox: PIDBox
    let managerCapture: @Sendable (UInt64) -> ScreenTopology
    var hidden: [pid_t] { hiddenBox.pids }
    var unhidden: [pid_t] { unhiddenBox.pids }
}

private final class PIDBox: @unchecked Sendable {
    var pids: [pid_t] = []
}

private final class StepClock: @unchecked Sendable {
    var now: TimeInterval = 100
    var step: TimeInterval = 0
    func read() -> TimeInterval {
        let value = now
        now += step
        return value
    }
}
