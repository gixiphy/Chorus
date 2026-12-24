import AppKit
import ApplicationServices
import ChorusCore

/// 監聽視窗拖曳，驅動 SnapDragSession 與預覽；放開時回呼提交候選。
@MainActor
final class DragMonitor {
    struct Commit {
        var candidate: SnapResolver.Candidate
        var token: String
        /// 只有切分時才帶游標所在半區；沒切分時是 nil。
        var area: ScreenTopology.ScreenInfo? = nil
    }

    var onCommit: ((Commit) -> Void)?
    var onPreview: ((LayoutRect?, String?) -> Void)?
    var templateProvider: ((ScreenTopology.ScreenInfo) -> LayoutTemplateID)?
    var gapProvider: (() -> Double)?
    var excludedBundleIDs: (() -> Set<String>)?

    private let worker: any WindowBackend
    private let captureTopology: (UInt64) -> ScreenTopology
    private var session = SnapDragSession()
    private var monitors: [Any] = []
    private var dragToken: String?
    private var dragStartFrame: LayoutRect?
    private var mouseDownPoint: CGPoint?
    private var recognizedDrag = false
    private var topologyGeneration: UInt64 = 0
    private var startedAt: ContinuousClock.Instant?
    private var commitArea: ScreenTopology.ScreenInfo?
    private let clock = ContinuousClock()
    private let moveThreshold: CGFloat = 4

    init(
        worker: any WindowBackend,
        captureTopology: @escaping (UInt64) -> ScreenTopology = { ScreenTopology.capture(generation: $0) }
    ) {
        self.worker = worker
        self.captureTopology = captureTopology
    }

    func start() {
        guard monitors.isEmpty else { return }
        guard AXIsProcessTrusted() else { return }

        let mask: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors = []
        resetDrag()
        onPreview?(nil, nil)
    }

    /// 這個螢幕座標是不是落在我們自己的視窗上。
    ///
    /// 只用 AppKit 的資訊（主執行緒上就答得出來），不碰 AX——會死鎖的正是 AX。
    /// `NSEvent.mouseLocation` 與 `NSWindow.frame` 都是左下原點的螢幕座標，
    /// 可以直接比。
    private func isOverOwnWindow(_ point: CGPoint) -> Bool {
        // modal（開啟／儲存面板、alert）期間一律不追蹤：這時的點擊不可能是
        // 在拖別的 App 的視窗，而合成點擊的座標也未必有意義。
        if NSApp.modalWindow != nil { return true }
        return NSApp.windows.contains { window in
            window.isVisible && window.frame.contains(point)
        }
    }

