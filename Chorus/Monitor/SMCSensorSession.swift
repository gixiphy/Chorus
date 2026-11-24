import ChorusCore
import Foundation

enum SMCSensorState: Sendable, Equatable {
    case off
    case discovering
    case ready
    case unavailable(SMCUnavailableReason)
}

/// In-memory SMC discovery + sampling session (read-only).
actor SMCSensorSession {
    private let makeTransport: @Sendable () throws -> any SMCTransport
    private var transport: (any SMCTransport)?
    private(set) var state: SMCSensorState = .off

    private var keyCount: UInt32 = 0
    private var nextIndex: UInt32 = 0
    private var temperatureKeys: [SMCKey] = []
    private var temperatureTypes: [SMCKey: SMCKey] = [:]
    private var fanActualKeys: [SMCKey] = []
    private var lastTemps: [SMCKey: Double] = [:]
    private var lastFans: [Int: Double] = [:]
    private var sampleRotation = 0
    private var consecutiveReadFailures = 0
    private var closedCount = 0

    var transportClosedCount: Int { closedCount }

    init(makeTransport: @escaping @Sendable () throws -> any SMCTransport = { try SMCReadOnlyClient() }) {
        self.makeTransport = makeTransport
    }

    func sample(budget: Int = SMCSensorPolicy.maxSampleKeysPerTick) -> SMCReading? {
        switch state {
        case .unavailable:
            return nil
        case .off:
            do {
                transport = try makeTransport()
            } catch {
                state = .unavailable(.openFailed)
                return nil
            }
            state = .discovering
            guard bootstrapKeyCount() else {
                // Open worked but #KEY failed → codec/byte-order problem for real client;
                // map to openFailed only when transport init failed. Here treat as openFailed
                // for fake nil responses; live smoke test asserts #KEY separately.
                stopInternal(reason: .openFailed)
                return nil
            }
            return continueSample(budget: budget)
        case .discovering, .ready:
            return continueSample(budget: budget)
        }
    }

    func stop() {
        stopInternal(reason: nil)
    }

    // MARK: - Private

    private func continueSample(budget: Int) -> SMCReading? {
        if state == .discovering {
            discover(limit: SMCSensorPolicy.maxDiscoverPerTick)
            if nextIndex >= keyCount {
                if let reason = SMCSensorPolicy.unavailableAfterDiscovery(
                    temperatures: temperatureKeys.count,
                    fans: fanActualKeys.count
                ) {
                    stopInternal(reason: reason)
                    return nil
                }
                state = .ready
            }
        }
        return readSensors(budget: budget)
    }

    private func bootstrapKeyCount() -> Bool {
        guard let transport else { return false }
        guard let infoRaw = transport.call(SMCCodec.encodeReadKeyInfo(SMCKey("#KEY"))),
              let info = SMCCodec.decode(infoRaw),
              info.result == 0,
              info.keyInfo.dataType.string == "ui32"
        else { return false }

        guard let bytesRaw = transport.call(SMCCodec.encodeReadBytes(SMCKey("#KEY"), info: info.keyInfo)),
              let bytes = SMCCodec.decode(bytesRaw),
              bytes.result == 0,
              let value = SMCCodec.decodeValue(
                  type: SMCKey("ui32"),
                  bytes: Array(bytes.bytes.prefix(4)),
                  size: 4
              )
        else { return false }
        keyCount = UInt32(value)
        return true
    }

    private func discover(limit: Int) {
        guard let transport else { return }
        var scanned = 0
        while nextIndex < keyCount, scanned < limit {
            let index = nextIndex
            nextIndex += 1
            scanned += 1
            guard let raw = transport.call(SMCCodec.encodeReadIndex(index)),
                  let decoded = SMCCodec.decode(raw),
                  decoded.result == 0
            else { continue }
            let key = decoded.key
            switch SMCSensorPolicy.classify(key) {
            case .temperature:
                guard let infoRaw = transport.call(SMCCodec.encodeReadKeyInfo(key)),
                      let info = SMCCodec.decode(infoRaw),
                      info.result == 0,
                      SMCSensorPolicy.classifyTemperatureCandidate(key, dataType: info.keyInfo.dataType)
                else { continue }
                temperatureKeys.append(key)
                temperatureTypes[key] = info.keyInfo.dataType
            case .fanActual:
                fanActualKeys.append(key)
            case .fanCount, .fanMin, .fanMax, .ignored:
                break
            }
        }
    }

    private func readSensors(budget: Int) -> SMCReading? {
        guard let transport else { return nil }

        let knownTemps = temperatureKeys.compactMap { key -> (key: SMCKey, celsius: Double)? in
            guard let value = lastTemps[key] else { return nil }
            return (key, value)
        }
        var keys = SMCSensorPolicy.selectSampleKeys(
            temperatures: knownTemps,
            fanActualKeys: fanActualKeys,
            rotation: sampleRotation
        )
        if lastTemps.isEmpty {
            keys = Array(temperatureKeys.prefix(min(budget, SMCSensorPolicy.maxTemperaturesSampled)))
            let remaining = budget - keys.count
            if remaining > 0 {
                keys.append(contentsOf: fanActualKeys.prefix(min(remaining, SMCSensorPolicy.maxFansSampled)))
            }
        }
        sampleRotation &+= 1

        var successes = 0
        for key in keys.prefix(budget) {
            guard let infoRaw = transport.call(SMCCodec.encodeReadKeyInfo(key)),
                  let info = SMCCodec.decode(infoRaw),
                  info.result == 0,
                  let bytesRaw = transport.call(SMCCodec.encodeReadBytes(key, info: info.keyInfo)),
                  let bytes = SMCCodec.decode(bytesRaw),
                  bytes.result == 0
            else { continue }
            let type = temperatureTypes[key] ?? info.keyInfo.dataType
            let size = max(1, Int(info.keyInfo.dataSize))
            guard let value = SMCCodec.decodeValue(
                type: type,
                bytes: Array(bytes.bytes.prefix(size)),
                size: size
            ) else { continue }
            successes += 1
            switch SMCSensorPolicy.classify(key) {
            case .temperature:
                if SMCSensorPolicy.isTemperatureInRange(value) {
                    lastTemps[key] = value
                }
            case .fanActual(let index):
                lastFans[index] = value
            default:
                break
            }
        }

        if state == .ready, !keys.isEmpty {
            if successes == 0 {
                consecutiveReadFailures += 1
                if let reason = SMCSensorPolicy.unavailableAfterReadFailures(consecutiveReadFailures) {
                    stopInternal(reason: reason)
                    return nil
                }
            } else {
                consecutiveReadFailures = 0
            }
        }

        let temperatures = lastTemps
            .map { SMCTemperature(key: $0.key.string, celsius: $0.value) }
            .sorted { $0.celsius > $1.celsius }
        let fans = lastFans
            .map { SMCFan(index: $0.key, rpm: $0.value) }
            .sorted { $0.index < $1.index }
        return SMCReading(temperatures: temperatures, fans: fans)
    }

    private func stopInternal(reason: SMCUnavailableReason?) {
        if transport != nil {
            transport?.close()
            closedCount += 1
        }
        transport = nil
        keyCount = 0
        nextIndex = 0
        temperatureKeys = []
        temperatureTypes = [:]
        fanActualKeys = []
        lastTemps = [:]
        lastFans = [:]
        consecutiveReadFailures = 0
        sampleRotation = 0
        state = reason.map { .unavailable($0) } ?? .off
    }
}
