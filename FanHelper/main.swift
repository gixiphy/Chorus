import ChorusCore
import Foundation
import IOKit
import IOKit.pwr_mgt

#if DEBUG
private let isReleaseBuild = false
#else
private let isReleaseBuild = true
#endif

final class SystemFanClock: FanHelperClock {
    var now: Double { MonotonicTime.seconds() }
}

final class SystemThermalReading: FanThermalReading {
    func thermalLevel() -> FanThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .unknown
        }
    }
}

final class FanHelperExportedObject: NSObject, ChorusFanHelperXPC {
    private let service: FanHelperService
    private let connectionID: UInt64
    private let queue: DispatchQueue

    init(service: FanHelperService, connectionID: UInt64, queue: DispatchQueue) {
        self.service = service
        self.connectionID = connectionID
        self.queue = queue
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

final class FanHelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let service: FanHelperService
    private let queue: DispatchQueue
    private var nextID: UInt64 = 1
    private var connections: [UInt64: NSXPCConnection] = [:]

    init(service: FanHelperService, queue: DispatchQueue) {
        self.service = service
        self.queue = queue
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        let id: UInt64 = queue.sync {
            let assigned = nextID
            nextID += 1
            connections[assigned] = newConnection
            service.connectionOpened(assigned)
            return assigned
        }
        newConnection.exportedInterface = NSXPCInterface(with: ChorusFanHelperXPC.self)
        newConnection.exportedObject = FanHelperExportedObject(service: service, connectionID: id, queue: queue)
        newConnection.setCodeSigningRequirement(FanHelperConstants.clientRequirement(forRelease: isReleaseBuild))
        let closed: () -> Void = { [weak self] in
            guard let self else { return }
            self.queue.async {
                self.connections[id] = nil
                self.service.connectionClosed(id)
            }
        }
        newConnection.invalidationHandler = closed
        newConnection.interruptionHandler = closed
        newConnection.resume()
        return true
    }
}

private let queue = DispatchQueue(label: FanHelperConstants.machServiceName(forRelease: isReleaseBuild) + ".state")
private let model = FanControlMachine.modelIdentifier()
private let profile = FanTakeoverSupport.profile(for: model)
    ?? FanTakeoverModelProfile(model: model ?? "", temperatureKey: "TCMb", modeSuffix: "md")

guard let hardware = FanSMC(profile: profile) else {
    exit(1)
}

private let service = FanHelperService(
    hardware: hardware,
    store: FanRecoveryStore(directoryPath: FanHelperConstants.recoveryDirectory(forRelease: isReleaseBuild)),
    clock: SystemFanClock(),
    thermal: SystemThermalReading(),
    environment: FanHelperEnvironment(
        model: model,
        bootSession: MonotonicTime.bootSessionUUID(),
        supportedModels: FanTakeoverSupport.models
    )
)

hardware.onCallDurationExceeded = {
    // A single SMC call exceeded 10 seconds. Exit abnormally so launchd restarts into recovery.
    exit(2)
}

service.exitRequested = { code in
    exit(code)
}

queue.sync {
    service.start()
}

private let delegate = FanHelperListenerDelegate(service: service, queue: queue)
private let listener = NSXPCListener(machServiceName: FanHelperConstants.machServiceName(forRelease: isReleaseBuild))
listener.setConnectionCodeSigningRequirement(FanHelperConstants.clientRequirement(forRelease: isReleaseBuild))
listener.delegate = delegate

let timer = DispatchSource.makeTimerSource(queue: queue)
timer.schedule(deadline: .now(), repeating: .milliseconds(100))
timer.setEventHandler {
    service.tick()
}
timer.resume()

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
termination.setEventHandler {
    service.terminate()
}
termination.resume()

// Sleep notification through the public IORegisterForSystemPower API.
nonisolated(unsafe) private var powerPort: IONotificationPortRef?
nonisolated(unsafe) private var powerNotifier: io_object_t = 0
nonisolated(unsafe) private var rootPower: io_connect_t = 0

private let powerCallback: IOServiceInterestCallback = { _, _, messageType, messageArgument in
    let message = messageType
    // iokit_common_msg values from IOMessage.h: 0xE0000270, 0xE0000280.
    if message == 0xE0000270 || message == 0xE0000280 {
        queue.sync {
            service.willSleep()
            let deadline = MonotonicTime.seconds() + 20
            while MonotonicTime.seconds() < deadline {
                service.tick()
                let status = service.status(connection: 0)
                if status.phase != .handingBack || status.recovery == .unconfirmed { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        IOAllowPowerChange(rootPower, Int(bitPattern: messageArgument))
    } else if message == 0xE0000300 {
        queue.async {
            service.didWake()
        }
    }
}

rootPower = IORegisterForSystemPower(nil, &powerPort, powerCallback, &powerNotifier)
if let powerPort {
    IONotificationPortSetDispatchQueue(powerPort, DispatchQueue.global(qos: .utility))
}

listener.resume()
RunLoop.main.run()
