import ChorusCore
import Foundation
import Testing
@testable import ChorusFanHelper

/// Records whether `tick()` ran on the main thread. The production timer uses this clock.
final class ThreadRecordingClock: FanHelperClock, @unchecked Sendable {
    private let lock = NSLock()
    private var mainFlags: [Bool] = []

    var now: Double {
        lock.lock()
        mainFlags.append(Thread.isMainThread)
        lock.unlock()
        return ProcessInfo.processInfo.systemUptime
    }

    var readCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return mainFlags.count
    }

    var sawMainThread: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mainFlags.contains(true)
    }

    var allOffMain: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !mainFlags.isEmpty && mainFlags.allSatisfy { !$0 }
    }
}

final class ExitRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int32?

    func record(_ code: Int32) {
        lock.lock()
        value = code
        lock.unlock()
    }

    var code: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

final class AnonymousFanHelperExport: NSObject, ChorusFanHelperXPC {
    private let service: FanHelperService
    private let queue: DispatchQueue
    private let connectionID: UInt64

    init(service: FanHelperService, queue: DispatchQueue, connectionID: UInt64) {
        self.service = service
        self.queue = queue
        self.connectionID = connectionID
    }

    func setCooling(
        _ level: Int,
        ticket: String,
        hotCelsius: Int,
        withReply reply: @escaping (Data?, String?) -> Void
    ) {
        queue.async {
            let result = self.service.setCooling(
                level: level,
                ticket: ticket,
                hotCelsius: hotCelsius,
                connection: self.connectionID
            )
            reply(result.0.encoded(), result.1)
        }
    }

    func status(withReply reply: @escaping (Data) -> Void) {
        queue.async {
            reply(self.service.status(connection: self.connectionID).encoded())
        }
    }
}

final class AnonymousFanHelperDelegate: NSObject, NSXPCListenerDelegate {
    private let service: FanHelperService
    private let queue: DispatchQueue
    private var nextID: UInt64 = 1

    init(service: FanHelperService, queue: DispatchQueue) {
        self.service = service
        self.queue = queue
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        let id: UInt64 = queue.sync {
            let assigned = nextID
            nextID += 1
            service.connectionOpened(assigned)
            return assigned
        }
        newConnection.exportedInterface = NSXPCInterface(with: ChorusFanHelperXPC.self)
        newConnection.exportedObject = AnonymousFanHelperExport(service: service, queue: queue, connectionID: id)
        newConnection.resume()
        return true
    }
}

@Suite("Fan helper state queue isolation", .serialized)
struct FanHelperStateQueueTests {
    private func makeService(
        clock: any FanHelperClock,
        smc: FakeFanSMC,
        store: MemoryRecoveryStore = MemoryRecoveryStore(),
        thermal: FakeThermal = FakeThermal()
    ) -> FanHelperService {
        FanHelperService(
            hardware: smc,
            store: store,
            clock: clock,
            thermal: thermal,
            environment: FanHelperEnvironment(model: "Mac17,2", bootSession: "boot-A")
        )
    }

    private func startQueue(
        service: FanHelperService,
        queue: DispatchQueue
    ) -> (sources: [any DispatchSourceProtocol], previous: sig_t?) {
        let previous = signal(SIGTERM, SIG_IGN)
        let sources = startFanHelperStateQueue(service: service, queue: queue)
        return (sources, previous)
    }

    private func stopQueue(sources: [any DispatchSourceProtocol], previous: sig_t?) {
        for source in sources {
            source.cancel()
        }
        signal(SIGTERM, previous ?? SIG_DFL)
    }

    private func waitUntil(timeout: TimeInterval, _ predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return predicate()
    }

    @Test("timer ticks stay off the main thread and the process survives")
    func timerTicksOffMain() {
        let clock = ThreadRecordingClock()
        let smc = FakeFanSMC(clock: FakeClock())
        let service = makeService(clock: clock, smc: smc)
        let queue = DispatchQueue(label: "test.fanhelper.state.timer")
        let started = startQueue(service: service, queue: queue)
        defer { stopQueue(sources: started.sources, previous: started.previous) }

        let ticked = waitUntil(timeout: 2) { clock.readCount >= 5 }
        #expect(ticked)
        #expect(clock.allOffMain)
        #expect(!clock.sawMainThread)
        #expect(smc.writes.isEmpty)
    }

