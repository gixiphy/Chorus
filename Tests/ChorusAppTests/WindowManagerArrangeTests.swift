import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("WindowManager 多視窗排列", .serialized)
struct WindowManagerArrangeTests {
    @Test("全部視窗成功排列並建立群組")
    func allApplied() {
        let fixture = makeFixture()

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        let report = fixture.manager.lastReport
        #expect(report?.items.map(\.status) == [.applied, .applied, .applied])
        #expect(report?.groupID != nil)
        #expect(fixture.manager.canRestoreGroup)
        #expect(fixture.manager.lastOutcome == .applied)
    }

    @Test("批次中關閉視窗只讓該筆失敗")
    func windowClosedMidBatch() {
        let fixture = makeFixture()
        fixture.fake.onBeforeSetFrame = { token in
            if token == "w2" { fixture.fake.windows["w2"] = nil }
        }

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.manager.lastReport?.items[1].status == .failed(reason: "目標視窗已關閉"))
        #expect(fixture.manager.lastReport?.items[2].status == .applied)
        #expect(fixture.manager.lastReport?.items.map(\.token) == ["w1", "w2", "w3"])
        #expect(fixture.fake.forgottenTokens.contains("w2"))
        #expect(fixture.manager.canRestoreGroup)
    }

    @Test("批次中撤銷權限後略過剩餘視窗")
    func permissionRevokedMidBatch() {
        let fixture = makeFixture()
        fixture.fake.onBeforeSetFrame = { token in
            if token == "w2" { fixture.fake.permissionRevoked = true }
        }

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.manager.lastReport?.items[0].status == .applied)
        #expect(fixture.manager.lastReport?.items[1].status == .skipped(.permissionRevoked))
        #expect(fixture.manager.lastReport?.items[2].status == .skipped(.permissionRevoked))
        #expect(fixture.manager.lastOutcome == .permissionRequired)
        #expect(!fixture.manager.lastTrusted)
    }

    @Test("拓樸中途改變後不再寫入")
    func topologyChangedMidBatch() {
        let fixture = makeFixture()
        fixture.fake.onBeforeSetFrame = { token in
            if token == "w1" { fixture.manager.noteScreenParametersChanged() }
        }

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.manager.lastReport?.items[0].status == .applied)
        #expect(fixture.manager.lastReport?.items[1].status == .skipped(.topologyChanged))
        #expect(fixture.manager.lastReport?.items[2].status == .skipped(.topologyChanged))
        #expect(fixture.fake.setFrameLog.count == 1)
    }

    @Test("超過批次時間預算後略過後續視窗")
    func timeBudgetExceeded() {
        let clock = AdvancingClock(step: 0.5)
        let fixture = makeFixture(now: { clock.next() })

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.manager.lastReport?.items[0].status == .applied)
        #expect(fixture.manager.lastReport?.items[1].status == .applied)
        #expect(fixture.manager.lastReport?.items[2].status == .skipped(.timeBudget))
    }

    @Test("尺寸受限時記錄實際讀回位置")
    func constrainedRecordsReadBack() {
        let fixture = makeFixture()
        fixture.fake.windows["w2"]?.minSize = .init(width: 900, height: 0)

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.manager.lastReport?.constrainedCount == 1)
        #expect(fixture.manager.lastOutcome == .constrained)
        #expect(fixture.manager.lastReport?.items[1].after == fixture.fake.windows["w2"]?.frame)
        #expect(fixture.manager.lastReport?.items[1].after?.width == 900)
    }

    @Test("逾時只回復一次；回復失敗保留還原記錄")
    func revertOnce() {
        let reverted = makeFixture()
        reverted.fake.setFrameFailures["w2"] = [.timeout]
        reverted.manager.arrange(.threeColumns, source: .shortcut)

        #expect(reverted.manager.lastReport?.items[1].status == .reverted(reason: ArrangementReport.timeoutReason))
        reverted.fake.focusedToken = "w2"
        reverted.manager.restoreLast(source: .shortcut)
        #expect(reverted.manager.statusMessage == "沒有可還原的位置")

        let failed = makeFixture()
        failed.fake.setFrameFailures["w2"] = [.timeout, .timeout]
        failed.manager.arrange(.threeColumns, source: .shortcut)

        #expect(failed.manager.lastReport?.items[1].status == .revertFailed(reason: ArrangementReport.timeoutReason))
        failed.fake.focusedToken = "w2"
        failed.manager.restoreLast(source: .shortcut)
        #expect(failed.manager.lastOutcome == .restored)
    }

    @Test("視窗少於格數時報告留空")
    func fewerWindowsThanSlots() {
        let fixture = makeFixture(tokens: ["w1", "w2"])

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.manager.lastReport?.emptySlots == 1)
        #expect(fixture.manager.statusMessage?.contains("留空") == true)
    }

    @Test("切換版型保留第一次排列前的原位")
    func switchingLayoutsKeepsOriginal() {
        let fixture = makeFixture()
        let original = fixture.fake.windows["w1"]?.frame
        let expected = WindowArrangement.threeColumns.frames(visible: Self.visible, gap: 8)[0]

        fixture.manager.arrange(.leftRight, source: .shortcut)
        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(fixture.fake.windows["w1"]?.frame == expected)
        fixture.manager.restoreLast(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == original)
    }

    @Test("成功排列後的提早失敗不回上一次報告")
    func earlyFailureDoesNotReturnPreviousReport() {
        let fixture = makeFixture()
        let first = fixture.manager.arrange(.leftRight, source: .shortcut)
        #expect(first.report != nil)
        #expect(first.outcome == .applied)

        fixture.settings.windowArrangementEnabled = false
        let disabled = fixture.manager.arrange(.threeColumns, source: .shortcut)
        #expect(disabled.outcome == .disabled)
        #expect(disabled.report == nil)

        fixture.settings.windowArrangementEnabled = true
        fixture.fake.permissionRevoked = true
        let permission = fixture.manager.arrange(.threeColumns, source: .shortcut)
        #expect(permission.outcome == .permissionRequired)
        #expect(permission.report == nil)

        fixture.fake.permissionRevoked = false
        fixture.fake.focusedToken = nil
        let missing = fixture.manager.arrange(.threeColumns, source: .shortcut)
        #expect(missing.outcome == .noTarget)
        #expect(missing.report == nil)
    }

    @Test("可指定主視窗與螢幕，找不到時回明確錯誤")
    func explicitPrimaryAndDisplay() {
        let fixture = makeDualFixture()

        let displayOnly = fixture.manager.arrange(
            .leftRight,
            source: .automation,
            display: .uuid("B")
        )
        #expect(displayOnly.outcome == .applied)
        #expect(displayOnly.report?.items.map(\.token) == ["w1", "w2"])
        #expect(fixture.fake.windows["w1"]?.frame.x ?? 0 >= 1_600)

        let again = makeDualFixture()
        let primaryOnly = again.manager.arrange(
            .leftRight,
            source: .automation,
            primary: .bundleID("com.example.w2")
        )
        #expect(primaryOnly.outcome == .applied)
        #expect(primaryOnly.report?.items.first?.token == "w2")

        let both = makeDualFixture()
        let combined = both.manager.arrange(
            .leftRight,
            source: .automation,
            display: .uuid("B"),
            primary: .bundleID("com.example.w2")
        )
        #expect(combined.outcome == .applied)
        #expect(combined.report?.items.first?.token == "w2")

        let missingDisplay = makeDualFixture()
        let noDisplay = missingDisplay.manager.arrange(
            .leftRight,
            source: .automation,
            display: .uuid("missing")
        )
        #expect(noDisplay.outcome == .displayNotFound)
        #expect(noDisplay.report == nil)

        let missingApp = makeDualFixture()
        let noApp = missingApp.manager.arrange(
            .leftRight,
            source: .automation,
            primary: .bundleID("com.example.missing")
        )
        #expect(noApp.outcome == .appNotFound)
        #expect(noApp.report == nil)

        let builtin = makeDualFixture()
        let onBuiltin = builtin.manager.arrange(
            .leftRight,
            source: .automation,
            display: .builtin
        )
        #expect(onBuiltin.outcome == .applied)
        #expect(builtin.fake.windows["w1"]?.frame.x ?? 9_999 < 1_600)
    }

    @Test("自動化來源不改選單目標名稱")
    func automationDoesNotChangeMenuTargetName() {
        let fixture = makeFixture()
        fixture.manager.captureMenuTarget()
        let before = fixture.manager.targetAppName
        fixture.manager.arrange(.leftRight, source: .automation)
        #expect(fixture.manager.targetAppName == before)
    }

    @Test("快捷鍵連按四次寫入 ½、⅔、⅓、½", arguments: [
        LayoutAction.leftHalf, .rightHalf, .topHalf, .bottomHalf,
    ])
    func shortcutCycleWritesFourFrames(half: LayoutAction) {
        let fixture = makeFixture(tokens: ["w1"])
        let engine = LayoutEngine()
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let expected = [0, 1, 2, 0].map { step in
            engine.frame(
                for: SnapCycle.action(half: half, step: step),
                visible: visible,
                gap: 8
            )
        }
        for frame in expected {
            fixture.manager.apply(half, source: .shortcut)
            #expect(fixture.fake.windows["w1"]?.frame == frame)
        }
    }

    @Test("換視窗、逾時、拖動後快捷鍵回到 ½")
    func shortcutCycleResets() {
        let engine = LayoutEngine()
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let half = engine.frame(for: .leftHalf, visible: visible, gap: 8)
        let twoThirds = engine.frame(for: .leftTwoThirds, visible: visible, gap: 8)

        let switched = makeFixture(tokens: ["w1", "w2"])
        switched.manager.apply(.leftHalf, source: .shortcut)
        switched.fake.focusedToken = "w2"
        switched.manager.apply(.leftHalf, source: .shortcut)
        #expect(switched.fake.windows["w2"]?.frame == half)
        switched.fake.focusedToken = "w1"
        switched.manager.apply(.leftHalf, source: .shortcut)
        #expect(switched.fake.windows["w1"]?.frame == half)

        let clock = CycleClock()
        let timed = makeFixture(tokens: ["w1"], now: { clock.now })
        timed.manager.apply(.leftHalf, source: .shortcut)
        clock.now = 102
        timed.manager.apply(.leftHalf, source: .shortcut)
        #expect(timed.fake.windows["w1"]?.frame == twoThirds)
        clock.now = 104.001
        timed.manager.apply(.leftHalf, source: .shortcut)
        #expect(timed.fake.windows["w1"]?.frame == half)

        let dragged = makeFixture(tokens: ["w1"])
        dragged.manager.apply(.leftHalf, source: .shortcut)
        dragged.fake.windows["w1"]?.frame.x += 40
        dragged.manager.apply(.leftHalf, source: .shortcut)
        #expect(dragged.fake.windows["w1"]?.frame == half)
    }

    @Test("最小寬度撐開讀回值後仍能前進到 ⅔")
    func minimumWidthDoesNotStickCycle() {
        let fixture = makeFixture(tokens: ["w1"])
        fixture.fake.windows["w1"]?.minSize = LayoutSize(width: 900, height: 200)
        let engine = LayoutEngine()
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let half = engine.frame(for: .leftHalf, visible: visible, gap: 8)
        let twoThirds = engine.frame(for: .leftTwoThirds, visible: visible, gap: 8)
        #expect(half.width < 900)
        #expect(twoThirds.width > 900)

        fixture.manager.apply(.leftHalf, source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame.width == 900)

        fixture.manager.apply(.leftHalf, source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == twoThirds)
    }

    @Test("選單連按與關閉循環後的快捷鍵都維持 ½")
    func menuAndDisabledCycleStayHalf() {
        let fixture = makeFixture(tokens: ["w1"])
        let engine = LayoutEngine()
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let half = engine.frame(for: .leftHalf, visible: visible, gap: 8)

        fixture.manager.apply(.leftHalf, source: .menu)
        fixture.manager.apply(.leftHalf, source: .menu)
        #expect(fixture.fake.windows["w1"]?.frame == half)
        #expect(fixture.fake.setFrameLog.count == 2)

        fixture.settings.windowArrangementSnapCycleEnabled = false
        fixture.manager.apply(.leftHalf, source: .shortcut)
        fixture.manager.apply(.leftHalf, source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == half)
    }

    @Test("同一按住期間重複按下只觸發一次")
    func holdIgnoresRepeatedPresses() {
        let center = HotKeyCenter()
        var count = 0
        let controller = WindowShortcutController(center: center) { _ in count += 1 }
        let failed = controller.register(ShortcutBindings())
        #expect(failed.isEmpty)
        let id = UInt32(WindowCommand.leftHalf.order + 1)
        let pressed = HotKeyCenterID(
            signature: HotKeyCenter.windowSignature,
            id: id,
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let released = HotKeyCenterID(
            signature: HotKeyCenter.windowSignature,
            id: id,
            eventKind: UInt32(kEventHotKeyReleased)
        )

        center.dispatch(pressed)
        center.dispatch(pressed)
        center.dispatch(pressed)
        #expect(count == 1)

        center.dispatch(released)
        center.dispatch(pressed)
        #expect(count == 2)
        controller.stop()
    }

    @Test("相同 frame 對到同一視窗時依 token 去重")
    func duplicateFrameWindowsDeduped() {
        let fixture = makeFixture(tokens: ["w1", "w2"])
        fixture.fake.zOrder = ["w2", "w2"]

        fixture.manager.arrange(.threeColumns, source: .shortcut)

        #expect(Set(fixture.fake.setFrameLog.map(\.token)).count == fixture.fake.setFrameLog.count)
        #expect(fixture.manager.lastReport?.items.count == 2)
    }

    @Test("T7 左右半屏落在所屬半區，快捷鍵循環不跨中線")
    func splitHalvesMatchPlanNumbers() {
        let left = makeSplitFixture(windowX: 200)
        left.manager.apply(.leftHalf, source: .menu)
        #expect(left.fake.windows["w1"]?.frame == LayoutRect(x: 8, y: 8, width: 1268, height: 1394))
        left.manager.apply(.rightHalf, source: .menu)
        #expect(left.fake.windows["w1"]?.frame == LayoutRect(x: 1284, y: 8, width: 1268, height: 1394))

        let right = makeSplitFixture(windowX: 3000)
        right.manager.apply(.leftHalf, source: .menu)
        #expect(right.fake.windows["w1"]?.frame == LayoutRect(x: 2568, y: 8, width: 1268, height: 1394))
        right.manager.apply(.rightHalf, source: .menu)
        #expect(right.fake.windows["w1"]?.frame == LayoutRect(x: 3844, y: 8, width: 1268, height: 1394))

        let cycle = makeSplitFixture(windowX: 200)
        for _ in 0..<4 {
            cycle.manager.apply(.leftHalf, source: .shortcut)
            let frame = cycle.fake.windows["w1"]!.frame
            #expect(frame.maxX <= 2560)
            #expect(frame.x >= 0)
        }
    }

    @Test("T8 從沒開過與開過再關，結果都等於整台螢幕")
    func splitOffMatchesFullScreen() {
        let never = makeSplitFixture(windowX: 200, split: false)
        let toggled = makeSplitFixture(windowX: 200, split: true)
        toggled.settings.windowArrangementSplitDisplays = []
        let visible = LayoutRect(x: 0, y: 0, width: 5120, height: 1410)
        let engine = LayoutEngine()
        for fixture in [never, toggled] {
            fixture.manager.apply(.leftHalf, source: .menu)
            #expect(fixture.fake.windows["w1"]?.frame == engine.frame(for: .leftHalf, visible: visible, gap: 8))
            fixture.manager.arrange(.threeColumns, source: .shortcut)
            #expect(fixture.fake.windows["w1"]?.frame == WindowArrangement.threeColumns.frames(visible: visible, gap: 8)[0])
            fixture.manager.applyUltrawide(zoneIndex: 0, source: .shortcut)
            let zone = LayoutTemplateCatalog.template(id: fixture.manager.templateID(for: fixture.physical))
                .resolvedZones(visible: visible, gap: 8)[0].1
            #expect(fixture.fake.windows["w1"]?.frame == zone)
            fixture.manager.arrangeAuto(source: .shortcut)
            #expect(fixture.fake.windows["w1"]?.frame.width ?? 0 > 2000)
        }
        #expect(never.fake.windows["w1"]?.frame == toggled.fake.windows["w1"]?.frame)
    }

    @Test("T9 開啟時三欄與自動排列只動同一半")
    func splitArrangeIgnoresOtherHalf() {
        let fixture = makeSplitFixture(windowX: 200, extras: [
            ("w2", 400), ("w3", 700), ("w4", 3200),
        ])
        let rightBefore = fixture.fake.windows["w4"]!.frame
        fixture.manager.arrange(.threeColumns, source: .shortcut)
        #expect(fixture.fake.setFrameLog.map(\.token).contains("w4") == false)
        #expect(fixture.fake.windows["w4"]?.frame == rightBefore)

        let auto = makeSplitFixture(windowX: 200, extras: [("w2", 400), ("w4", 3200)])
        let autoRight = auto.fake.windows["w4"]!.frame
        auto.manager.arrangeAuto(source: .shortcut)
        #expect(auto.fake.setFrameLog.map(\.token).contains("w4") == false)
        #expect(auto.fake.windows["w4"]?.frame == autoRight)
    }

    @Test("F2 讀不到的其他視窗只跳過，權限錯誤仍往外丟")
    func splitFilterSkipsUnreadableWindows() {
        let skipped = makeSplitFixture(windowX: 200, extras: [("w2", 400), ("w3", 700)])
        skipped.manager.captureMenuTarget()
        let target = skipped.manager.targetAppName
        skipped.fake.getFrameFailures["w2"] = .targetGone
        skipped.manager.arrange(.threeColumns, source: .shortcut)
        #expect(skipped.manager.lastOutcome != .targetGone)
        #expect(skipped.manager.targetAppName == target)
        #expect(skipped.fake.setFrameLog.map(\.token).contains("w2") == false)

        let denied = makeSplitFixture(windowX: 200, extras: [("w2", 400)])
        denied.fake.getFrameFailures["w2"] = .permissionRequired
        denied.manager.arrange(.threeColumns, source: .shortcut)
        #expect(denied.manager.lastOutcome == .permissionRequired)
    }

    @Test("T10 關閉時三欄收進整台螢幕的視窗")
    func unsplitThreeColumnsUsesWholeScreen() {
        let fixture = makeSplitFixture(windowX: 200, split: false, extras: [
            ("w2", 1800), ("w3", 3400),
        ])
        fixture.manager.arrange(.threeColumns, source: .shortcut)
        #expect(Set(fixture.fake.setFrameLog.map(\.token)) == ["w1", "w2", "w3"])
    }

    @Test("T11 單螢幕開啟後按下一台仍是只有一台")
    func splitDoesNotCountAsTwoScreens() {
        let fixture = makeSplitFixture(windowX: 200)
        fixture.manager.moveToAdjacentDisplay(delta: 1, source: .shortcut)
        #expect(fixture.manager.statusMessage == "只有一台螢幕")
        #expect(fixture.fake.setFrameLog.isEmpty)
    }

    @Test("T12 移動不受切分影響，跨中線可原樣還原，指定螢幕用整台寬度")
    func moveRestoreAndExplicitDisplay() {
        let off = makeDualSplitFixture(split: false)
        off.manager.moveToDisplay(uuid: "B")
        let movedOff = off.fake.windows["w1"]!.frame

        let on = makeDualSplitFixture(split: true)
        on.manager.moveToDisplay(uuid: "B")
        #expect(on.fake.windows["w1"]?.frame == movedOff)

        let crossing = makeSplitFixture(windowX: 2400, windowWidth: 400)
        let original = crossing.fake.windows["w1"]!.frame
        crossing.manager.apply(.leftHalf, source: .shortcut)
        crossing.manager.restoreLast(source: .shortcut)
        #expect(crossing.fake.windows["w1"]?.frame == original)

        let explicit = makeSplitFixture(windowX: 200, extras: [("w2", 400)])
        explicit.manager.arrange(.leftRight, source: .automation, display: .uuid("A"))
        let visible = LayoutRect(x: 0, y: 0, width: 5120, height: 1410)
        #expect(explicit.fake.windows["w1"]?.frame == WindowArrangement.leftRight.frames(visible: visible, gap: 8)[0])
    }

    private func makeFixture(
        tokens: [String] = ["w1", "w2", "w3"],
        now: @escaping () -> TimeInterval = { 100 }
    ) -> Fixture {
        let appNames = ["Safari", "Finder", "Terminal"]
        var windows: [String: FakeWindowBackend.Window] = [:]
        for (index, token) in tokens.enumerated() {
            let ref = WindowRef(
                token: token,
                pid: pid_t(101 + index),
                bundleID: "com.example.\(token)",
                appName: appNames[index]
            )
            windows[token] = .init(
                ref: ref,
                frame: LayoutRect(x: 100 + Double(index * 40), y: 100, width: 700, height: 600)
            )
        }
        let fake = FakeWindowBackend(windows: windows, focusedToken: "w1", zOrder: Array(tokens.dropFirst()))
        let defaults = UserDefaults(suiteName: "window-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = true
        settings.windowArrangementGap = 8
        let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let manager = WindowManager(
            settings: settings,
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
                        )
                    ],
                    primaryHeight: 900
                )
            },
            now: now
        )
        return Fixture(manager: manager, fake: fake, settings: settings)
    }

    private func makeDualFixture() -> Fixture {
        let windows: [String: FakeWindowBackend.Window] = [
            "w1": .init(
                ref: WindowRef(token: "w1", pid: 101, bundleID: "com.example.w1", appName: "Safari"),
                frame: LayoutRect(x: 80, y: 80, width: 640, height: 480)
            ),
            "w2": .init(
                ref: WindowRef(token: "w2", pid: 102, bundleID: "com.example.w2", appName: "Finder"),
                frame: LayoutRect(x: 1_700, y: 80, width: 640, height: 480)
            ),
        ]
        let fake = FakeWindowBackend(windows: windows, focusedToken: "w1", zOrder: ["w1", "w2"])
        let defaults = UserDefaults(suiteName: "window-dual-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = true
        settings.windowArrangementGap = 8
        let main = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)
        let secondary = LayoutRect(x: 1_600, y: 0, width: 1_200, height: 900)
        let manager = WindowManager(
            settings: settings,
            worker: fake,
            captureTopology: { generation in
                ScreenTopology(
                    generation: generation,
                    screens: [
                        .init(displayUUID: "A", displayID: 1, name: "Main", frame: main, visibleFrame: main, isLandscape: true),
                        .init(displayUUID: "B", displayID: 2, name: "Secondary", frame: secondary, visibleFrame: secondary, isLandscape: true),
                    ],
                    primaryHeight: 900
                )
            },
            now: { 100 },
            pidForBundleID: { bundleID in
                fake.windows.values.first { $0.ref.bundleID == bundleID }?.ref.pid
            },
            isBuiltinDisplay: { $0 == 1 }
        )
        return Fixture(manager: manager, fake: fake, settings: settings)
    }

    private static let visible = LayoutRect(x: 0, y: 0, width: 1_600, height: 900)

    private func makeSplitFixture(
        windowX: Double,
        windowWidth: Double = 700,
        split: Bool = true,
        extras: [(String, Double)] = []
    ) -> SplitFixture {
        let physical = ScreenTopology.ScreenInfo(
            displayUUID: "A",
            displayID: 1,
            name: "Wide",
            frame: LayoutRect(x: 0, y: 0, width: 5120, height: 1440),
            visibleFrame: LayoutRect(x: 0, y: 0, width: 5120, height: 1410),
            isLandscape: true
        )
        var windows: [String: FakeWindowBackend.Window] = [
            "w1": .init(
                ref: WindowRef(
                    token: "w1",
                    pid: NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 101,
                    bundleID: "com.example.w1",
                    appName: "Safari"
                ),
                frame: LayoutRect(x: windowX, y: 120, width: windowWidth, height: 600)
            ),
        ]
        for (index, extra) in extras.enumerated() {
            windows[extra.0] = .init(
                ref: WindowRef(
                    token: extra.0,
                    pid: pid_t(102 + index),
                    bundleID: "com.example.\(extra.0)",
                    appName: extra.0
                ),
                frame: LayoutRect(x: extra.1, y: 160, width: 500, height: 400)
            )
        }
        let fake = FakeWindowBackend(
            windows: windows,
            focusedToken: "w1",
            zOrder: ["w1"] + extras.map(\.0)
        )
        let defaults = UserDefaults(suiteName: "window-split-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = true
        settings.windowArrangementGap = 8
        if split { settings.windowArrangementSplitDisplays = ["A"] }
        let manager = WindowManager(
            settings: settings,
            worker: fake,
            captureTopology: { generation in
                ScreenTopology(
                    generation: generation,
                    screens: [physical],
                    primaryHeight: 1440
                )
            }
        )
        return SplitFixture(manager: manager, fake: fake, settings: settings, physical: physical)
    }

    private func makeDualSplitFixture(split: Bool) -> SplitFixture {
        let main = ScreenTopology.ScreenInfo(
            displayUUID: "A", displayID: 1, name: "Main",
            frame: LayoutRect(x: 0, y: 0, width: 1600, height: 900),
            visibleFrame: LayoutRect(x: 0, y: 0, width: 1600, height: 900),
            isLandscape: true
        )
        let wide = ScreenTopology.ScreenInfo(
            displayUUID: "B", displayID: 2, name: "Wide",
            frame: LayoutRect(x: 1600, y: 0, width: 5120, height: 1440),
            visibleFrame: LayoutRect(x: 1600, y: 0, width: 5120, height: 1410),
            isLandscape: true
        )
        let fake = FakeWindowBackend(
            windows: [
                "w1": .init(
                    ref: WindowRef(token: "w1", pid: 101, bundleID: "com.example.w1", appName: "Safari"),
                    frame: LayoutRect(x: 80, y: 80, width: 640, height: 480)
                ),
            ],
            focusedToken: "w1"
        )
        let defaults = UserDefaults(suiteName: "window-dual-split-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = true
        settings.windowArrangementGap = 8
        if split { settings.windowArrangementSplitDisplays = ["B"] }
        let manager = WindowManager(
            settings: settings,
            worker: fake,
            captureTopology: { generation in
                ScreenTopology(
                    generation: generation,
                    screens: [main, wide],
                    primaryHeight: 1440
                )
            }
        )
        return SplitFixture(manager: manager, fake: fake, settings: settings, physical: wide)
    }
}

@MainActor
private struct SplitFixture {
    let manager: WindowManager
    let fake: FakeWindowBackend
    let settings: SettingsStore
    let physical: ScreenTopology.ScreenInfo
}

@MainActor
private struct Fixture {
    let manager: WindowManager
    let fake: FakeWindowBackend
    let settings: SettingsStore
}

private final class CycleClock: @unchecked Sendable {
    var now: TimeInterval = 100
}

private final class AdvancingClock: @unchecked Sendable {
    private var value: TimeInterval = 0
    private let step: TimeInterval

    init(step: TimeInterval) {
        self.step = step
    }

    func next() -> TimeInterval {
        value += step
        return value
    }
}
