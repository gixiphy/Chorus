import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorStatusStyle")
struct SystemMonitorStatusStyleTests {
    // MARK: - Migration (M-*)

    @Test("M-1 b151 JSON stays modules")
    func m1LegacyB151StaysModules() throws {
        let json = """
        {"enabled":true,"order":["cpu","thermal","gpu","battery","memory","disk","network"],\
        "metrics":["cpu","thermal","gpu","battery"]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: json)
        #expect(decoded.presentation == .modules)
        #expect(decoded.layout == .twoLine)
        #expect(decoded.displayMode(for: .battery) == .iconAndValue)
        #expect(decoded.displayMode(for: .network) == .valueOnly)
        #expect(decoded.displayMode(for: .cpu) == .valueOnly)
        #expect(decoded.metrics == [.cpu, .thermal, .gpu, .battery])
        #expect(decoded.order.last == .wifiSignal)
        #expect(!decoded.enabledMetrics.contains(.wifiSignal))
        #expect(decoded.groups == SystemMonitorStatusItemConfiguration.defaultGroupOrder)
        for group in SystemMonitorStatusGroup.allCases {
            #expect(decoded.displayMode(for: group) == .iconAndValue)
        }
        #expect(decoded.ring == .default)
    }

    @Test("M-2 metrics-only and empty object decode as modules")
    func m2OlderFormatsStayModules() throws {
        let metricsOnly = try JSONDecoder().decode(
            SystemMonitorStatusItemConfiguration.self,
            from: Data(#"{"metrics":["cpu","memory"]}"#.utf8)
        )
        #expect(metricsOnly.presentation == .modules)
        #expect(metricsOnly.metrics == [.cpu, .memory])

        let empty = try JSONDecoder().decode(
            SystemMonitorStatusItemConfiguration.self,
            from: Data(#"{}"#.utf8)
        )
        #expect(empty.presentation == .modules)
        #expect(empty.metrics == SystemMonitorStatusItemConfiguration.legacyDefault.metrics)
    }

    @Test("M-6 newInstall constant")
    func m6NewInstall() {
        let config = SystemMonitorStatusItemConfiguration.newInstall
        #expect(config.presentation == .combined)
        #expect(config.groups == [.cpuGPU, .memoryDisk, .networkWiFi, .batteryThermal])
        for group in SystemMonitorStatusGroup.allCases {
            #expect(config.displayMode(for: group) == .iconAndValue)
        }
        #expect(config.layout == .twoLine)
        #expect(config.metrics == SystemMonitorStatusItemConfiguration.legacyDefault.metrics)
    }

    @Test("M-7 per-group modes round-trip; no combinedShowsValues")
    func m7GroupModesRoundTrip() throws {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.setDisplayMode(.valueOnly, for: .cpuGPU)
        config.setDisplayMode(.iconOnly, for: .memoryDisk)
        config.setDisplayMode(.iconAndValue, for: .networkWiFi)
        config.setDisplayMode(.valueOnly, for: .batteryThermal)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: data)
        #expect(decoded.displayMode(for: .cpuGPU) == .valueOnly)
        #expect(decoded.displayMode(for: .memoryDisk) == .iconOnly)
        #expect(decoded.displayMode(for: .networkWiFi) == .iconAndValue)
        #expect(decoded.displayMode(for: .batteryThermal) == .valueOnly)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(json?["combinedShowsValues"] == nil)
    }

    @Test("M-3 v2 round-trip")
    func m3RoundTrip() throws {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.layout = .singleLine
        config.ring = SystemMonitorRingStyle(thickness: .bold, size: .large, colorMode: .monochrome)
        config.setDisplayMode(.iconOnly, for: .cpu)
        config.setGroupEnabled(.memoryDisk, false)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: data)
        #expect(decoded == config)
    }

    @Test("M-4 v2 JSON still readable by b151-shaped decoder")
    func m4Downgrade() throws {
        struct B151Shape: Decodable {
            var enabled: Bool
            var order: [String]
            var metrics: [String]
            enum CodingKeys: String, CodingKey { case enabled, order, metrics }
        }
        let data = try JSONEncoder().encode(SystemMonitorStatusItemConfiguration.newInstall)
        let legacy = try JSONDecoder().decode(B151Shape.self, from: data)
        #expect(legacy.enabled == true)
        #expect(legacy.metrics == ["cpu", "thermal", "gpu", "battery"])
        #expect(legacy.order.contains("cpu"))
    }

    @Test("M-5 unknown strings dropped; empty groups restored")
    func m5Tolerance() throws {
        let json = """
        {"enabled":true,"order":["cpu","bogus"],"metrics":["cpu"],\
        "presentation":"modules","displayModes":{"cpu":"nope","gpu":"iconOnly"},\
        "groupDisplayModes":{"cpuGPU":"nope","zzz":"iconOnly"},\
        "groupOrder":["cpuGPU","nope"],"enabledGroups":[]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: json)
        #expect(decoded.displayMode(for: .cpu) == .valueOnly)
        #expect(decoded.displayMode(for: .gpu) == .iconOnly)
        #expect(decoded.displayMode(for: .cpuGPU) == .iconAndValue)
        #expect(decoded.enabledGroups == Set(SystemMonitorStatusItemConfiguration.defaultGroupOrder))
    }