    @Test("anonymous XPC listener can serve status after the timer starts")
    func anonymousListenerServesStatus() {
        let clock = FakeClock()
        let smc = FakeFanSMC(clock: clock)
        let service = makeService(clock: clock, smc: smc)
        let queue = DispatchQueue(label: "test.fanhelper.state.xpc")
        let started = startQueue(service: service, queue: queue)
        defer { stopQueue(sources: started.sources, previous: started.previous) }

        #expect(waitUntil(timeout: 2) {
            var phase: FanHelperPhase = .blocked
            queue.sync { phase = service.status(connection: 0).phase }
            return phase == .released
        })

        let listener = NSXPCListener.anonymous()
        let delegate = AnonymousFanHelperDelegate(service: service, queue: queue)
        listener.delegate = delegate
        listener.resume()

        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: ChorusFanHelperXPC.self)
        connection.resume()
        defer {
            connection.invalidate()
            listener.invalidate()
        }

        let semaphore = DispatchSemaphore(value: 0)
        var decoded: FanHelperStatus?
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            semaphore.signal()
        } as? ChorusFanHelperXPC
        #expect(proxy != nil)
        proxy?.status { data in
            decoded = FanHelperStatus.decode(data)
            semaphore.signal()
        }
        #expect(semaphore.wait(timeout: .now() + 2) == .success)
        #expect(decoded != nil)
        #expect(decoded?.phase == .released)
        #expect(smc.writes.isEmpty)
    }

    @Test("SIGTERM on the state queue requests exit without trapping")
    func sigtermRequestsExit() {
        let clock = FakeClock()
        let smc = FakeFanSMC(clock: clock)
        let service = makeService(clock: clock, smc: smc)
        let exits = ExitRecorder()
        service.exitRequested = { code in
            exits.record(code)
        }
        let queue = DispatchQueue(label: "test.fanhelper.state.sigterm")
        let started = startQueue(service: service, queue: queue)
        defer { stopQueue(sources: started.sources, previous: started.previous) }

        #expect(waitUntil(timeout: 2) {
            var phase: FanHelperPhase = .blocked
            queue.sync { phase = service.status(connection: 0).phase }
            return phase == .released
        })

        kill(getpid(), SIGTERM)
        #expect(waitUntil(timeout: 2) { exits.code != nil })
        #expect(exits.code == 0)
        #expect(smc.writes.isEmpty)
    }

    @Test("sleep handback from a utility queue writes mode 0 and returns")
    func sleepHandbackFromUtilityQueue() {
        let clock = FakeClock()
        let smc = FakeFanSMC(clock: clock)
        let service = makeService(clock: clock, smc: smc)
        let queue = DispatchQueue(label: "test.fanhelper.state.sleep")
        let started = startQueue(service: service, queue: queue)
        defer { stopQueue(sources: started.sources, previous: started.previous) }

        queue.sync {
            service.connectionOpened(1)
            let ticket = service.status(connection: 1).ticket
            _ = service.setCooling(level: 1, ticket: ticket, hotCelsius: 85, connection: 1)
            clock.advance(5, service: service)
        }
        var phase: FanHelperPhase = .released
        queue.sync { phase = service.status(connection: 1).phase }
        #expect(phase == .stage1)
        #expect(smc.modes == [1])

        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            releaseFansBeforeSleep(service: service, queue: queue)
            finished.signal()
        }
        #expect(finished.wait(timeout: .now() + 2) == .success)

        var lastModeWrite: FakeWrite?
        queue.sync { lastModeWrite = smc.modeWrites.last }
        #expect(lastModeWrite?.value == 0)
        #expect(smc.writes.contains { $0.key == "F0md" && $0.value == 0 })
        #expect(!smc.writes.contains { $0.key == "Ftst" })
    }
}
