import Foundation

public struct SystemStatsReport: Sendable, Equatable, Codable {
    public var schema: Int
    public var sampledAt: Date
    public var cpu: Double?
    public var gpu: Double?
    public var gpuUnsupported: Bool?
    public var memory: MemoryUsageDTO?
    public var disk: DiskCapacityDTO?
    public var network: NetworkRateDTO?
    public var battery: BatteryDetailDTO?
    public var thermal: SystemMonitorThermal?
    public var cpuCores: [Double?]?
    public var diskIO: DiskIORateDTO?
    public var batteryHealth: BatteryHealthDTO?
    public var wifi: WiFiSignalDTO?

    public struct MemoryUsageDTO: Sendable, Equatable, Codable {
        public var totalBytes: UInt64
        public var usedBytes: UInt64
        public var compressedBytes: UInt64
        public var swapUsedBytes: UInt64

        public init(
            totalBytes: UInt64,
            usedBytes: UInt64,
            compressedBytes: UInt64,
            swapUsedBytes: UInt64
        ) {
            self.totalBytes = totalBytes
            self.usedBytes = usedBytes
            self.compressedBytes = compressedBytes
            self.swapUsedBytes = swapUsedBytes
        }

        public init(from usage: MemoryUsage) {
            self.init(
                totalBytes: usage.totalBytes,
                usedBytes: usage.usedBytes,
                compressedBytes: usage.compressedBytes,
                swapUsedBytes: usage.swapUsedBytes
            )
        }
    }

    public struct DiskCapacityDTO: Sendable, Equatable, Codable {
        public var availableBytes: UInt64
        public var totalBytes: UInt64

        public init(availableBytes: UInt64, totalBytes: UInt64) {
            self.availableBytes = availableBytes
            self.totalBytes = totalBytes
        }

        public init(from capacity: DiskCapacity) {
            self.init(availableBytes: capacity.availableBytes, totalBytes: capacity.totalBytes)
        }
    }

    public struct NetworkRateDTO: Sendable, Equatable, Codable {
        public var downBytesPerSecond: Double
        public var upBytesPerSecond: Double

        public init(downBytesPerSecond: Double, upBytesPerSecond: Double) {
            self.downBytesPerSecond = downBytesPerSecond
            self.upBytesPerSecond = upBytesPerSecond
        }

        public init(from rate: NetworkRate) {
            self.init(
                downBytesPerSecond: rate.downBytesPerSecond,
                upBytesPerSecond: rate.upBytesPerSecond
            )
        }
    }

    public struct BatteryDetailDTO: Sendable, Equatable, Codable {
        public var percent: Int?
        public var isCharging: Bool?
        public var onAC: Bool?
        public var minutesToEmpty: Int?
        public var minutesToFull: Int?
        /// Only written as `true` for a UPS source; absent for an internal battery.
        public var isUPS: Bool?

        public init(
            percent: Int?,
            isCharging: Bool?,
            onAC: Bool?,
            minutesToEmpty: Int?,
            minutesToFull: Int?,
            isUPS: Bool? = nil
        ) {
            self.percent = percent
            self.isCharging = isCharging
            self.onAC = onAC
            self.minutesToEmpty = minutesToEmpty
            self.minutesToFull = minutesToFull
            self.isUPS = isUPS
        }

        public init(from detail: BatteryDetail) {
            self.init(
                percent: detail.percent,
                isCharging: detail.isCharging,
                onAC: detail.onAC,
                minutesToEmpty: detail.minutesToEmpty,
                minutesToFull: detail.minutesToFull
            )
        }
    }

    public struct DiskIORateDTO: Sendable, Equatable, Codable {
        public var readBytesPerSecond: Double
        public var writeBytesPerSecond: Double

        public init(readBytesPerSecond: Double, writeBytesPerSecond: Double) {
            self.readBytesPerSecond = readBytesPerSecond
            self.writeBytesPerSecond = writeBytesPerSecond
        }

        public init(from rate: DiskIORate) {
            self.init(
                readBytesPerSecond: rate.readBytesPerSecond,
                writeBytesPerSecond: rate.writeBytesPerSecond
            )
        }
    }

    public struct BatteryHealthDTO: Sendable, Equatable, Codable {
        public var cycleCount: Int?
        public var designCapacity: Int?
        public var maxCapacity: Int?
        public var healthPercent: Int?
        public var watts: Double?

        public init(
            cycleCount: Int?,
            designCapacity: Int?,
            maxCapacity: Int?,
            healthPercent: Int?,
            watts: Double?
        ) {
            self.cycleCount = cycleCount
            self.designCapacity = designCapacity
            self.maxCapacity = maxCapacity
            self.healthPercent = healthPercent
            self.watts = watts
        }