    // MARK: - Groups (G-*)

    @Test("G-1 default groups")
    func g1DefaultGroups() {
        #expect(
            SystemMonitorStatusItemConfiguration.newInstall.groups
                == [.cpuGPU, .memoryDisk, .networkWiFi, .batteryThermal]
        )
    }

    @Test("G-2 group enable / move / restore")
    func g2GroupOps() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        let disableCPU = config.setGroupEnabled(.cpuGPU, false)
        let disableMem = config.setGroupEnabled(.memoryDisk, false)
        let disableNet = config.setGroupEnabled(.networkWiFi, false)
        let disableLast = config.setGroupEnabled(.batteryThermal, false)
        #expect(disableCPU)
        #expect(disableMem)
        #expect(disableNet)
        #expect(!disableLast)
        #expect(config.enabledGroups == [.batteryThermal])

        config = .newInstall
        let atTop = config.moveGroup(.cpuGPU, by: -1)
        let moveDown = config.moveGroup(.cpuGPU, by: 1)
        #expect(!atTop)
        #expect(moveDown)
        #expect(config.groupOrder.first == .memoryDisk)
        config.restoreDefaultGroupOrder()
        #expect(config.groupOrder == SystemMonitorStatusItemConfiguration.defaultGroupOrder)
        config.moveGroup(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        #expect(config.groupOrder.last == .cpuGPU)
    }

    @Test("G-3 moveMetric matches onMove")
    func g3MoveMetric() {
        var byDelta = SystemMonitorStatusItemConfiguration.legacyDefault
        var byOffsets = byDelta
        let moved = byDelta.moveMetric(.cpu, by: 1)
        #expect(moved)
        let cpuIndex = byOffsets.order.firstIndex(of: .cpu)!
        byOffsets.move(fromOffsets: IndexSet(integer: cpuIndex), toOffset: cpuIndex + 2)
        #expect(byDelta.order == byOffsets.order)
    }

    // MARK: - Quantization / levels

    @Test("Q-1 percent buckets")
    func q1PercentBuckets() {
        #expect(SystemMonitorStatusQuantization.percentBucket(41) == 8)
        #expect(SystemMonitorStatusQuantization.percentBucket(44.9) == 8)
        #expect(SystemMonitorStatusQuantization.percentBucket(45) == 9)
        #expect(SystemMonitorStatusQuantization.percentBucket(.nan) == nil)

        var config = SystemMonitorStatusItemConfiguration.legacyDefault
        config.setDisplayMode(.iconOnly, for: .cpu)
        let a = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(cpu: 41),
            configuration: config
        )
        let b = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(cpu: 44.9),
            configuration: config
        )
        #expect(a == b)
        let c = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(cpu: 45),
            configuration: config
        )
        #expect(a != c)
    }

    @Test("Q-2 network level table")
    func q2NetworkLevels() {
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 0) == 0)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 999) == 0)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 1_000) == 1)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 10_000) == 2)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 99_999) == 2)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 100_000) == 3)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 999_999) == 3)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 1_000_000) == 4)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 9_999_999) == 4)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 10_000_000) == 5)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 1e8) == 5)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: 1e12) == 5)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: -1) == 0)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: .nan) == 0)
        #expect(SystemMonitorNetworkLevel.from(bytesPerSecond: .infinity) == 0)
    }

    @Test("W-1 Wi-Fi RSSI boundaries")
    func w1WiFiLevels() {
        #expect(SystemMonitorWiFiLevel.from(rssi: -50) == 4)
        #expect(SystemMonitorWiFiLevel.from(rssi: -55) == 4)
        #expect(SystemMonitorWiFiLevel.from(rssi: -56) == 3)
        #expect(SystemMonitorWiFiLevel.from(rssi: -67) == 3)
        #expect(SystemMonitorWiFiLevel.from(rssi: -68) == 2)
        #expect(SystemMonitorWiFiLevel.from(rssi: -75) == 2)
        #expect(SystemMonitorWiFiLevel.from(rssi: -76) == 1)
        #expect(SystemMonitorWiFiLevel.from(rssi: -85) == 1)
        #expect(SystemMonitorWiFiLevel.from(rssi: -86) == 0)
        #expect(SystemMonitorWiFiLevel.from(rssi: -90) == 0)
        #expect(SystemMonitorWiFiLevel.from(rssi: nil) == nil)
        #expect(SystemMonitorWiFiLevel.from(rssi: 0) == nil)
    }

    @Test("network center icon: 1/2/3 bars, wifi.slash, ethernet network")
    func networkCenterIconMapping() {
        #expect(SystemMonitorNetworkCenterIcon.wifiVariableValue(for: 0) == 0.25)
        #expect(SystemMonitorNetworkCenterIcon.wifiVariableValue(for: 1) == 0.25)
        #expect(SystemMonitorNetworkCenterIcon.wifiVariableValue(for: 2) == 0.50)
        #expect(SystemMonitorNetworkCenterIcon.wifiVariableValue(for: 3) == 1.0)
        #expect(SystemMonitorNetworkCenterIcon.wifiVariableValue(for: 4) == 1.0)

        #expect(
            SystemMonitorNetworkCenterIcon.resolve(wifiLevel: 0, isEthernet: false)
                == .wifi(variable: 0.25)
        )
        #expect(
            SystemMonitorNetworkCenterIcon.resolve(wifiLevel: 2, isEthernet: false)
                == .wifi(variable: 0.50)
        )
        #expect(
            SystemMonitorNetworkCenterIcon.resolve(wifiLevel: 4, isEthernet: false)
                == .wifi(variable: 1.0)
        )
        let slash = SystemMonitorNetworkCenterIcon.resolve(wifiLevel: nil, isEthernet: false)
        #expect(slash == .wifiSlash)
        #expect(slash.symbolName == "wifi.slash")
        let wired = SystemMonitorNetworkCenterIcon.resolve(wifiLevel: 4, isEthernet: true)
        #expect(wired == .ethernet)
        #expect(wired.symbolName == "network")
        #expect(wired.symbolName != "cable.connector")
        #expect(wired.symbolName != "personalhotspot")
    }

    @Test("networkWiFi column marks Ethernet via outer.centerFilled")
    func networkWiFiColumnEthernetCenter() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.networkWiFi]
        config.setDisplayMode(.iconAndValue, for: .networkWiFi)
        let wifiSnap = SystemMonitorSnapshot(
            network: NetworkRate(downBytesPerSecond: 1_200_000, upBytesPerSecond: 80_000),
            wifi: WiFiSignal(rssi: -60, noise: nil, channel: nil, band: nil, txRateMbps: nil),
            primaryInterface: "en0",
            primaryInterfaceIsEthernet: false
        )
        let ethSnap = SystemMonitorSnapshot(
            network: NetworkRate(downBytesPerSecond: 1_200_000, upBytesPerSecond: 80_000),
            wifi: WiFiSignal(rssi: -60, noise: nil, channel: nil, band: nil, txRateMbps: nil),
            primaryInterface: "en5",
            primaryInterfaceIsEthernet: true
        )
        let wifiCol = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: wifiSnap, configuration: config
        ).first
        let ethCol = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: ethSnap, configuration: config
        ).first
        #expect(wifiCol?.rings?.outer.centerFilled == nil)
        #expect(wifiCol?.rings?.outer.secondaryLevel == 3)
        #expect(ethCol?.rings?.outer.centerFilled == true)
        #expect(ethCol?.rings?.outer.secondaryLevel == nil)
    }

    @Test("memoryDisk disk value is used percent, not free capacity")
    func memoryDiskDiskUsedPercent() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.memoryDisk]
        config.setDisplayMode(.iconAndValue, for: .memoryDisk)
        // Preview sample: 118 GB free of 500 GB → used 76.4% → "76%".
        // Before this change the secondary value was "118 GB".
        let snap = SystemMonitorSnapshot(
            memory: MemoryUsage(
                totalBytes: 18 * 1_073_741_824,
                usedBytes: 10 * 1_073_741_824,
                compressedBytes: 0,
                swapUsedBytes: 0
            ),
            disk: DiskCapacity(availableBytes: 118_000_000_000, totalBytes: 500_000_000_000)
        )
        let col = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap, configuration: config
        ).first
        #expect(col?.secondaryHeader == "DISK")
        #expect(col?.secondaryValue == "76%")
        #expect(col?.secondaryValue != SystemMonitorFormatting.bytes(118_000_000_000))
        #expect(col?.value.hasSuffix("%") == true) // memory stays percent
        #expect(col?.value != "76%") // memory text stays distinct from disk
    }

    @Test("TH-1 status color thresholds")
    func th1Thresholds() {
        #expect(SystemMonitorStatusThresholds.cpuGPUMemory(percent: 69) == .primary)
        #expect(SystemMonitorStatusThresholds.cpuGPUMemory(percent: 70) == .warning)
        #expect(SystemMonitorStatusThresholds.cpuGPUMemory(percent: 89) == .warning)
        #expect(SystemMonitorStatusThresholds.cpuGPUMemory(percent: 90) == .critical)

        #expect(SystemMonitorStatusThresholds.diskUsed(percent: 89) == .primary)
        #expect(SystemMonitorStatusThresholds.diskUsed(percent: 90) == .warning)
        #expect(SystemMonitorStatusThresholds.diskUsed(percent: 94) == .warning)
        #expect(SystemMonitorStatusThresholds.diskUsed(percent: 95) == .critical)

        #expect(SystemMonitorStatusThresholds.batteryCombined(percent: 31, isCharging: false) == .primary)
        #expect(SystemMonitorStatusThresholds.batteryCombined(percent: 30, isCharging: false) == .warning)
        #expect(SystemMonitorStatusThresholds.batteryCombined(percent: 16, isCharging: false) == .warning)
        #expect(SystemMonitorStatusThresholds.batteryCombined(percent: 15, isCharging: false) == .critical)
        #expect(SystemMonitorStatusThresholds.batteryCombined(percent: 10, isCharging: true) == .primary)

        #expect(SystemMonitorStatusThresholds.smcCelsius(79) == .primary)
        #expect(SystemMonitorStatusThresholds.smcCelsius(80) == .warning)
        #expect(SystemMonitorStatusThresholds.smcCelsius(94) == .warning)
        #expect(SystemMonitorStatusThresholds.smcCelsius(95) == .critical)

        #expect(SystemMonitorStatusThresholds.thermal(.nominal) == .primary)
        #expect(SystemMonitorStatusThresholds.thermal(.fair) == .warning)
        #expect(SystemMonitorStatusThresholds.thermal(.serious) == .warning)
        #expect(SystemMonitorStatusThresholds.thermal(.critical) == .critical)

        #expect(SystemMonitorStatusThresholds.wifiLevel(2) == .primary)
        #expect(SystemMonitorStatusThresholds.wifiLevel(1) == .warning)
        #expect(SystemMonitorStatusThresholds.wifiLevel(0) == .critical)
    }

    @Test("TH-2 modules battery keeps <20 critical")
    func th2ModulesBattery() {
        for mode in SystemMonitorStatusDisplayMode.allCases {
            var config = SystemMonitorStatusItemConfiguration(
                enabled: true,
                metrics: [.battery]
            )
            config.setDisplayMode(mode, for: .battery)
            let critical = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(
                        hasInternalBattery: true,
                        battery: BatteryDetail(
                            percent: 19, isCharging: false, onAC: false,
                            minutesToEmpty: nil, minutesToFull: nil
                        ),
                        thermal: .nominal
                    )
                ),
                configuration: config
            )
            #expect(critical.first?.tint == .critical)

            let primary20 = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(
                        hasInternalBattery: true,
                        battery: BatteryDetail(
                            percent: 20, isCharging: false, onAC: false,
                            minutesToEmpty: nil, minutesToFull: nil
                        ),
                        thermal: .nominal
                    )
                ),
                configuration: config
            )
            #expect(primary20.first?.tint == .primary)

            let primary25 = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(
                        hasInternalBattery: true,
                        battery: BatteryDetail(
                            percent: 25, isCharging: false, onAC: false,
                            minutesToEmpty: nil, minutesToFull: nil
                        ),
                        thermal: .nominal
                    )
                ),
                configuration: config
            )
            #expect(primary25.first?.tint == .primary)
        }
    }

    // MARK: - Thermal / battery combined

    @Test("T-1 thermal fallback segments")
    func t1ThermalFallback() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.batteryThermal]
        for (thermal, expected, text) in [
            (SystemMonitorThermal.nominal, 1, "正常"),
            (.fair, 2, "偏高"),
            (.serious, 3, "高"),
            (.critical, 4, "過熱"),
            (.unknown, 0, "—"),
        ] as [(SystemMonitorThermal, Int, String)] {
            let columns = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(hasInternalBattery: true, battery: BatteryDetail(
                        percent: 82, isCharging: false, onAC: false,
                        minutesToEmpty: nil, minutesToFull: nil
                    ), thermal: thermal)
                ),
                configuration: config,
                smcCelsius: nil
            )
            #expect(columns.first?.rings?.inner.shape == .segmented)
            #expect(columns.first?.rings?.inner.level == expected)
            #expect(columns.first?.secondaryValue == text)
        }
    }

    @Test("T-2 SMC continuous inner ring")
    func t2SMCContinuous() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.batteryThermal]
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                power: PowerReading(
                    hasInternalBattery: true,
                    battery: BatteryDetail(
                        percent: 82, isCharging: false, onAC: false,
                        minutesToEmpty: nil, minutesToFull: nil
                    ),
                    thermal: .fair
                )
            ),
            configuration: config,
            smcCelsius: 45
        )
        #expect(columns.first?.rings?.inner.shape == .continuous)
        #expect(columns.first?.secondaryValue == "45°C")
        #expect(columns.first?.rings?.inner.level == SystemMonitorStatusQuantization.temperatureBucket(45))
    }

    @Test("T-3 valueOnly keeps thermal secondaryTint without rings")
    func t3ValueOnlyThermalSecondaryTint() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.batteryThermal]
        config.setDisplayMode(.valueOnly, for: .batteryThermal)
        for (thermal, expectedTint, text) in [
            (SystemMonitorThermal.nominal, SystemMonitorStatusItemTint.primary, "正常"),
            (.fair, .warning, "偏高"),
            (.serious, .warning, "高"),
            (.critical, .critical, "過熱"),
            (.unknown, .primary, "—"),
        ] as [(SystemMonitorThermal, SystemMonitorStatusItemTint, String)] {
            let columns = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(
                        hasInternalBattery: true,
                        battery: BatteryDetail(
                            percent: 82, isCharging: false, onAC: false,
                            minutesToEmpty: nil, minutesToFull: nil
                        ),
                        thermal: thermal
                    )
                ),
                configuration: config,
                smcCelsius: nil
            )
            #expect(columns.first?.rings == nil)
            #expect(columns.first?.value == "82%")
            #expect(columns.first?.secondaryValue == text)
            #expect(columns.first?.secondaryTint == expectedTint)
            #expect(columns.first?.tint == .primary)
        }
        let smcHot = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                power: PowerReading(
                    hasInternalBattery: true,
                    battery: BatteryDetail(
                        percent: 82, isCharging: false, onAC: false,
                        minutesToEmpty: nil, minutesToFull: nil
                    ),
                    thermal: .nominal
                )
            ),
            configuration: config,
            smcCelsius: 96
        )
        #expect(smcHot.first?.rings == nil)
        #expect(smcHot.first?.secondaryValue == "96°C")
        #expect(smcHot.first?.secondaryTint == .critical)
        let smcWarm = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                power: PowerReading(
                    hasInternalBattery: true,
                    battery: BatteryDetail(
                        percent: 82, isCharging: false, onAC: false,
                        minutesToEmpty: nil, minutesToFull: nil
                    ),
                    thermal: .nominal
                )
            ),
            configuration: config,
            smcCelsius: 80
        )
        #expect(smcWarm.first?.secondaryTint == .warning)
    }

    @Test("B-1 no battery keeps thermal inner")
    func b1NoBattery() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.batteryThermal]
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                power: PowerReading(hasInternalBattery: false, battery: nil, thermal: .fair)
            ),
            configuration: config
        )
        #expect(columns.first?.rings?.outer.shape == .dashedTrack)
        #expect(columns.first?.value == "—")
        #expect(columns.first?.rings?.inner.level == 2)
    }

    // MARK: - Network modes / statusTitle / render key

    @Test("N-1 down/up separated in six modes")
    func n1NetworkSeparated() {
        let snap = SystemMonitorSnapshot(
            network: NetworkRate(downBytesPerSecond: 1_200_000, upBytesPerSecond: 80_000),
            wifi: WiFiSignal(rssi: -60, noise: nil, channel: nil, band: nil, txRateMbps: nil)
        )
        let swapped = SystemMonitorSnapshot(
            network: NetworkRate(downBytesPerSecond: 80_000, upBytesPerSecond: 1_200_000),
            wifi: WiFiSignal(rssi: -60, noise: nil, channel: nil, band: nil, txRateMbps: nil)
        )

        for mode in SystemMonitorStatusDisplayMode.allCases {
            var modules = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.network])
            modules.setDisplayMode(mode, for: .network)
            let a = SystemMonitorStatusItemFormatting.stackColumns(snapshot: snap, configuration: modules)
            let b = SystemMonitorStatusItemFormatting.stackColumns(snapshot: swapped, configuration: modules)
            #expect(a != b)
            if mode == .iconOnly {
                #expect(a.first?.pair == nil)
                #expect(a.first?.value == "")
                #expect(a.first?.gauge?.level != a.first?.gauge?.secondaryLevel)
            } else {
                #expect(a.first?.pair?.down != a.first?.pair?.up)
            }

            var combined = SystemMonitorStatusItemConfiguration.newInstall
            combined.enabledGroups = [.networkWiFi]
            combined.setDisplayMode(mode, for: .networkWiFi)
            let ca = SystemMonitorStatusItemFormatting.stackColumns(snapshot: snap, configuration: combined)
            let cb = SystemMonitorStatusItemFormatting.stackColumns(snapshot: swapped, configuration: combined)
            #expect(ca != cb)
            if mode == .iconOnly {
                #expect(ca.first?.value == "")
                #expect(ca.first?.secondaryValue == nil)
                #expect(ca.first?.rings?.outer.level != ca.first?.rings?.outer.secondaryLevel)
            }
        }
    }

    @Test("N-2 group mode drives column content")
    func n2GroupModeContent() {
        let snap = SystemMonitorStatusPreviewSample.snapshot
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.cpuGPU]

        config.setDisplayMode(.valueOnly, for: .cpuGPU)
        let valueOnly = SystemMonitorStatusItemFormatting.stackColumns(snapshot: snap, configuration: config)
        #expect(valueOnly.first?.rings == nil)
        #expect(!(valueOnly.first?.value.isEmpty ?? true))
        #expect(valueOnly.first?.secondaryValue != nil)

        config.setDisplayMode(.iconOnly, for: .cpuGPU)
        let iconOnly = SystemMonitorStatusItemFormatting.stackColumns(snapshot: snap, configuration: config)
        #expect(iconOnly.first?.value == "")
        #expect(iconOnly.first?.secondaryValue == nil)
        #expect(iconOnly.first?.pair == nil)
        #expect(iconOnly.first?.rings != nil)

        config.setDisplayMode(.iconAndValue, for: .cpuGPU)
        let both = SystemMonitorStatusItemFormatting.stackColumns(snapshot: snap, configuration: config)
        #expect(both.first?.rings != nil)
        #expect(!(both.first?.value.isEmpty ?? true))
        #expect(both.first?.secondaryValue != nil)
    }

    @Test("N-3 iconOnly ignores jitter within bucket")
    func n3IconOnlyStable() {
        var modules = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu, .network])
        modules.setDisplayMode(.iconOnly, for: .cpu)
        modules.setDisplayMode(.iconOnly, for: .network)
        let a = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                cpu: 41,
                network: NetworkRate(downBytesPerSecond: 1_200, upBytesPerSecond: 1_200)
            ),
            configuration: modules
        )
        let b = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                cpu: 44.9,
                network: NetworkRate(downBytesPerSecond: 9_800, upBytesPerSecond: 9_800)
            ),
            configuration: modules
        )
        #expect(a == b)

        modules.setDisplayMode(.valueOnly, for: .cpu)
        modules.setDisplayMode(.valueOnly, for: .network)
        let c = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                cpu: 41,
                network: NetworkRate(downBytesPerSecond: 1_200, upBytesPerSecond: 1_200)
            ),
            configuration: modules
        )
        let d = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                cpu: 44.9,
                network: NetworkRate(downBytesPerSecond: 9_800, upBytesPerSecond: 9_800)
            ),
            configuration: modules
        )
        #expect(c != d)

        var combined = SystemMonitorStatusItemConfiguration.newInstall
        combined.enabledGroups = [.cpuGPU]
        combined.setDisplayMode(.iconOnly, for: .cpuGPU)
        let ca = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(cpu: 41, gpu: .percent(10)),
            configuration: combined
        )
        let cb = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(cpu: 44.9, gpu: .percent(10)),
            configuration: combined
        )
        #expect(ca == cb)
    }

    @Test("ST-1 statusTitle independent of display mode")
    func st1StatusTitle() {
        let snap = SystemMonitorSnapshot(cpu: 41, gpu: .percent(30))
        var modules = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu])
        let titles = SystemMonitorStatusDisplayMode.allCases.map { mode -> String in
            modules.setDisplayMode(mode, for: .cpu)
            return SystemMonitorStatusItemFormatting.statusTitle(snapshot: snap, configuration: modules)
        }
        #expect(Set(titles).count == 1)
        #expect(titles[0].contains("CPU 41%"))

        var combined = SystemMonitorStatusItemConfiguration.newInstall
        combined.enabledGroups = [.cpuGPU]
        let combinedTitles = SystemMonitorStatusDisplayMode.allCases.map { mode -> String in
            combined.setDisplayMode(mode, for: .cpuGPU)
            return SystemMonitorStatusItemFormatting.statusTitle(snapshot: snap, configuration: combined)
        }
        #expect(Set(combinedTitles).count == 1)
        #expect(combinedTitles[0].contains("CPU 41% / GPU 30%"))

        var legacy = SystemMonitorStatusItemConfiguration.legacyDefault
        legacy.presentation = .modules
        let b151 = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: snap,
            configuration: SystemMonitorStatusItemConfiguration(
                enabled: true,
                metrics: [.cpu, .gpu]
            )
        )
        #expect(b151 == "CPU 41% · GPU 30%")

        let withSMC = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: snap,
            configuration: .init(enabled: true, metrics: [.thermal]),
            smcCelsius: 45
        )
        #expect(withSMC.contains("TEMP 45°C"))
    }

    @Test("RK-1 statusRender comparison key")
    func rk1RenderKey() {
        let snap = SystemMonitorStatusPreviewSample.snapshot
        let config = SystemMonitorStatusItemConfiguration.newInstall
        let base = SystemMonitorStatusItemFormatting.statusRender(
            snapshot: snap, configuration: config, appearance: .light
        )
        #expect(base == SystemMonitorStatusItemFormatting.statusRender(
            snapshot: snap, configuration: config, appearance: .light
        ))

        var layout = config
        layout.layout = .singleLine
        #expect(base != SystemMonitorStatusItemFormatting.statusRender(
            snapshot: snap, configuration: layout, appearance: .light
        ))

        var ring = config
        ring.ring.size = .large
        #expect(base != SystemMonitorStatusItemFormatting.statusRender(
            snapshot: snap, configuration: ring, appearance: .light
        ))

        #expect(base != SystemMonitorStatusItemFormatting.statusRender(
            snapshot: snap, configuration: config, appearance: .dark
        ))
    }

    // MARK: - UPS (menubar UPS)

    private func upsSnapshot(
        percent: Int?,
        isCharging: Bool? = false,
        onAC: Bool? = true,
        thermal: SystemMonitorThermal = .fair
    ) -> SystemMonitorSnapshot {
        SystemMonitorSnapshot(
            power: PowerReading(
                hasInternalBattery: false,
                battery: BatteryDetail(
                    percent: percent, isCharging: isCharging, onAC: onAC,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: thermal
            )
        )
    }

    @Test("UPS-only combined shows percent, ring and AC plug state")
    func upsCombinedAC() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.batteryThermal]
        let col = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: 100, isCharging: false, onAC: true),
            configuration: config
        ).first
        #expect(col?.header == "UPS")
        #expect(col?.value == "100%")
        #expect(col?.rings?.outer.shape == .continuous)
        #expect(col?.rings?.outer.level == SystemMonitorStatusQuantization.percentBucket(100))
        #expect(col?.rings?.outer.isOnAC == true)
        #expect(col?.rings?.outer.isCharging == false)
        #expect(col?.secondaryHeader == "TEMP")
        #expect(col?.secondaryValue == "偏高")
        #expect(col?.rings?.inner.level == 2)

        let title = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: upsSnapshot(percent: 100, isCharging: false, onAC: true),
            configuration: config
        )
        #expect(title.contains("UPS 100%"))
    }

    @Test("UPS-only combined discharging and low percent")
    func upsCombinedDischarging() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.batteryThermal]
        let discharging = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: 62, isCharging: false, onAC: false),
            configuration: config
        ).first
        #expect(discharging?.header == "UPS")
        #expect(discharging?.value == "62%")
        #expect(discharging?.rings?.outer.shape == .continuous)
        #expect(discharging?.rings?.outer.level == SystemMonitorStatusQuantization.percentBucket(62))
        #expect(discharging?.rings?.outer.isOnAC == false)
        #expect(discharging?.rings?.outer.isCharging == false)

        let low = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: 12, isCharging: false, onAC: false),
            configuration: config
        ).first
        #expect(low?.header == "UPS")
        #expect(low?.value == "12%")
        #expect(low?.rings?.outer.level == SystemMonitorStatusQuantization.percentBucket(12))
        #expect(low?.tint == .critical)

        let zero = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: 0, isCharging: false, onAC: false),
            configuration: config
        ).first
        #expect(zero?.value == "0%")
        #expect(zero?.rings?.outer.level == 0)
    }

    @Test("UPS-only modules shows percent column in all modes")
    func upsModules() {
        for mode in SystemMonitorStatusDisplayMode.allCases {
            var config = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.battery])
            config.setDisplayMode(mode, for: .battery)
            let col = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: upsSnapshot(percent: 100, isCharging: false, onAC: true),
                configuration: config
            ).first
            #expect(col?.header == "UPS")
            #expect(col?.metric == .battery)
            if mode == .iconOnly {
                #expect(col?.value == "")
            } else {
                #expect(col?.value == "100%")
            }
            if mode == .valueOnly {
                #expect(col?.gauge == nil)
                #expect(col?.isBatteryCapsule == false)
            } else {
                #expect(col?.gauge?.kind == .battery)
                #expect(col?.gauge?.level == SystemMonitorStatusQuantization.percentBucket(100))
                #expect(col?.gauge?.isOnAC == true)
                #expect(col?.gauge?.isCharging == false)
                #expect(col?.isBatteryCapsule == true)
            }
        }
        var zeroConfig = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.battery])
        zeroConfig.setDisplayMode(.valueOnly, for: .battery)
        let zero = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: 0, isCharging: false, onAC: false),
            configuration: zeroConfig
        ).first
        #expect(zero?.header == "UPS")
        #expect(zero?.value == "0%")

        let title = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: upsSnapshot(percent: 100, isCharging: false, onAC: true),
            configuration: SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.battery])
        )
        #expect(title.contains("UPS 100%"))
    }

    @Test("UPS without percent keeps UPS in combined and omits modules column")
    func upsMissingPercent() {
        var combined = SystemMonitorStatusItemConfiguration.newInstall
        combined.enabledGroups = [.batteryThermal]
        let col = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: nil, isCharging: false, onAC: true),
            configuration: combined
        ).first
        #expect(col?.header == "UPS")
        #expect(col?.value == "—")
        #expect(col?.rings?.outer.level == nil)
        #expect(col?.tint == .unavailable)
        #expect(col?.secondaryValue == "偏高")
        #expect(col?.rings?.inner.level == 2)

        let modules = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: upsSnapshot(percent: nil, isCharging: false, onAC: true),
            configuration: SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.battery])
        )
        #expect(modules.isEmpty)
    }

    @Test("no battery and no UPS keeps placeholder; internal battery keeps BAT")
    func noSourceAndInternalBattery() {
        var combined = SystemMonitorStatusItemConfiguration.newInstall
        combined.enabledGroups = [.batteryThermal]
        let noSource = SystemMonitorSnapshot(
            power: PowerReading(hasInternalBattery: false, battery: nil, thermal: .fair)
        )
        let col = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: noSource, configuration: combined
        ).first
        #expect(col?.header == "BAT")
        #expect(col?.value == "—")
        #expect(col?.rings?.outer.shape == .dashedTrack)
        #expect(col?.rings?.inner.level == 2)

        let emptyCombined = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: nil, configuration: combined
        )
        #expect(emptyCombined.first(where: { $0.group == .batteryThermal })?.value == "—")
        #expect(emptyCombined.first(where: { $0.group == .batteryThermal })?.header == "BAT")

        let modules = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: noSource,
            configuration: SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.battery])
        )
        #expect(modules.isEmpty)

        let internalSnap = SystemMonitorSnapshot(
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 82, isCharging: false, onAC: false,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .fair
            )
        )
        let internalCombined = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: internalSnap, configuration: combined
        ).first
        #expect(internalCombined?.header == "BAT")
        #expect(internalCombined?.value == "82%")
        let internalModules = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: internalSnap,
            configuration: SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.battery])
        ).first
        #expect(internalModules?.header == "BAT")
    }

    @Test("switching same percent from internal battery to UPS updates render and title")
    func internalToUPSUpdatesRender() {
        var combined = SystemMonitorStatusItemConfiguration.newInstall
        combined.enabledGroups = [.batteryThermal]
        let internalSnap = SystemMonitorSnapshot(
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 82, isCharging: false, onAC: false,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .fair
            )
        )
        let upsSnap = upsSnapshot(percent: 82, isCharging: false, onAC: false)
        let internalRender = SystemMonitorStatusItemFormatting.statusRender(
            snapshot: internalSnap, configuration: combined, appearance: .light
        )
        let upsRender = SystemMonitorStatusItemFormatting.statusRender(
            snapshot: upsSnap, configuration: combined, appearance: .light
        )
        #expect(internalRender != upsRender)
        #expect(internalRender.columns.first?.header == "BAT")
        #expect(upsRender.columns.first?.header == "UPS")
        #expect(SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: internalSnap, configuration: combined
        ).contains("BAT 82%"))
        #expect(SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: upsSnap, configuration: combined
        ).contains("UPS 82%"))
    }

    // MARK: - Cadence

    @Test("C-1 wifi scheduled only when required")
    func c1WifiCadence() {
        var combined = SystemMonitorStatusItemConfiguration.newInstall
        let withWiFi = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: .default,
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: combined.requiredMetrics
        )
        guard case .active(let plan) = SystemMonitorCadence.plan(withWiFi) else {
            Issue.record("expected active"); return
        }
        #expect(plan.sources.contains(.wifi))
        #expect(plan.metrics.contains(.wifiSignal))
        #expect(plan.period(of: .wifi) == 10)

        combined.setGroupEnabled(.networkWiFi, false)
        let withoutGroup = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: .default,
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: combined.requiredMetrics
        )
        guard case .active(let noWiFi) = SystemMonitorCadence.plan(withoutGroup) else {
            Issue.record("expected active"); return
        }
        #expect(!noWiFi.sources.contains(.wifi))

        let modules = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: .default,
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: SystemMonitorStatusItemConfiguration.legacyDefault.requiredMetrics
        )
        guard case .active(let modulesPlan) = SystemMonitorCadence.plan(modules) else {
            Issue.record("expected active"); return
        }
        #expect(!modulesPlan.sources.contains(.wifi))
    }

    @Test("C-2 combined requiredMetrics drive sources")
    func c2RequiredMetricsSources() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.memoryDisk]
        let diskOnly = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: .default,
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: config.requiredMetrics
        )
        guard case .active(let disk) = SystemMonitorCadence.plan(diskOnly) else {
            Issue.record("expected active"); return
        }
        #expect(disk.sources.contains(.disk))
        #expect(!disk.sources.contains(.power))
        #expect(!disk.sources.contains(.smc))

        config.enabledGroups = [.batteryThermal]
        let battery = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: .default,
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: config.requiredMetrics,
            smcEnabled: true
        )
        guard case .active(let bat) = SystemMonitorCadence.plan(battery) else {
            Issue.record("expected active"); return
        }
        #expect(bat.sources.contains(.smc))
        #expect(bat.sources.contains(.power))
    }
}
