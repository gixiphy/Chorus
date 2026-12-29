import Foundation
import Testing
@testable import ChorusCore

@Suite("工作結束後更新額度")
struct QuotaWorkTrackerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let claude = "Claude Code"
    private let codex = "Codex"
    private let opencode = "OpenCode"

    private func T(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    private struct World {
        struct Tree {
            var engine: String
            var alive: ClosedRange<Double>
            var busy: [ClosedRange<Double>]
        }

        var logs: [(at: Double, engine: String, path: String)] = []
        var commits: [(at: Double, count: Int)] = []
        var terminals: [Tree] = []
        var orca: [(engine: String, span: ClosedRange<Double>)] = []
        var lease: (Double) -> Bool = { _ in false }
        var manual: [Double] = []
        var queryLength = 5.0
        var ownCommits = 0
        var scanPhase = 0.0
        var orcaPhase = 13.0
        var horizon = 3600.0
        var t0: Date

        func run() -> (all: [Double], auto: [Double]) {
            var commits = commits
            var tracker = QuotaWorkTracker(start: t0)
            var all: [Double] = []
            var auto: [Double] = []
            var busyUntil: Double?
            var isAuto = false
            var orcaNow: Set<String> = []
            var planner = AgentProcessActivityPlanner.State()

            func begin(_ t: Double, auto byRule: Bool) {
                all.append(t)
                if byRule { auto.append(t) }
                isAuto = byRule
                busyUntil = t + queryLength
                if ownCommits > 0 { commits.append((t + 1, ownCommits)) }
            }

            var t = 0.0
            while t <= horizon {
                if let end = busyUntil, t >= end {
                    busyUntil = nil
                    if isAuto { tracker.refreshed(at: t0.addingTimeInterval(t)) }
                }
                if manual.contains(t), busyUntil == nil { begin(t, auto: false) }
                if t.truncatingRemainder(dividingBy: 30) == orcaPhase {
                    orcaNow = Set(orca.filter { $0.span.contains(t) }.map(\.engine))
                }
                if t.truncatingRemainder(dividingBy: 30) == scanPhase {
                    var samples: [String: AgentSessionSample] = [:]
                    for log in logs where log.at <= t {
                        samples[log.path] = .init(
                            id: log.path, engine: log.engine,
                            lastWrite: max(samples[log.path]?.lastWrite ?? .distantPast, t0.addingTimeInterval(log.at))
                        )
                    }
                    let done = commits.filter { $0.at <= t }
                    if let last = done.map(\.at).max() {
                        samples["oc.db-wal"] = .init(id: "oc.db-wal", engine: "OpenCode", lastWrite: t0.addingTimeInterval(last))
                    }
                    let step = AgentProcessActivityPlanner.step(
                        planner,
                        snapshot: .init(samples: terminals.enumerated().filter { $0.element.alive.contains(t) }.map { index, tree in
                            let busy = tree.busy.reduce(0.0) { $0 + max(0, min($1.upperBound, t) - $1.lowerBound) }
                            return AgentProcessSample(
                                pid: Int32(index + 10), engine: tree.engine, agentID: tree.engine,
                                treeCPUSeconds: busy * 0.064 + (t - tree.alive.lowerBound) * 0.008
                            )
                        }, sampledAt: t0.addingTimeInterval(t))
                    )
                    planner = step.state
                    if tracker.scan(
                        logs: Array(samples.values),
                        commits: ["oc.db-wal": UInt32(100 + done.reduce(0) { $0 + $1.count })],
                        terminals: step.samples,
                        orca: orcaNow,
                        held: !orcaNow.isEmpty || lease(t),
                        isRefreshing: busyUntil != nil,
                        at: t0.addingTimeInterval(t)
                    ) {
                        begin(t, auto: true)
                    }
                }
                t += 1
            }
            return (all, auto)
        }
    }

    private func writes(_ engine: String, _ path: String, _ span: ClosedRange<Double>, every: Double = 5) -> [(at: Double, engine: String, path: String)] {
        (Array(stride(from: span.lowerBound, to: span.upperBound, by: every)) + [span.upperBound]).map { ($0, engine, path) }
    }

    private func world() -> World { World(t0: t0) }

    @Test("常見收工情境各更新一次")
    func commonFinishes() {
        for phase in stride(from: 1.0, through: 29, by: 7) {
            var w = world()
            w.orcaPhase = phase
            w.logs = writes(claude, "a", 40...400)
            w.orca = [(claude, 38...401)]
            let got = w.run().all
            #expect(got.count == 1 && (460...490).contains(got[0]), "Orca 相位 \(phase) → \(got)")
        }

        var w = world()
        w.logs = writes(claude, "a", 40...400)
        w.terminals = [.init(engine: claude, alive: 5...3600, busy: [38...401])]
        var got = w.run().all
        #expect(got.count == 1 && (460...490).contains(got[0]))

        w.logs = writes(claude, "a", 40...100) + writes(claude, "a", 220...400)
        got = w.run().all
        #expect(got.count == 1 && got[0] >= 460)

        w = world()
        w.logs = writes(codex, "a", 40...400)
        got = w.run().all
        #expect(got.count == 1 && (580...610).contains(got[0]))

        w.logs += writes(claude, "b", 500...700)
        got = w.run().all
        #expect(got.count == 1 && (880...910).contains(got[0]))

        w = world()
        w.commits = stride(from: 40.0, through: 400, by: 4).map { ($0, 4) }
        got = w.run().all
        #expect(got.count == 1 && (580...610).contains(got[0]))
    }

    @Test("閒置不查額度")
    func idleDoesNotRefresh() {
        var w = world()
        w.commits = stride(from: 27.0, through: 3600, by: 300).map { ($0, 1) }
        w.terminals = [
            .init(engine: claude, alive: 0...3600, busy: []),
            .init(engine: "Aider", alive: 0...3600, busy: []),
        ]
        #expect(w.run().all.isEmpty)
        w.ownCommits = 40
        w.manual = [100]
        #expect(w.run().all.count == 2)
    }

    @Test("審查阻塞項的時間線")
    func reviewBlockers() {
        var w = world()
        w.logs = writes(claude, "bg", 31...31) + writes(claude, "bg", 75...155) + writes(claude, "tty", 31...34, every: 1)
        w.terminals = [.init(engine: claude, alive: 0...3600, busy: [31...45])]
        var got = w.run().all
        #expect(got.count == 1 && got[0] >= 335 && got[0] <= 365)

        w.logs = writes(claude, "bg", 31...31) + writes(claude, "bg", 155...155) + writes(claude, "tty", 31...34, every: 1)
        got = w.run().all
        #expect(got.count == 2 && got[1] >= 335 && got[1] <= 365)

        w = world()
        w.logs = writes(claude, "a", 10...34)
        w.terminals = [.init(engine: claude, alive: 5...3600, busy: [8...35])]
        got = w.run().all
        #expect(got.count == 1 && (94...124).contains(got[0]))

        w = world()
        w.commits = [(29, 2), (31, 2)]
        got = w.run().all
        #expect(got.count == 1 && (211...240).contains(got[0]))
        for split in [(1, 3), (3, 1), (2, 1), (4, 0)] {
            w.commits = [(29, split.0), (31, split.1)].filter { $0.1 > 0 }
            #expect(w.run().all.count == 1)
        }

        w = world()
        w.manual = [5]
        w.queryLength = 40
        w.commits = [(15, 4), (215, 4)]
        #expect(w.run().all.count == 2)

        w.commits = []
        w.logs = [(15, codex, "a"), (215, codex, "a")]
        got = w.run().all
        #expect(got.count == 3 && got[2] >= 395)

        w.logs = []
        w.commits = [(15, 4), (215, 4)]
        w.orca = [(opencode, 205...216)]
        w.orcaPhase = 0
        got = w.run().all
        #expect(got.count >= 2 && got.last! >= 216)
    }

    @Test("前次審查：途中收工、背景 180 秒、單輪短工作、租約清除")
    func previousReviewCases() {
        var w = world()
        w.manual = [5]
        w.queryLength = 35
        w.logs = writes(codex, "a", 1...10)
        w.orca = [(codex, 0...10)]
        w.orcaPhase = 0
        var got = w.run().all
        #expect(got.count == 2 && got[1] >= 70 && got[1] <= 100)

        w = world()
        w.logs = writes(claude, "bg", 0...0) + writes(claude, "bg", 120...120)
        w.logs = w.logs.map { ($0.at + 1, $0.engine, $0.path) }
        got = w.run().all
        #expect(got.count == 1 && got[0] >= 301)

        w.orca = [(codex, 0...100)]
        got = w.run().all
        #expect(got.count == 1 && got[0] >= 301)

        w = world()
        w.commits = stride(from: 2.0, through: 20, by: 2).map { ($0, 3) }
        got = w.run().all
        #expect(got.count == 1 && got[0] == 210)

        w = world()
        w.lease = { $0 < 1200 }
        #expect(w.run().all == [1200])
    }

    @Test("Orca 短工作兩種查詢相位都恰好更新一次")
    func orcaShortWorkBothPhases() {
        // 審查案例：第 25 秒寫到第 80 秒收工。log 在整 30 秒掃，Orca 相位 13 與 0。
        var delays: [Double] = []
        for phase in [13.0, 0.0] {
            var w = world()
            w.orcaPhase = phase
            w.scanPhase = 0
            w.logs = writes(claude, "a", 25...80)
            w.orca = [(claude, 25...80)]
            w.horizon = 400
            let got = w.run().all
            #expect(got.count == 1, "相位 \(phase) → \(got)")
            if let at = got.first { delays.append(at - 80) }
        }
        #expect(Set(delays) == [70, 130], "收工後 \(delays)")

        for length in [25.0, 40, 55, 80] {
            for phase in [0.0, 15] {
                var w = world()
                w.orcaPhase = phase
                w.scanPhase = 0
                w.logs = writes(claude, "a", 10...(10 + length))
                w.orca = [(claude, 10...(10 + length))]
                w.horizon = 400
                let got = w.run().all
                #expect(got.count == 1, "長度 \(length) 相位 \(phase) → \(got)")
            }
        }
    }

    @Test("固定種子的隨機情境每段收工後恰好更新一次")
    func randomSpells() {
        struct RNG: RandomNumberGenerator {
            var s: UInt64
            mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
        }
        var bad = 0
        for seed in 1...3000 {
            var g = RNG(s: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
            var w = world()
            w.scanPhase = Double(Int.random(in: 0..<30, using: &g))
            w.orcaPhase = Double(Int.random(in: 0..<30, using: &g))
            w.commits = stride(from: 27.0, through: 6000, by: 300).map { ($0, 1) }
            var t = Double(Int.random(in: 20...90, using: &g))
            var ends: [(start: Double, end: Double)] = []
            for index in 0..<4 {
                let start = t
                let end = t + Double(Int.random(in: 1...400, using: &g))
                let engine = [claude, codex, opencode].randomElement(using: &g)!
                if engine == opencode {
                    w.commits += stride(from: start, through: end, by: 3).map { ($0, 3) } + [(end, 3)]
                } else {
                    w.logs += writes(engine, "\(index)", start...end, every: Double(Int.random(in: 1...40, using: &g)))
                }
                switch Int.random(in: 0..<3, using: &g) {
                case 0: w.orca.append((engine, start...end))
                case 1: w.terminals.append(.init(engine: engine, alive: max(0, start - 10)...(end + 200), busy: [start...end]))
                default: break
                }
                ends.append((start, end))
                t = end + Double(Int.random(in: 360...700, using: &g))
            }
            w.horizon = t
            let fired = w.run().all
            let once = ends.allSatisfy { spell in fired.filter { $0 > spell.end && $0 <= spell.end + 215 }.count == 1 }
            let during = ends.contains { spell in fired.contains { (spell.start...spell.end).contains($0) } }
            if !once || during || fired.count != ends.count { bad += 1 }
        }
        #expect(bad == 0)
    }
}