        public init(from health: BatteryHealth) {
            self.init(
                cycleCount: health.cycleCount,
                designCapacity: health.designCapacity,
                maxCapacity: health.maxCapacity,
                healthPercent: health.healthPercent,
                watts: health.watts
            )
        }
    }

    public struct WiFiSignalDTO: Sendable, Equatable, Codable {
        public var rssi: Int?
        public var noise: Int?
        public var channel: Int?
        public var band: String?
        public var txRateMbps: Double?

        public init(
            rssi: Int?,
            noise: Int?,
            channel: Int?,
            band: String?,
            txRateMbps: Double?
        ) {
            self.rssi = rssi
            self.noise = noise
            self.channel = channel
            self.band = band
            self.txRateMbps = txRateMbps
        }

        public init(from signal: WiFiSignal) {
            self.init(
                rssi: signal.rssi,
                noise: signal.noise,
                channel: signal.channel,
                band: signal.band,
                txRateMbps: signal.txRateMbps
            )
        }
    }

    public init(
        schema: Int = 1,
        sampledAt: Date,
        cpu: Double? = nil,
        gpu: Double? = nil,
        gpuUnsupported: Bool? = nil,
        memory: MemoryUsageDTO? = nil,
        disk: DiskCapacityDTO? = nil,
        network: NetworkRateDTO? = nil,
        battery: BatteryDetailDTO? = nil,
        thermal: SystemMonitorThermal? = nil,
        cpuCores: [Double?]? = nil,
        diskIO: DiskIORateDTO? = nil,
        batteryHealth: BatteryHealthDTO? = nil,
        wifi: WiFiSignalDTO? = nil
    ) {
        self.schema = schema
        self.sampledAt = sampledAt
        self.cpu = cpu
        self.gpu = gpu
        self.gpuUnsupported = gpuUnsupported
        self.memory = memory
        self.disk = disk
        self.network = network
        self.battery = battery
        self.thermal = thermal
        self.cpuCores = cpuCores
        self.diskIO = diskIO
        self.batteryHealth = batteryHealth
        self.wifi = wifi
    }

    public init(snapshot: SystemMonitorSnapshot, metrics: Set<SystemMonitorMetric>, sampledAt: Date = Date()) {
        self.schema = 1
        self.sampledAt = sampledAt
        self.cpu = metrics.contains(.cpu) ? snapshot.cpu : nil
        if metrics.contains(.gpu) {
            switch snapshot.gpu {
            case .percent(let value):
                self.gpu = value
                self.gpuUnsupported = nil
            case .unsupported:
                self.gpu = nil
                self.gpuUnsupported = true
            case nil:
                self.gpu = nil
                self.gpuUnsupported = nil
            }
        } else {
            self.gpu = nil
            self.gpuUnsupported = nil
        }
        self.memory = metrics.contains(.memory) ? snapshot.memory.map(MemoryUsageDTO.init(from:)) : nil
        self.disk = metrics.contains(.disk) ? snapshot.disk.map(DiskCapacityDTO.init(from:)) : nil
        self.network = metrics.contains(.network) ? snapshot.network.map(NetworkRateDTO.init(from:)) : nil
        self.battery = metrics.contains(.battery) ? snapshot.power.flatMap { power in
            power.battery.map { detail in
                BatteryDetailDTO(
                    percent: detail.percent,
                    isCharging: detail.isCharging,
                    onAC: detail.onAC,
                    minutesToEmpty: detail.minutesToEmpty,
                    minutesToFull: detail.minutesToFull,
                    isUPS: power.hasInternalBattery ? nil : true
                )
            }
        } : nil
        self.thermal = metrics.contains(.thermal) ? snapshot.power?.thermal : nil
        self.cpuCores = metrics.contains(.cpuCores) ? snapshot.cpuCores?.values : nil
        self.diskIO = metrics.contains(.diskIO) ? snapshot.diskIO.map(DiskIORateDTO.init(from:)) : nil
        self.batteryHealth = metrics.contains(.batteryHealth)
            ? snapshot.batteryHealth.map(BatteryHealthDTO.init(from:)) : nil
        self.wifi = metrics.contains(.wifiSignal) ? snapshot.wifi.map(WiFiSignalDTO.init(from:)) : nil
    }

    public func filtered(to metrics: Set<SystemMonitorMetric>) -> SystemStatsReport {
        SystemStatsReport(snapshot: asSnapshot(), metrics: metrics, sampledAt: sampledAt)
    }

