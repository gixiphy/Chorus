import AppKit
import ChorusCore
import CoreGraphics

/// 螢幕幾何快照：統一 AppKit（左下原點）與 AX／CG（主螢幕左上原點）轉換。
struct ScreenTopology: Sendable {
    struct ScreenInfo: Sendable, Equatable {
        var displayUUID: String
        var displayID: CGDirectDisplayID
        /// 系統給的裝置名稱（「ASUS VS207」「內建 Retina 顯示器」），介面上用它指認螢幕。
        var name: String
        var frame: LayoutRect
        var visibleFrame: LayoutRect
        var isLandscape: Bool
        /// nil＝整台實體螢幕；左右半區只在排版時從實體螢幕推導。
        var half: LogicalHalf? = nil

        enum LogicalHalf: Sendable, Equatable {
            case left, right
        }

        /// 分區版型都是直欄切法，直立螢幕切下去只剩窄條，改用選單的直立操作；橫向螢幕一律提供。
        var supportsZoneTemplates: Bool { isLandscape }

        /// 沿用四欄推薦的 3.2 門檻，不另寫一個數字。
        var supportsLogicalSplit: Bool {
            LayoutTemplateCatalog.secondaryRecommendation(
                aspectRatio: frame.width / max(frame.height, 1)
            ) == .fourColumns
        }
    }

    var generation: UInt64
    var screens: [ScreenInfo]
    /// 主螢幕高度（CG 座標轉換用）。
    var primaryHeight: Double
    /// 使用者開啟左右切分的實體螢幕 UUID。比例不合格時仍保留，只是不切。
    var splitDisplayUUIDs: Set<String> = []

    static func capture(generation: UInt64) -> ScreenTopology {
        let primaryHeight = Double(CGDisplayBounds(CGMainDisplayID()).height)
        let screens: [ScreenInfo] = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            let frame = LayoutRect(cgRect: screen.frame)
            let visible = LayoutRect(cgRect: screen.visibleFrame)
            return ScreenInfo(
                displayUUID: Self.stableUUID(for: displayID),
                displayID: displayID,
                name: screen.localizedName,
                frame: frame,
                visibleFrame: visible,
                isLandscape: frame.width >= frame.height
            )
        }
        return ScreenTopology(generation: generation, screens: screens, primaryHeight: primaryHeight)
    }

    func screen(containing rect: LayoutRect) -> ScreenInfo? {
        screens.max { a, b in
            area(a.visibleFrame.intersection(rect)) < area(b.visibleFrame.intersection(rect))
        }
    }

    func screen(containingPointX x: Double, y: Double) -> ScreenInfo? {
        screens.first { $0.frame.contains(x, y) || containsInclusive($0.frame, x, y) }
    }

    func screen(uuid: String) -> ScreenInfo? {
        screens.first { $0.displayUUID == uuid }
    }

    /// 已開啟且比例合格才切；換成較低比例或轉直立時自動停用，設定保留。
    func logicalScreens(of screen: ScreenInfo) -> [ScreenInfo] {
        guard splitDisplayUUIDs.contains(screen.displayUUID), screen.supportsLogicalSplit else {
            return [screen]
        }
        let midX = splitMidX(of: screen)
        let leftFrame = LayoutRect(
            x: screen.frame.x,
            y: screen.frame.y,
            width: midX - screen.frame.x,
            height: screen.frame.height
        )
        let rightFrame = LayoutRect(
            x: midX,
            y: screen.frame.y,
            width: screen.frame.maxX - midX,
            height: screen.frame.height
        )
        return [
            halfScreen(screen, half: .left, frame: leftFrame),
            halfScreen(screen, half: .right, frame: rightFrame),
        ]
    }

    /// 重疊面積大的那一半；相等歸左。沒切分時回傳實體螢幕。
    func logicalScreen(containing rect: LayoutRect) -> ScreenInfo? {
        guard let physical = screen(containing: rect) else { return nil }
        let halves = logicalScreens(of: physical)
        guard halves.count == 2 else { return physical }
        let leftArea = area(halves[0].visibleFrame.intersection(rect))
        let rightArea = area(halves[1].visibleFrame.intersection(rect))
        return rightArea > leftArea ? halves[1] : halves[0]
    }

    /// 游標所在半區。x 落在中線上歸右。沒切分時回傳原螢幕。
    func logicalScreen(of screen: ScreenInfo, atX x: Double) -> ScreenInfo {
        let halves = logicalScreens(of: screen)
        guard halves.count == 2 else { return screen }
        return x >= splitMidX(of: screen) ? halves[1] : halves[0]
    }

    /// 中線取實體 frame 的一半並向下取整，左右相接、不重疊。
    private func splitMidX(of screen: ScreenInfo) -> Double {
        floor(screen.frame.x + screen.frame.width / 2)
    }

    private func halfScreen(
        _ screen: ScreenInfo,
        half: ScreenInfo.LogicalHalf,
        frame: LayoutRect
    ) -> ScreenInfo {
        var halfScreen = screen
        halfScreen.half = half
        halfScreen.frame = frame
        halfScreen.visibleFrame = screen.visibleFrame.intersection(frame)
            ?? LayoutRect(x: frame.x, y: frame.y, width: 0, height: 0)
        halfScreen.isLandscape = frame.width >= frame.height
        return halfScreen
    }

    /// AppKit（左下）→ AX（主螢幕左上、Y 向下）。
    func toAX(_ rect: LayoutRect) -> (origin: CGPoint, size: CGSize) {
        let origin = CGPoint(x: rect.x, y: primaryHeight - rect.maxY)
        let size = CGSize(width: rect.width, height: rect.height)
        return (origin, size)
    }

    /// AX → AppKit。
    func fromAX(origin: CGPoint, size: CGSize) -> LayoutRect {
        LayoutRect(
            x: Double(origin.x),
            y: primaryHeight - Double(origin.y) - Double(size.height),
            width: Double(size.width),
            height: Double(size.height)
        )
    }

    private func area(_ rect: LayoutRect?) -> Double {
        guard let rect else { return 0 }
        return rect.width * rect.height
    }

    private func containsInclusive(_ rect: LayoutRect, _ x: Double, _ y: Double) -> Bool {
        x >= rect.x && x <= rect.maxX && y >= rect.y && y <= rect.maxY
    }

    static func stableUUID(for id: CGDirectDisplayID) -> String {
        if let uuidRef = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuidRef) as String
        }
        return "display-\(id)"
    }
}

extension LayoutRect {
    init(cgRect: CGRect) {
        self.init(
            x: Double(cgRect.origin.x),
            y: Double(cgRect.origin.y),
            width: Double(cgRect.size.width),
            height: Double(cgRect.size.height)
        )
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
