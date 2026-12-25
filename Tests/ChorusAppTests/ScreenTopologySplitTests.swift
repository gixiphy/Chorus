import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@MainActor
@Suite("32:9 邏輯切分", .serialized)
struct ScreenTopologySplitTests {
    @Test("T1 七種尺寸是否提供切分")
    func splitEligibilityBySize() {
        let offered: [(Double, Double)] = [
            (5120, 1440), (3840, 1080), (3840, 1200),
        ]
        let denied: [(Double, Double)] = [
            (3839, 1200), (3440, 1440), (2560, 1080), (1080, 3840),
        ]
        for (width, height) in offered {
            #expect(screen(width: width, height: height).supportsLogicalSplit)
        }
        for (width, height) in denied {
            #expect(!screen(width: width, height: height).supportsLogicalSplit)
        }
    }

    @Test("T2 已開啟但比例不合格或直立時不切")
    func storedSplitIgnoredWhenIneligible() {
        var topology = topology(of: screen(width: 3440, height: 1440), split: true)
        #expect(topology.logicalScreens(of: topology.screens[0]).count == 1)

        topology = self.topology(of: screen(width: 1440, height: 5120), split: true)
        #expect(topology.screens[0].supportsLogicalSplit == false)
        #expect(topology.logicalScreens(of: topology.screens[0]).count == 1)
    }

    @Test("T3 沒開啟時不切，只開一台不影響另一台")
    func splitIsPerDisplay() {
        let wide = screen(uuid: "A", width: 5120, height: 1440)
        let other = screen(uuid: "B", x: 5120, width: 1920, height: 1080)
        var topology = ScreenTopology(
            generation: 1,
            screens: [wide, other],
            primaryHeight: 1440
        )
        #expect(topology.logicalScreens(of: wide) == [wide])

        topology.splitDisplayUUIDs = ["A"]
        #expect(topology.logicalScreens(of: wide).count == 2)
        #expect(topology.logicalScreens(of: other) == [other])
    }

    @Test("T4 兩半相接、重疊相等歸左、中線上的點歸右")
    func halvesGeometry() {
        let cases: [(LayoutRect, LayoutRect)] = [
            (LayoutRect(x: 0, y: 0, width: 5120, height: 1440),
             LayoutRect(x: 0, y: 0, width: 5120, height: 1410)),
            (LayoutRect(x: 0, y: 0, width: 5120, height: 1440),
             LayoutRect(x: 80, y: 0, width: 5040, height: 1410)),
            (LayoutRect(x: 0, y: 0, width: 5121, height: 1440),
             LayoutRect(x: 0, y: 0, width: 5121, height: 1410)),
            (LayoutRect(x: -200, y: -40, width: 5120, height: 1440),
             LayoutRect(x: -200, y: -40, width: 5120, height: 1410)),
        ]
        for (frame, visible) in cases {
            let physical = ScreenTopology.ScreenInfo(
                displayUUID: "A",
                displayID: 1,
                name: "Wide",
                frame: frame,
                visibleFrame: visible,
                isLandscape: frame.width >= frame.height
            )
            var topology = ScreenTopology(generation: 1, screens: [physical], primaryHeight: frame.maxY)
            topology.splitDisplayUUIDs = ["A"]
            let halves = topology.logicalScreens(of: physical)
            #expect(halves.count == 2)
            #expect(halves[0].displayUUID == "A")
            #expect(halves[1].displayUUID == "A")
            #expect(halves[0].frame.maxX == halves[1].frame.x)
            #expect(halves[0].frame.intersection(halves[1].frame) == nil)
            #expect(halves[0].frame.x == frame.x)
            #expect(halves[1].frame.maxX == frame.maxX)
            #expect(halves[0].visibleFrame == visible.intersection(halves[0].frame))
            #expect(halves[1].visibleFrame == visible.intersection(halves[1].frame))

            let mid = floor(frame.x + frame.width / 2)
            let centered = LayoutRect(x: mid - 100, y: frame.y + 40, width: 200, height: 200)
            #expect(topology.logicalScreen(containing: centered)?.half == .left)
            let nudged = LayoutRect(x: mid - 99, y: frame.y + 40, width: 200, height: 200)
            #expect(topology.logicalScreen(containing: nudged)?.half == .right)
            #expect(topology.logicalScreen(of: physical, atX: mid).half == .right)
            #expect(topology.logicalScreen(of: physical, atX: mid - 1).half == .left)
        }
    }