    public func describeLines() -> [String] {
        var lines: [String] = ["schema \(schema)"]
        if let cpu {
            lines.append("CPU \(SystemMonitorFormatting.percent(cpu))")
        }
        if gpuUnsupported == true {
            lines.append("GPU 不支援")
        } else if let gpu {
            lines.append("GPU \(SystemMonitorFormatting.percent(gpu))")
        }
        if let memory {
            lines.append(
                "記憶體 \(SystemMonitorFormatting.bytes(memory.usedBytes)) / \(SystemMonitorFormatting.bytes(memory.totalBytes))"
            )
        }
        if let disk {
            lines.append("磁碟可用 \(SystemMonitorFormatting.bytes(disk.availableBytes))")
        }
        if let network {
            lines.append(
                "網路 ↓ \(SystemMonitorFormatting.rate(network.downBytesPerSecond)) ↑ \(SystemMonitorFormatting.rate(network.upBytesPerSecond))"
            )
        }
        if let battery {
            var parts: [String] = []
            if let percent = battery.percent { parts.append("\(percent)%") }
            if battery.isCharging == true { parts.append("充電中") }
            lines.append("電池 \(parts.isEmpty ? "—" : parts.joined(separator: " "))")
        }
        if let thermal {
            lines.append("熱狀態 \(thermal.rawValue)")
        }
        if let cpuCores {
            let text = cpuCores.map { value in
                value.map { SystemMonitorFormatting.percent($0) } ?? "—"
            }.joined(separator: " ")
            lines.append("分核心 \(text)")
        }
        if let diskIO {
            lines.append(
                "磁碟 I/O ↓ \(SystemMonitorFormatting.rate(diskIO.readBytesPerSecond)) ↑ \(SystemMonitorFormatting.rate(diskIO.writeBytesPerSecond))"
            )
        }
        if let batteryHealth {
            var parts: [String] = []
            if let percent = batteryHealth.healthPercent { parts.append("\(percent)%") }
            if let cycles = batteryHealth.cycleCount { parts.append("循環 \(cycles)") }
            lines.append("電池健康 \(parts.isEmpty ? "—" : parts.joined(separator: " · "))")
        }
        if let wifi {
            var parts: [String] = []
            if let rssi = wifi.rssi { parts.append("\(rssi) dBm") }
            if let channel = wifi.channel { parts.append("ch \(channel)") }
            lines.append("Wi-Fi \(parts.isEmpty ? "—" : parts.joined(separator: " · "))")
        }
        return lines
    }

    private func asSnapshot() -> SystemMonitorSnapshot {
        SystemMonitorSnapshot(
            cpu: cpu,
            gpu: gpuUnsupported == true ? .unsupported : gpu.map { .percent($0) },
            memory: memory.map {
                MemoryUsage(
                    totalBytes: $0.totalBytes,
                    usedBytes: $0.usedBytes,
                    compressedBytes: $0.compressedBytes,
                    swapUsedBytes: $0.swapUsedBytes
                )
            },
            network: network.map {
                NetworkRate(
                    downBytesPerSecond: $0.downBytesPerSecond,
                    upBytesPerSecond: $0.upBytesPerSecond
                )
            },
            power: PowerReading(
                hasInternalBattery: battery != nil && battery?.isUPS != true,
                battery: battery.map {
                    BatteryDetail(
                        percent: $0.percent,
                        isCharging: $0.isCharging,
                        onAC: $0.onAC,
                        minutesToEmpty: $0.minutesToEmpty,
                        minutesToFull: $0.minutesToFull
                    )
                },
                thermal: thermal ?? .unknown
            ),
            disk: disk.map {
                DiskCapacity(availableBytes: $0.availableBytes, totalBytes: $0.totalBytes)
            },
            cpuCores: cpuCores.map(CoreLoads.init),
            diskIO: diskIO.map {
                DiskIORate(
                    readBytesPerSecond: $0.readBytesPerSecond,
                    writeBytesPerSecond: $0.writeBytesPerSecond
                )
            },
            batteryHealth: batteryHealth.map {
                BatteryHealth(
                    cycleCount: $0.cycleCount,
                    designCapacity: $0.designCapacity,
                    maxCapacity: $0.maxCapacity,
                    healthPercent: $0.healthPercent,
                    watts: $0.watts
                )
            },
            processes: nil,
            wifi: wifi.map {
                WiFiSignal(
                    rssi: $0.rssi,
                    noise: $0.noise,
                    channel: $0.channel,
                    band: $0.band,
                    txRateMbps: $0.txRateMbps
                )
            }
        )
    }
}

