import Foundation
import Testing
@testable import ChorusCore

@Suite("SnapCycle")
struct SnapCycleTests {
    private let frame = LayoutRect(x: 10, y: 10, width: 400, height: 300)

    @Test("四個方向連按四次是 ½、⅔、⅓、½", arguments: [
        LayoutAction.leftHalf, .rightHalf, .topHalf, .bottomHalf,
    ])
    func fourPressesCycle(half: LayoutAction) {
        var memory: SnapCycle.Memory?
        var actions: [LayoutAction] = []
        for _ in 0..<4 {
            let next = SnapCycle.next(
                half: half,
                token: "w1",
                current: memory?.readBack ?? frame,
                now: 100,
                memory: memory
            )
            actions.append(next.action)
            memory = SnapCycle.Memory(
                token: "w1",
                half: half,
                step: next.step,
                readBack: frame,
                appliedAt: 100
            )
        }
        #expect(actions == [
            half,
            SnapCycle.action(half: half, step: 1),
            SnapCycle.action(half: half, step: 2),
            half,
        ])
        #expect(actions[1] != half)
        #expect(actions[2] != half)
        #expect(actions[1] != actions[2])
    }

    @Test("換視窗、剛好超過 2 秒、拖動後回到 ½")
    func resetsToHalf() {
        let memory = SnapCycle.Memory(
            token: "w1", half: .leftHalf, step: 0, readBack: frame, appliedAt: 100
        )
        let switched = SnapCycle.next(
            half: .leftHalf, token: "w2", current: frame, now: 101, memory: memory
        )
        #expect(switched.action == .leftHalf)
        #expect(switched.step == 0)

        let exactlyTwo = SnapCycle.next(
            half: .leftHalf, token: "w1", current: frame, now: 102, memory: memory
        )
        #expect(exactlyTwo.action == .leftTwoThirds)

        let expired = SnapCycle.next(
            half: .leftHalf, token: "w1", current: frame, now: 102.001, memory: memory
        )
        #expect(expired.action == .leftHalf)

        var dragged = frame
        dragged.x += 40
        let moved = SnapCycle.next(
            half: .leftHalf, token: "w1", current: dragged, now: 101, memory: memory
        )
        #expect(moved.action == .leftHalf)
    }

    @Test("讀回值在容差內仍前進，差超過 2 pt 就回到 ½")
    func readBackTolerance() {
        let memory = SnapCycle.Memory(
            token: "w1", half: .rightHalf, step: 1, readBack: frame, appliedAt: 50
        )
        var within = frame
        within.width += 2
        let kept = SnapCycle.next(
            half: .rightHalf, token: "w1", current: within, now: 51, memory: memory
        )
        #expect(kept.action == .rightThird)

        var beyond = frame
        beyond.width += 2.1
        let reset = SnapCycle.next(
            half: .rightHalf, token: "w1", current: beyond, now: 51, memory: memory
        )
        #expect(reset.action == .rightHalf)
    }
}
