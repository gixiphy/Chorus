import CoreGraphics
import Foundation
import Testing
@testable import MenuBarTidyKit

@Suite("ClockBridge")
@MainActor
struct ClockBridgeArmTests {
    @Test func armReturnMatchesIsArmedAndDisarmClears() {
        let bridge = ClockBridge(lift: { false }, restore: {})
        #expect(!bridge.isArmed)
        let armed = bridge.arm()
        #expect(bridge.isArmed == armed)
        bridge.disarm()
        #expect(!bridge.isArmed)
        let rearmed = bridge.arm()
        #expect(bridge.isArmed == rearmed)
        bridge.disarm()
    }
}

@Suite("ClockGate")
struct ClockGateTests {
    @Test func onlyHoldsPressOnClock() {
        var gate = ClockGate<Int>()
        gate.clocks = [CGRect(x: 100, y: 0, width: 80, height: 24)]
        gate.menuBars = [CGRect(x: 0, y: 0, width: 1400, height: 24)]
        gate.displays = [CGRect(x: 0, y: 0, width: 1400, height: 900)]
        #expect(gate.down(1, key: 1, at: CGPoint(x: 50, y: 10), refused: false) == .pass)
        #expect(gate.down(2, key: 2, at: CGPoint(x: 120, y: 10), refused: false) == .hold(starts: true))
        #expect(gate.phase == .holding)
    }

    @Test func elsewhereWhileHoldingCancels() {
        var gate = ClockGate<Int>()
        gate.clocks = [CGRect(x: 100, y: 0, width: 80, height: 24)]
        gate.menuBars = [CGRect(x: 0, y: 0, width: 1400, height: 24)]
        gate.displays = [CGRect(x: 0, y: 0, width: 1400, height: 900)]
        _ = gate.down(1, key: 1, at: CGPoint(x: 120, y: 10), refused: false)
        #expect(gate.down(2, key: 2, at: CGPoint(x: 50, y: 10), refused: false) == .passPressed(.cancel))
    }
}

class ScriptedClock: ClockEnvironment, @unchecked Sendable {
    var liftAllowed = true
    var agentAnswers = true
    var panelDelay: TimeInterval = 0.05
    var panelOpenFor: TimeInterval? = 0.2
    private(set) var time: TimeInterval = 0
    private(set) var log: [String] = []
    private(set) var isLifted = false
    private var panelFrom: TimeInterval?
    private var panelUntil: TimeInterval?
    private let pressCancelAt: TimeInterval?

    init(cancelAt: TimeInterval? = nil) {
        pressCancelAt = cancelAt
    }

    func lift() -> Bool {
        guard liftAllowed, !isLifted else { return false }
        isLifted = true
        log.append("lift")
        return true
    }

    func restore() {
        guard isLifted else { return }
        isLifted = false
        log.append("restore")
    }

    func pause(_ seconds: TimeInterval) { time += seconds }
    func now() -> TimeInterval { time }
    func clockFrames() -> [CGRect] { [CGRect(x: 100, y: 0, width: 80, height: 24)] }
    func waitForMenuBarAgent() -> Bool { agentAnswers }

    func centerWindows() -> Set<CGWindowID> {
        guard let panelFrom, time >= panelFrom else { return [] }
        if let panelUntil, time >= panelUntil { return [] }
        return [7]
    }

    func showsPanelControls() -> Bool? { centerWindows().isEmpty ? false : true }
    func menusOpen() -> Bool { false }

    func releaseHeldPress() {
        log.append("release")
        if panelFrom == nil {
            panelFrom = time + panelDelay
            panelUntil = panelOpenFor.map { panelFrom! + $0 }
        }
    }

    func dropHeldPress() { log.append("drop") }
    func sessionEnded() { log.append("ended") }
}

@Suite("ClockEngine", .serialized)
struct ClockEngineTests {
    @Test func restoresOnceAfterPanelCloses() {
        let env = ScriptedClock()
        let engine = ClockEngine(env: env)
        let outcome = engine.run()
        #expect(outcome == .opened)
        #expect(env.log.filter { $0 == "restore" }.count == 1)
        #expect(env.log.contains("lift"))
        #expect(env.log.contains("release"))
    }

    @Test func cancelDropsHeldPress() {
        let env = ScriptedClock()
        let engine = ClockEngine(env: env)
        // Simulate cancel before release by pressing cancel after lift delay path.
        // Run with cancel via engine.pressed before releaseHeldPress happens:
        // We inject cancel during waitForMenuBarAgent window by subclassing pause.
        final class CancelClock: ScriptedClock {
            weak var engine: ClockEngine?
            override func waitForMenuBarAgent() -> Bool {
                engine?.pressed(.cancel)
                return super.waitForMenuBarAgent()
            }
        }
        let cancelEnv = CancelClock()
        let cancelEngine = ClockEngine(env: cancelEnv)
        cancelEnv.engine = cancelEngine
        let outcome = cancelEngine.run()
        #expect(outcome == .cancelled)
        #expect(cancelEnv.log.contains("drop"))
        #expect(cancelEnv.log.filter { $0 == "restore" }.count == 1)
    }

    @Test func notLiftedWhenLiftFails() {
        let env = ScriptedClock()
        env.liftAllowed = false
        let engine = ClockEngine(env: env)
        #expect(engine.run() == .notLifted)
        #expect(env.log.contains("release"))
        #expect(!env.log.contains("lift"))
    }
}
