import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("SystemStats HTTP")
struct SystemStatsHTTPTests {
    @Test func defaultHandlersReturn503ForStats() async throws {
        let handlers = AutomationHTTPTransport.Handlers(
            state: { .init(status: 200, json: "{}") },
            scenes: { .init(status: 200, json: "[]") },
            doctor: { .init(status: 200, json: "{}") },
            execute: { _, _ in .init(status: 200, json: "{}") },
            eventStreamsActive: { _ in }
        )
        let response = try #require(await AutomationHTTPTransport.routeKeepAwakeForTesting(
            method: "GET", path: "/v1/stats", body: Data(), handlers: handlers
        ))
        #expect(response.status == 503)
    }

    @Test func wiredHandlerReturnsDecodableReport() async throws {
        let report = SystemStatsReport(sampledAt: Date(timeIntervalSince1970: 0), cpu: 12)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = String(data: try encoder.encode(report), encoding: .utf8)!
        let handlers = AutomationHTTPTransport.Handlers(
            state: { .init(status: 200, json: "{}") },
            scenes: { .init(status: 200, json: "[]") },
            doctor: { .init(status: 200, json: "{}") },
            execute: { _, _ in .init(status: 200, json: "{}") },
            eventStreamsActive: { _ in },
            systemStats: { .init(status: 200, json: json) }
        )
        let response = try #require(await AutomationHTTPTransport.routeKeepAwakeForTesting(
            method: "GET", path: "/v1/stats", body: Data(), handlers: handlers
        ))
        #expect(response.status == 200)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SystemStatsReport.self, from: Data(response.json.utf8))
        #expect(decoded.cpu == 12)
        #expect(decoded.schema == 1)
    }

    @Test func missingBearerTokenIsRejectedBySharedGate() {
        #expect(AutomationHTTPTransport.bearerTokenForTesting(nil) == nil)
        #expect(AutomationHTTPTransport.bearerTokenForTesting("Bearer ok") == "ok")
    }

    @Test func disabledModuleReturns409() {
        let response = SystemMonitorOneShot.statsResponse(
            enabled: false,
            report: SystemStatsReport(sampledAt: Date())
        )
        #expect(response.status == 409)
        #expect(response.json.contains("monitor_disabled"))
    }

    @Test func oneShotSingleFlightCacheAndMetricKeys() async throws {
        let recorder = RecordingSampler()
        let clock = StatsTestClock(start: 0)
        let sleeper = MutableSleeper()
        let oneShot = SystemMonitorOneShot(
            sampler: recorder,
            sleep: { duration in
                await recorder.markSleep()
                await sleeper.sleep(duration)
            },
            now: { clock.value }
        )

        let firstTask = Task { await oneShot.report(metrics: [.cpu]) }
        for _ in 0..<100 {
            if await recorder.sequence.contains("sleep") { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let secondTask = Task { await oneShot.report(metrics: [.cpu]) }
        await sleeper.releaseAll()
        let reportA = await firstTask.value
        let reportB = await secondTask.value
        #expect(reportA.cpu == 12)
        #expect(reportB.cpu == 12)
        var sequence = await recorder.sequence
        #expect(sequence.filter { $0 == "reset" }.count == 1)
        #expect(sequence.filter { $0 == "sleep" }.count == 1)
        #expect(sequence.filter { $0.hasPrefix("sample") }.count == 2)

        clock.value = 0.5
        let cached = await oneShot.report(metrics: [.cpu])
        #expect(cached.cpu == 12)
        sequence = await recorder.sequence
        #expect(sequence.filter { $0 == "reset" }.count == 1)

        let peerTask = Task {
            await oneShot.report(metrics: SystemMonitorMetric.peerSummaryMetrics)
        }
        for _ in 0..<100 {
            if await recorder.sequence.filter({ $0 == "sleep" }).count >= 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        await sleeper.releaseAll()
        let peerReport = await peerTask.value
        #expect(peerReport.cpu == 12)
        #expect(peerReport.memory != nil)
        #expect(peerReport.thermal == .nominal)
        sequence = await recorder.sequence
        #expect(sequence.filter { $0 == "reset" }.count == 2)

        clock.value = 3
        let withProcessesTask = Task {
            await oneShot.report(metrics: [.cpu, .processes])
        }
        for _ in 0..<100 {
            if await recorder.sequence.filter({ $0 == "sleep" }).count >= 3 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        await sleeper.releaseAll()
        let withProcesses = await withProcessesTask.value
        #expect(withProcesses.cpu == 12)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(withProcesses)
        #expect(String(data: data, encoding: .utf8)?.contains("processes") != true)
    }
}

private actor RecordingSampler: SystemMonitorSampling {
    private(set) var sequence: [String] = []

    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial {
        sequence.append("sample:\(request.sources.map(\.rawValue).sorted().joined(separator: ","))")
        var partial = SystemMonitorPartial()
        if request.metrics.contains(.cpu) {
            partial.cpu = .sampled(12)
        }
        if request.metrics.contains(.memory) {
            partial.memory = .sampled(MemoryUsage(
                totalBytes: 100,
                usedBytes: 40,
                compressedBytes: 0,
                swapUsedBytes: 0
            ))
        }
        if request.metrics.contains(.disk) {
            partial.disk = .sampled(DiskCapacity(availableBytes: 50, totalBytes: 100))
        }
        if request.metrics.contains(.network) {
            partial.network = .sampled(NetworkRate(downBytesPerSecond: 1, upBytesPerSecond: 2))
        }
        if request.metrics.contains(.gpu) {
            partial.gpu = .sampled(.percent(5))
        }
        if request.metrics.contains(.battery) || request.metrics.contains(.thermal) {
            partial.power = .sampled(PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 80,
                    isCharging: false,
                    onAC: false,
                    minutesToEmpty: 60,
                    minutesToFull: nil
                ),
                thermal: .nominal
            ))
        }
        return partial
    }

    func reset() async {
        sequence.append("reset")
    }

    func stopSMC() async {
        sequence.append("stopSMC")
    }

    func markSleep() {
        sequence.append("sleep")
    }
}

private final class StatsTestClock: @unchecked Sendable {
    var value: Double
    init(start: Double) { self.value = start }
}

private actor MutableSleeper {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func sleep(_ duration: Duration) async {
        _ = duration
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    func releaseAll() {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}