    @Test("T5 切分後仍是一台實體螢幕，目的地沒有重複 id")
    func menuKeepsPhysicalScreens() {
        let wide = screen(uuid: "A", width: 5120, height: 1440)
        var single = topology(of: wide, split: true)
        #expect(single.screens.count == 1)
        #expect(WindowArrangementMenuSection.moveDestinations(in: single.screens, excluding: "A").isEmpty)

        let other = screen(uuid: "B", x: 5120, width: 1920, height: 1080)
        single.screens = [wide, other]
        let destinations = WindowArrangementMenuSection.moveDestinations(in: single.screens, excluding: "A")
        #expect(destinations.map(\.displayUUID) == ["B"])
        #expect(Set(single.screens.map(\.displayUUID)).count == single.screens.count)
    }

    @Test("T6 3.2 看得到開關，3440×1440 看不到")
    func toggleVisibility() async {
        let wide = hostToggle(screen(width: 5120, height: 1440))
        defer { closeToggle(wide) }
        await waitForToggle(wide, visible: true)
        #expect(
            AccessibilityRenderProbe.containsIdentifier("window-arrangement-logical-split", in: wide.host)
                || AccessibilityRenderProbe.containsText("左右各當一台螢幕", in: wide.host)
        )

        let narrow = hostToggle(screen(width: 3440, height: 1440))
        defer { closeToggle(narrow) }
        // 否定案例不能在樹還是空的時候就結束，所以固定等完版面再判斷看不到。
        for _ in 0..<40 {
            narrow.host.layoutSubtreeIfNeeded()
            narrow.window.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!AccessibilityRenderProbe.containsIdentifier("window-arrangement-logical-split", in: narrow.host))
        #expect(!AccessibilityRenderProbe.containsText("左右各當一台螢幕", in: narrow.host))
    }

    @Test("T13 大半在右、游標在左半邊緣時，放開落在左半且與預覽相同")
    func dragCommitFollowsCursorHalf() async {
        let fixture = makeDragFixture(split: true)
        let cursor = CGPoint(x: Self.originX + 2555, y: 700)
        let preview = await drag(fixture, to: cursor, modifiers: [])
        let released = fixture.releasedFrame
        let left = fixture.topology.logicalScreens(of: fixture.topology.screens[0])[0]
        let expected = LayoutEngine().frame(for: .rightHalf, visible: left.visibleFrame, gap: 8)
        #expect(preview == expected)
        #expect(fixture.fake.windows["w1"]?.frame == expected)
        #expect(expected.maxX <= Self.originX + 2560)

        fixture.manager.restoreLast(source: .shortcut)
        #expect(fixture.fake.windows["w1"]?.frame == released)
    }

    @Test("T13 Shift 分區與上緣填滿都不跨中線")
    func dragZonesStayInHalf() async {
        let shift = makeDragFixture(split: true)
        let shiftPoint = CGPoint(x: Self.originX + 1800, y: 700)
        _ = await drag(shift, to: shiftPoint, modifiers: [.shift])
        let shifted = shift.fake.windows["w1"]!.frame
        #expect(shifted.maxX <= Self.originX + 2560)
        #expect(shifted.x >= Self.originX)

        let fill = makeDragFixture(split: true)
        let top = CGPoint(x: Self.originX + 1200, y: 1432)
        _ = await drag(fill, to: top, modifiers: [])
        let filled = fill.fake.windows["w1"]!.frame
        #expect(filled.maxX <= Self.originX + 2560)
        #expect(filled.width < 3000)
    }

    @Test("F1 游標在未切分螢幕、視窗大半在已切分螢幕時，填滿不跨中線")
    func fillDoesNotCrossNeighborSplit() async {
        let fixture = makeNeighborFixture()
        let topOfA = CGPoint(x: Self.originX + 400, y: 1072)
        let preview = await drag(fixture, to: topOfA, modifiers: [])
        let frame = fixture.fake.windows["w1"]!.frame
        let mid = Self.originX + 1600 + 2560
        #expect(frame.maxX <= mid)
        #expect(frame.x >= Self.originX + 1600)

        let a = fixture.topology.screens[0]
        let previewExpected = LayoutEngine().frame(
            for: .maximize, visible: a.visibleFrame, gap: 8
        )
        #expect(preview == previewExpected)

        let left = fixture.topology.logicalScreens(of: fixture.topology.screens[1])[0]
        let expected = LayoutEngine().frame(
            for: .maximize, visible: left.visibleFrame, gap: 8
        )
        #expect(frame == expected)
    }

    @Test("T14 關閉時 2555 不吸附，上緣填滿是整台寬度")
    func dragUnchangedWhenSplitOff() async {
        let fixture = makeDragFixture(split: false)
        let cursor = CGPoint(x: Self.originX + 2555, y: 700)
        _ = await drag(fixture, to: cursor, modifiers: [])
        #expect(fixture.fake.windows["w1"]?.frame == fixture.releasedFrame)

        let fill = makeDragFixture(split: false)
        let top = CGPoint(x: Self.originX + 2000, y: 1432)
        _ = await drag(fill, to: top, modifiers: [])
        let filled = fill.fake.windows["w1"]!.frame
        let expected = LayoutEngine().frame(
            for: .maximize,
            visible: fill.topology.screens[0].visibleFrame,
            gap: 8
        )
        #expect(filled == expected)
        #expect(filled.width > 4000)
    }

    @Test("T15 預覽與鍵盤選區都在視窗所在半區")
    func previewAndZoneStayInWindowHalf() {
        let fixture = makeDragFixture(split: true)
        fixture.fake.snapshot = [
            .init(pid: 101, bundleID: "com.example.w1", appName: "Safari", frame: fixture.fake.windows["w1"]!.frame),
            .init(
                pid: 202,
                bundleID: "com.example.left",
                appName: "Left",
                frame: LayoutRect(x: Self.originX + 40, y: 80, width: 400, height: 300)
            ),
        ]
        fixture.manager.captureMenuTarget()
        let preview = fixture.manager.previewArrangement(for: .arrangeThreeColumns)
        #expect(preview?.slots.contains(where: { $0.appName == "Left" }) != true)
        #expect(preview?.slots.first?.frame.x ?? 0 >= Self.originX + 2560)
        #expect(preview?.slots.first?.frame.maxX ?? 0 <= Self.originX + 5120)

        let window = fixture.fake.windows["w1"]!.frame
        let chosen = fixture.manager.zoneSelectionScreen(
            topology: fixture.topology,
            pointX: Self.originX + 400,
            pointY: 700,
            windowFrame: window
        )
        #expect(chosen?.half == .right)
    }

    @Test("T16 開關寫進 defaults，重建後仍在")
    func splitSettingPersists() {
        let suite = "split-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = SettingsStore(defaults: defaults)
        #expect(store.windowArrangementSplitDisplays.isEmpty)
        store.windowArrangementSplitDisplays = ["A"]
        let again = SettingsStore(defaults: defaults)
        #expect(again.windowArrangementSplitDisplays == ["A"])
    }

    @Test("F3 兩個半區的動作與版型目標都在半區內")
    func targetsStayInsideHalves() {
        let physical = screen(width: 5120, height: 1440, visibleHeight: 1410)
        var topology = topology(of: physical, split: true)
        let engine = LayoutEngine()
        let current = LayoutRect(x: 100, y: 100, width: 400, height: 300)
        for half in topology.logicalScreens(of: physical) {
            let zones = LayoutTemplateCatalog.template(id: .fourColumns)
                .resolvedZones(visible: half.visibleFrame, gap: 8)
            for action in LayoutAction.allCases {
                let rect = engine.frame(
                    for: action,
                    visible: half.visibleFrame,
                    gap: 8,
                    current: current,
                    zone: zones.first?.1
                )
                #expect(rect.x >= half.visibleFrame.x - 0.01)
                #expect(rect.maxX <= half.visibleFrame.maxX + 0.01)
                #expect(rect.y >= half.visibleFrame.y - 0.01)
                #expect(rect.maxY <= half.visibleFrame.maxY + 0.01)
            }
            for id in LayoutTemplateID.allCases {
                let zones = LayoutTemplateCatalog.template(id: id)
                    .resolvedZones(visible: half.visibleFrame, gap: 8)
                for (_, rect) in zones {
                    #expect(rect.x >= half.visibleFrame.x - 0.01)
                    #expect(rect.maxX <= half.visibleFrame.maxX + 0.01)
                    #expect(rect.y >= half.visibleFrame.y - 0.01)
                    #expect(rect.maxY <= half.visibleFrame.maxY + 0.01)
                }
            }
        }
        topology.splitDisplayUUIDs = []
        #expect(topology.logicalScreens(of: physical).count == 1)
    }

    // MARK: - helpers

    private static let originX = 20_000.0

    private func screen(
        uuid: String = "A",
        x: Double = 0,
        width: Double,
        height: Double,
        visibleHeight: Double? = nil
    ) -> ScreenTopology.ScreenInfo {
        let frame = LayoutRect(x: x, y: 0, width: width, height: height)
        let visible = LayoutRect(x: x, y: 0, width: width, height: visibleHeight ?? height)
        return .init(
            displayUUID: uuid,
            displayID: 1,
            name: "Wide",
            frame: frame,
            visibleFrame: visible,
            isLandscape: width >= height
        )
    }

    private func topology(of screen: ScreenTopology.ScreenInfo, split: Bool) -> ScreenTopology {
        var topology = ScreenTopology(generation: 1, screens: [screen], primaryHeight: screen.frame.maxY)
        if split { topology.splitDisplayUUIDs = [screen.displayUUID] }
        return topology
    }

    private func hostToggle(_ screen: ScreenTopology.ScreenInfo) -> HostedToggle {
        let host = NSHostingView(rootView: LogicalSplitToggle(screen: screen, isOn: .constant(false)))
        // 說明文字要能完整換行。視窗太矮時約束更新會反覆失效，測試 host 會崩潰。
        let window = AccessibilityRenderProbe.attachToWindow(host, size: CGSize(width: 480, height: 280))
        host.layoutSubtreeIfNeeded()
        return HostedToggle(host: host, window: window)
    }

    private func closeToggle(_ hosted: HostedToggle) {
        hosted.window.orderOut(nil)
        hosted.window.close()
    }

    private func waitForToggle(_ hosted: HostedToggle, visible: Bool) async {
        for _ in 0..<80 {
            hosted.host.layoutSubtreeIfNeeded()
            hosted.window.layoutIfNeeded()
            let found = AccessibilityRenderProbe.containsText("左右各當一台螢幕", in: hosted.host)
                || AccessibilityRenderProbe.containsIdentifier("window-arrangement-logical-split", in: hosted.host)
            if found == visible { return }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeDragFixture(split: Bool) -> DragFixture {
        let frame = LayoutRect(x: Self.originX, y: 0, width: 5120, height: 1440)
        let visible = LayoutRect(x: Self.originX, y: 0, width: 5120, height: 1410)
        let physical = ScreenTopology.ScreenInfo(
            displayUUID: "A", displayID: 1, name: "Wide",
            frame: frame, visibleFrame: visible, isLandscape: true
        )
        // 大半在右半，標題列仍跨過中線一點，游標才能落在左半。
        let window = LayoutRect(x: Self.originX + 2400, y: 200, width: 1800, height: 800)
        return makeFixture(screens: [physical], window: window, split: split ? ["A"] : [])
    }

    private func makeNeighborFixture() -> DragFixture {
        let a = ScreenTopology.ScreenInfo(
            displayUUID: "A", displayID: 1, name: "Main",
            frame: LayoutRect(x: Self.originX, y: 0, width: 1600, height: 1080),
            visibleFrame: LayoutRect(x: Self.originX, y: 0, width: 1600, height: 1050),
            isLandscape: true
        )
        let b = ScreenTopology.ScreenInfo(
            displayUUID: "B", displayID: 2, name: "Wide",
            frame: LayoutRect(x: Self.originX + 1600, y: 0, width: 5120, height: 1440),
            visibleFrame: LayoutRect(x: Self.originX + 1600, y: 0, width: 5120, height: 1410),
            isLandscape: true
        )
        let window = LayoutRect(x: Self.originX + 1700, y: 200, width: 1600, height: 800)
        return makeFixture(screens: [a, b], window: window, split: ["B"])
    }

    private func makeFixture(
        screens: [ScreenTopology.ScreenInfo],
        window: LayoutRect,
        split: Set<String>
    ) -> DragFixture {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? pid_t(101)
        let fake = FakeWindowBackend(
            windows: [
                "w1": .init(
                    ref: WindowRef(token: "w1", pid: pid, bundleID: "com.example.w1", appName: "Safari"),
                    frame: window
                ),
            ],
            focusedToken: "w1"
        )
        let defaults = UserDefaults(suiteName: "split-drag-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = true
        settings.windowArrangementGap = 8
        settings.windowArrangementSplitDisplays = split
        let box = TopologyBox(screens: screens, split: split)
        let manager = WindowManager(
            settings: settings,
            worker: fake,
            captureTopology: { generation in box.topology(generation) }
        )
        let monitor = DragMonitor(worker: fake) { generation in
            var topology = box.topology(generation)
            topology.splitDisplayUUIDs = settings.windowArrangementSplitDisplays
            return topology
        }
        monitor.gapProvider = { 8 }
        monitor.templateProvider = { manager.templateID(for: $0) }
        var preview: LayoutRect?
        monitor.onPreview = { rect, _ in preview = rect }
        monitor.onCommit = { manager.applyDragCommit($0) }
        let fixture = DragFixture(
            manager: manager, fake: fake, monitor: monitor, box: box, preview: { preview }
        )
        fixture.retain(monitor)
        return fixture
    }

    @discardableResult
    private func drag(
        _ fixture: DragFixture,
        to point: CGPoint,
        modifiers: NSEvent.ModifierFlags
    ) async -> LayoutRect? {
        let start = fixture.fake.windows["w1"]!.frame
        let down = CGPoint(x: start.x + 40, y: start.y + start.height - 20)
        fixture.monitor.mouseDown(at: down)
        fixture.fake.windows["w1"]?.frame.x += 12
        fixture.monitor.mouseDragged(at: point, modifiers: modifiers)
        try? await Task.sleep(for: .milliseconds(220))
        fixture.monitor.pointerMoved(screenPoint: point, modifiers: modifiers)
        let preview = fixture.preview()
        fixture.releasedFrame = fixture.fake.windows["w1"]?.frame
        fixture.monitor.mouseUp(at: point, modifiers: modifiers)
        return preview
    }
}

@MainActor
private struct HostedToggle {
    let host: NSView
    let window: NSWindow
}

private final class TopologyBox: @unchecked Sendable {
    var screens: [ScreenTopology.ScreenInfo]
    var split: Set<String>
    init(screens: [ScreenTopology.ScreenInfo], split: Set<String>) {
        self.screens = screens
        self.split = split
    }

    func topology(_ generation: UInt64) -> ScreenTopology {
        var topology = ScreenTopology(
            generation: generation,
            screens: screens,
            primaryHeight: screens.map(\.frame.maxY).max() ?? 1440
        )
        topology.splitDisplayUUIDs = split
        return topology
    }
}

@MainActor
private final class DragFixture {
    let manager: WindowManager
    let fake: FakeWindowBackend
    let monitor: DragMonitor
    let box: TopologyBox
    let preview: () -> LayoutRect?
    var releasedFrame: LayoutRect?
    private var retained: DragMonitor?

    init(
        manager: WindowManager,
        fake: FakeWindowBackend,
        monitor: DragMonitor,
        box: TopologyBox,
        preview: @escaping () -> LayoutRect?
    ) {
        self.manager = manager
        self.fake = fake
        self.monitor = monitor
        self.box = box
        self.preview = preview
    }

    var topology: ScreenTopology {
        var topology = box.topology(1)
        topology.splitDisplayUUIDs = box.split
        return topology
    }

    func retain(_ monitor: DragMonitor) { retained = monitor }
}
