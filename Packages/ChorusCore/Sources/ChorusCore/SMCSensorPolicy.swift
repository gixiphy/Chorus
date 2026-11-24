import Foundation

public enum SMCKeyKind: Sendable, Equatable {
    case temperature
    case fanCount
    case fanActual(index: Int)
    case fanMin(index: Int)
    case fanMax(index: Int)
    case ignored
}

public enum SMCUnavailableReason: String, Sendable, Equatable, Codable {
    case openFailed
    case noSensors
    case readFailed
}

public struct SMCTemperature: Sendable, Equatable {
    public var key: String
    public var celsius: Double

    public init(key: String, celsius: Double) {
        self.key = key
        self.celsius = celsius
    }
}

public struct SMCFan: Sendable, Equatable {
    public var index: Int
    public var rpm: Double?
    public var minRPM: Double?
    public var maxRPM: Double?

    public init(index: Int, rpm: Double?, minRPM: Double? = nil, maxRPM: Double? = nil) {
        self.index = index
        self.rpm = rpm
        self.minRPM = minRPM
        self.maxRPM = maxRPM
    }
}

public struct SMCReading: Sendable, Equatable {
    public var temperatures: [SMCTemperature]
    public var fans: [SMCFan]

    public init(temperatures: [SMCTemperature], fans: [SMCFan]) {
        self.temperatures = temperatures
        self.fans = fans
    }

    public static let empty = SMCReading(temperatures: [], fans: [])
}

public enum SMCSensorPolicy {
    public static let maxDiscoverPerTick = 100
    public static let maxSampleKeysPerTick = 10
    public static let maxTemperaturesSampled = 8
    public static let maxFansSampled = 2
    public static let temperatureMinCelsius = 1.0
    public static let temperatureMaxCelsius = 130.0
    public static let consecutiveReadFailuresToDisable = 3

    public static func classify(_ key: SMCKey) -> SMCKeyKind {
        let name = key.string
        if name == "FNum" { return .fanCount }
        if name.count == 4, name.first == "T" {
            // Temperature candidates: T* keys; data type checked at discovery.
            return .temperature
        }
        if name.count == 4, name.first == "F", let digit = name.dropFirst().first, digit.isNumber {
            let index = Int(String(digit)) ?? -1
            guard index >= 0 else { return .ignored }
            let suffix = String(name.dropFirst(2))
            switch suffix {
            case "Ac": return .fanActual(index: index)
            case "Mn": return .fanMin(index: index)
            case "Mx": return .fanMax(index: index)
            default: return .ignored
            }
        }
        return .ignored
    }

    public static func classifyTemperatureCandidate(_ key: SMCKey, dataType: SMCKey) -> Bool {
        guard key.string.first == "T" else { return false }
        return SMCCodec.isDecodableType(dataType)
    }

    public static func isTemperatureInRange(_ celsius: Double) -> Bool {
        celsius.isFinite
            && celsius >= temperatureMinCelsius
            && celsius <= temperatureMaxCelsius
    }

    public static func discoveryTicksNeeded(keyCount: Int) -> Int {
        guard keyCount > 0 else { return 0 }
        return (keyCount + maxDiscoverPerTick - 1) / maxDiscoverPerTick
    }

    /// Pick up to 8 hottest temperatures and up to 2 fans, totaling ≤ 10 keys.
    public static func selectSampleKeys(
        temperatures: [(key: SMCKey, celsius: Double)],
        fanActualKeys: [SMCKey],
        rotation: Int
    ) -> [SMCKey] {
        let sortedTemps = temperatures
            .filter { isTemperatureInRange($0.celsius) }
            .sorted { $0.celsius > $1.celsius }
        let tempKeys = sortedTemps.prefix(maxTemperaturesSampled).map(\.key)
        var fanKeys: [SMCKey] = []
        if !fanActualKeys.isEmpty {
            let start = abs(rotation) % fanActualKeys.count
            for offset in 0..<min(maxFansSampled, fanActualKeys.count) {
                fanKeys.append(fanActualKeys[(start + offset) % fanActualKeys.count])
            }
        }
        var result = Array(tempKeys)
        result.append(contentsOf: fanKeys)
        if result.count > maxSampleKeysPerTick {
            result = Array(result.prefix(maxSampleKeysPerTick))
        }
        return result
    }

    public static func unavailableAfterOpenFailure() -> SMCUnavailableReason {
        .openFailed
    }

    public static func unavailableAfterDiscovery(temperatures: Int, fans: Int) -> SMCUnavailableReason? {
        if temperatures == 0 && fans == 0 { return .noSensors }
        return nil
    }

    public static func unavailableAfterReadFailures(_ consecutive: Int) -> SMCUnavailableReason? {
        consecutive >= consecutiveReadFailuresToDisable ? .readFailed : nil
    }
}