    func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDown(at: NSEvent.mouseLocation)
        case .leftMouseDragged:
            mouseDragged(at: NSEvent.mouseLocation, modifiers: event.modifierFlags)
        case .leftMouseUp:
            mouseUp(at: NSEvent.mouseLocation, modifiers: event.modifierFlags)
        case .flagsChanged:
            if recognizedDrag {
                pointerMoved(screenPoint: NSEvent.mouseLocation, modifiers: event.modifierFlags)
            }
        case .keyDown:
            if event.keyCode == 53, recognizedDrag {
                session.cancel()
                onPreview?(nil, nil)
            }
        default:
            break
        }
    }

    func mouseDown(at point: CGPoint) {
        resetDrag()
        // 點在自己的視窗上就不要追蹤——**而且一定要在進 AX queue 之前擋掉**。
        //
        // `AXUIElementCopyElementAtPosition` 會回頭問「擁有這個點的行程」；那個
        // 行程是我們自己時，它需要主執行緒回答，但主執行緒正卡在 `queue.sync`
        // 等 AX queue。libdispatch 偵測到這個循環就直接 trap（EXC_BREAKPOINT），
        // 不是逾時、沒有 error，就是閃退。
        //
        // `AXWindowWorker.checkManageable` 的自我 pid 檢查救不了：它在那個查詢
        // **之後**才跑，而查詢本身就已經死了。
        //
        // 實際踩到的路徑：開啟／儲存面板（匯入照片、匯出診斷包）是 NSRemoteView
        // 承載的，點下去時 ViewBridge 會對宿主視窗補一個合成點擊
        // （`_sendWindowFakeClick`），本機 monitor 收到就進這裡。
        guard !isOverOwnWindow(point) else { return }
        mouseDownPoint = point
        do {
            let excluded = excludedBundleIDs?() ?? []
            let topology = bumpTopology()
            // 先問游標下的視窗：拖背景視窗時，這一刻的聚焦視窗還是別人
            let ref = try (try? worker.window(
                atX: Double(point.x), y: Double(point.y), topology: topology, excludingBundleIDs: excluded
            )) ?? worker.focusedExternalWindow(excludingBundleIDs: excluded)
            let frame = try worker.getFrame(token: ref.token, topology: topology)
            dragToken = ref.token
            dragStartFrame = frame
        } catch {
            dragToken = nil
            dragStartFrame = nil
        }
    }

    func mouseDragged(at point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        guard let down = mouseDownPoint, let token = dragToken, let start = dragStartFrame else { return }

        if !recognizedDrag {
            let dx = abs(point.x - down.x)
            let dy = abs(point.y - down.y)
            guard dx >= moveThreshold || dy >= moveThreshold else { return }
            let topology = bumpTopology()
            guard let current = try? worker.getFrame(token: token, topology: topology) else { return }
            let sizeDelta = abs(current.width - start.width) + abs(current.height - start.height)
            let posDelta = abs(current.x - start.x) + abs(current.y - start.y)
            guard posDelta >= 3, sizeDelta < 6 else { return }
            recognizedDrag = true
            ChorusLog.window.info("拖曳開始：\(token)")
            startedAt = clock.now
            session.beginDrag(at: .zero)
        }

        pointerMoved(screenPoint: point, modifiers: modifiers)
    }

    func mouseUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        defer {
            onPreview?(nil, nil)
            resetDrag()
        }
        guard recognizedDrag, let token = dragToken else {
            // 選字、拉捲軸也會走到這裡，所以只留 debug；查「拖了沒反應」時才看
            if let down = mouseDownPoint, let dragToken {
                ChorusLog.window.debug("拖曳未認定為搬視窗：\(dragToken) 游標位移 \(Int(point.x - down.x)),\(Int(point.y - down.y))")
            }
            return
        }
        pointerMoved(screenPoint: point, modifiers: modifiers)
        let shift = modifiers.contains(.shift)
        if let candidate = session.mouseUp(now: elapsed(), shiftDown: shift) {
            ChorusLog.window.info("拖曳放開 → \(candidate.action?.rawValue ?? candidate.zoneID ?? "?")")
            onCommit?(Commit(candidate: candidate, token: token, area: commitArea))
        } else {
            ChorusLog.window.info("拖曳放開：沒有吸附候選")
        }
    }

    func pointerMoved(screenPoint: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard recognizedDrag else { return }
        let topology = bumpTopology()
        let shift = modifiers.contains(.shift)
        let x = Double(screenPoint.x)
        let y = Double(screenPoint.y)
        guard let physical = topology.screen(containingPointX: x, y: y) else {
            commitArea = nil
            onPreview?(nil, nil)
            return
        }
        let screenInfo = topology.logicalScreen(of: physical, atX: x)
        commitArea = screenInfo.half == nil ? nil : screenInfo

        let edge = SnapResolver.ScreenMetrics(frame: screenInfo.frame, isLandscape: screenInfo.isLandscape)
        var zoneContext: SnapDragSession.ZoneContext?
        if shift, screenInfo.supportsZoneTemplates {
            let templateID = templateProvider?(screenInfo) ?? .centerStage
            zoneContext = SnapDragSession.ZoneContext(
                template: LayoutTemplateCatalog.template(id: templateID),
                visible: screenInfo.visibleFrame,
                gap: gapProvider?() ?? 8
            )
        }

        let update = session.updatePointer(
            x: x,
            y: y,
            shiftDown: shift,
            now: elapsed(),
            edgeScreen: edge,
            zoneContext: zoneContext
        )

        guard let candidate = update.preview else {
            onPreview?(nil, nil)
            return
        }

        let gap = gapProvider?() ?? 8
        let engine = LayoutEngine()
        if let zoneID = candidate.zoneID, let templateID = candidate.templateID {
            let template = LayoutTemplateCatalog.template(id: templateID)
            if let match = template.resolvedZones(visible: screenInfo.visibleFrame, gap: gap)
                .first(where: { $0.0.id == zoneID }) {
                onPreview?(match.1, previewTitle(for: match.0))
            } else {
                onPreview?(nil, nil)
            }
        } else if let action = candidate.action {
            let rect = engine.frame(for: action, visible: screenInfo.visibleFrame, gap: gap)
            onPreview?(rect, previewTitle(for: action))
        } else {
            onPreview?(nil, nil)
        }
    }

    private func previewTitle(for zone: LayoutZone) -> String {
        switch zone.id {
        case "left": return "左"
        case "center": return "中央主區"
        case "right": return "右"
        case "primary": return "主區"
        case "side": return "側欄"
        case "sideTop": return "上側窗"
        case "sideBottom": return "下側窗"
        case "reading": return "中央閱讀"
        case "col1": return "第 1 欄"
        case "col2": return "第 2 欄"
        case "col3": return "第 3 欄"
        case "col4": return "第 4 欄"
        default: return zone.id
        }
    }

    private func previewTitle(for action: LayoutAction) -> String {
        switch action {
        case .leftHalf: return "左半"
        case .rightHalf: return "右半"
        case .topHalf: return "上半"
        case .bottomHalf: return "下半"
        case .topLeft: return "左上"
        case .topRight: return "右上"
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        case .leftThird: return "左 1/3"
        case .centerThird: return "中 1/3"
        case .rightThird: return "右 1/3"
        case .leftTwoThirds: return "左 2/3"
        case .centerTwoThirds: return "中 2/3"
        case .rightTwoThirds: return "右 2/3"
        case .leftThreeFourths: return "左 3/4"
        case .rightThreeFourths: return "右 3/4"
        case .maximize: return "填滿"
        default: return action.rawValue
        }
    }

    private func elapsed() -> Duration {
        guard let startedAt else { return .zero }
        return clock.now - startedAt
    }

    private func bumpTopology() -> ScreenTopology {
        topologyGeneration &+= 1
        return captureTopology(topologyGeneration)
    }

    private func resetDrag() {
        session.endDrag()
        dragToken = nil
        dragStartFrame = nil
        mouseDownPoint = nil
        recognizedDrag = false
        startedAt = nil
        commitArea = nil
    }
}
