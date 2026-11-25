import ChorusCore
import Darwin
import Foundation

struct SystemMemoryPressureReading: Sendable, Equatable {
    var level: MemoryPressureLevel
    var availablePercent: Int?
}

struct SystemMemoryPressureReader: Sendable {
    private let readHook: (@Sendable () -> SystemMemoryPressureReading?)?

    init(readHook: (@Sendable () -> SystemMemoryPressureReading?)? = nil) {
        self.readHook = readHook
    }

    func read() -> SystemMemoryPressureReading? {
        if let readHook {
            return readHook()
        }
        return Self.readLive()
    }

    private static func readLive() -> SystemMemoryPressureReading? {
        var pressure: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0)
        guard status == 0 else { return nil }

        let level: MemoryPressureLevel?
        switch pressure {
        case 1: level = .normal
        case 2: level = .warning
        case 4: level = .critical
        default: level = nil
        }
        guard let level else { return nil }

        var available: Int32 = 0
        var availableSize = MemoryLayout<Int32>.size
        let availableStatus = sysctlbyname(
            "kern.memorystatus_level",
            &available,
            &availableSize,
            nil,
            0
        )
        let availablePercent = availableStatus == 0 ? Int(available) : nil
        return SystemMemoryPressureReading(level: level, availablePercent: availablePercent)
    }
}
