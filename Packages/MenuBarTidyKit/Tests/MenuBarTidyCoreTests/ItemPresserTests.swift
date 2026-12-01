import CoreGraphics
import Foundation
import Testing
@testable import MenuBarTidyKit

final class FakePressEnvironment: PressEnvironment {
    var sameApp = true
    var drawn: DrawnItem? = DrawnItem(frame: CGRect(x: 10, y: 0, width: 40, height: 24))
    var axSuccess = true
    var axElapsed: TimeInterval = 0.01
    var axCalls = 0
    var clickCalls = 0
    var clickPoint: CGPoint? = CGPoint(x: 30, y: 12)
    var clickSucceeds = true
    var windowsAfterAX: Set<CGWindowID> = [1]
    var windowsAfterClick: Set<CGWindowID> = []
    var closedWaitCount = 0
    var blockSecondPress = false
    private var axAlreadySucceeded = false

    func isSameApp(_ item: MenuBarItem) -> Bool { sameApp }
    func waitUntilDrawn(_ item: MenuBarItem) -> DrawnItem? { drawn }

    func axPress(_ drawn: DrawnItem) -> (success: Bool, elapsed: TimeInterval) {
        axCalls += 1
        if blockSecondPress, axAlreadySucceeded {
            return (false, 0)
        }
        if axSuccess { axAlreadySucceeded = true }
        return (axSuccess, axElapsed)
    }

    func windowSnapshot(_ pid: pid_t) -> Set<CGWindowID> { [] }

    func menuWindows(
        _ pid: pid_t, anchor: CGRect, excluding: Set<CGWindowID>, timeout: TimeInterval
    ) -> Set<CGWindowID> {
        if axCalls > 0, clickCalls == 0 { return windowsAfterAX }
        if clickCalls > 0 { return windowsAfterClick }
        return []
    }

    func safeClickPoint(_ item: MenuBarItem) -> CGPoint? { clickPoint }
    func click(at point: CGPoint) -> Bool {
        clickCalls += 1
        return clickSucceeds
    }

    func waitUntilClosed(_ windows: Set<CGWindowID>, pid: pid_t) {
        closedWaitCount += 1
    }
}

@Suite("ItemPresser")
struct ItemPresserTests {
    let item = MenuBarItem(bundleID: "com.example.app", pid: 42, index: 0, label: "Example")

    @Test func prefersAccessibilityThenClick() {
        let env = FakePressEnvironment()
        env.windowsAfterAX = [9]
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        #expect(outcome == .finished(.accessibility))
        #expect(env.axCalls == 1)
        #expect(env.clickCalls == 0)
        #expect(env.closedWaitCount == 1)
    }

    @Test func doesNotRepressWhenAXBlockedSuccessfully() {
        let env = FakePressEnvironment()
        env.axElapsed = ItemPresser.menuTrackingThreshold
        env.windowsAfterAX = []
        env.axSuccess = true
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        #expect(outcome == .finished(.accessibility))
        #expect(env.clickCalls == 0)
    }

    @Test func notDrawnWhenMissing() {
        let env = FakePressEnvironment()
        env.drawn = nil
        #expect(ItemPresser.run(item, preferred: .accessibility, env: env) == .notDrawn)
    }

    @Test func noResponseWhenNothingOpens() {
        let env = FakePressEnvironment()
        env.windowsAfterAX = []
        env.axSuccess = false
        env.clickPoint = nil
        #expect(ItemPresser.run(item, preferred: .accessibility, env: env) == .noResponse)
    }

    @Test func safeClickPointGeometryRejectsOffMenuBar() {
        let displays = [CGRect(x: 0, y: 0, width: 1400, height: 900)]
        #expect(
            !ItemPresser.isInMenuBar(
                CGRect(x: 10, y: 200, width: 40, height: 24),
                displays: displays
            )
        )
        #expect(
            ItemPresser.isInMenuBar(
                CGRect(x: 10, y: 0, width: 40, height: 24),
                displays: displays
            )
        )
    }

    @Test func skipsWhenPidChangedBundle() {
        let env = FakePressEnvironment()
        env.sameApp = false
        #expect(ItemPresser.run(item, preferred: .accessibility, env: env) == .notDrawn)
    }
}
