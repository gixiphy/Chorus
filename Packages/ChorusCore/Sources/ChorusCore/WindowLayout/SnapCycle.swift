import Foundation

/// 半屏快捷鍵的同鍵循環：½ → ⅔ → ⅓ → ½。
///
/// 用步數前進，不從目前幾何反推，所以 App 的最小尺寸把讀回值撐大時也不會卡住。
public enum SnapCycle {
    /// 距上次成功套用超過這個秒數就回到 ½。剛好 2 秒仍算在循環內。
    public static let timeout: TimeInterval = 2
    /// 與視窗管理相同的位置容差。
    public static let tolerance: Double = 2

    /// 上一次成功的循環套用。`step` 是這次寫入所在的步：0＝½、1＝⅔、2＝⅓。
    public struct Memory: Equatable, Sendable {
        public var token: String
        public var half: LayoutAction
        public var step: Int
        public var readBack: LayoutRect
        public var appliedAt: TimeInterval

        public init(
            token: String,
            half: LayoutAction,
            step: Int,
            readBack: LayoutRect,
            appliedAt: TimeInterval
        ) {
            self.token = token
            self.half = half
            self.step = step
            self.readBack = readBack
            self.appliedAt = appliedAt
        }
    }

    public static func isHalf(_ action: LayoutAction) -> Bool {
        switch action {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: return true
        default: return false
        }
    }

    /// 這次應套用的動作，以及它在循環中的步數。條件不合就從 ½ 重來。
    public static func next(
        half: LayoutAction,
        token: String,
        current: LayoutRect,
        now: TimeInterval,
        memory: Memory?
    ) -> (action: LayoutAction, step: Int) {
        guard isHalf(half) else { return (half, 0) }
        guard let memory,
              memory.token == token,
              memory.half == half,
              now - memory.appliedAt <= timeout,
              framesMatch(current, memory.readBack)
        else {
            return (half, 0)
        }
        let step = (memory.step + 1) % 3
        return (action(half: half, step: step), step)
    }

    public static func action(half: LayoutAction, step: Int) -> LayoutAction {
        switch (half, step) {
        case (.leftHalf, 1): return .leftTwoThirds
        case (.leftHalf, 2): return .leftThird
        case (.rightHalf, 1): return .rightTwoThirds
        case (.rightHalf, 2): return .rightThird
        case (.topHalf, 1): return .topTwoThirds
        case (.topHalf, 2): return .topThird
        case (.bottomHalf, 1): return .bottomTwoThirds
        case (.bottomHalf, 2): return .bottomThird
        default: return half
        }
    }

    private static func framesMatch(_ lhs: LayoutRect, _ rhs: LayoutRect) -> Bool {
        abs(lhs.x - rhs.x) <= tolerance
            && abs(lhs.y - rhs.y) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }
}
