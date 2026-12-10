import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("SystemMonitorExtendedReader")
struct SystemMonitorExtendedReaderTests {
    @Test func diskIOTotalsSumsAndSkipsMissingKeys() {
        let totals = SystemDiskIOReader.totals(statistics: [
            ["Bytes (Read)": 100, "Bytes (Write)": 40],
            ["Bytes (Read)": 50],
            ["other": 1],
        ])
        #expect(totals?.read == 150)
        #expect(totals?.write == 40)
    }

    @Test func batteryHealthPrefersAppleRawMaxAndComputesWatts() {
        let health = BatteryHealthReader.parse([
            "CycleCount": 120,
            "DesignCapacity": 5000,
            "AppleRawMaxCapacity": 4500,
            "NominalChargeCapacity": 4000,
            "Voltage": 12000,
            "Amperage": -1000,
        ])
        #expect(health?.cycleCount == 120)
        #expect(health?.maxCapacity == 4500)
        #expect(health?.healthPercent == 90)
        #expect(health?.watts == 12)

        let noDesign = BatteryHealthReader.parse([
            "CycleCount": 10,
            "AppleRawMaxCapacity": 4500,
        ])
        #expect(noDesign?.healthPercent == nil)
        #expect(noDesign?.maxCapacity == 4500)
    }

    @Test func coreLoadReaderMatchesProcessorCount() {
        let cores = SystemCoreLoadReader().read()
        #expect(cores != nil)
        #expect(cores?.count == ProcessInfo.processInfo.activeProcessorCount)
    }

    @Test func processReaderIncludesSelf() throws {
        let reader = SystemProcessReader()
        let first = try #require(reader.read()?[getpid()])
        let second = try #require(reader.read()?[getpid()])
        #expect(first.startIdentity > 0)
        #expect(first.startIdentity == second.startIdentity)
        #expect(second.cpuNanos >= first.cpuNanos)
        #expect(first.memoryBytes != nil)
        #expect(first.diskBytesRead != nil)
        #expect(first.diskBytesWritten != nil)
        #expect(first.energyNanojoules != nil)
    }

    @Test func machineInfoResolvesModelAndPreservesMissingFields() {
        let version = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)
        let keys = ["hw.model": "Mac17,2", "machdep.cpu.brand_string": "Apple M5"]
        let result = SystemMonitorMachineInfoReader.read(
            sysctl: { keys[$0] }, productName: { "MacBook Pro (14-inch, M5)" }, version: version
        )
        #expect(result.model == "MacBook Pro (14-inch, M5)")
        #expect(result.chip == "Apple M5")
        #expect(result.macOSVersion == "27.2.1")
        let fallback = SystemMonitorMachineInfoReader.read(
            sysctl: { keys[$0] }, productName: { "Mac17,2" }, version: version
        )
        #expect(fallback.model == "Mac17,2")
        let missing = SystemMonitorMachineInfoReader.read(
            sysctl: { _ in nil }, productName: { nil },
            version: OperatingSystemVersion(majorVersion: 0, minorVersion: 0, patchVersion: 0)
        )
        #expect(missing.model == nil)
        #expect(missing.chip == nil)
        #expect(missing.macOSVersion == nil)
        #expect(SystemMonitorMachineInfoReader.local.model?.isEmpty == false)
    }

    @Test func wifiSignalReaderReturnsNilOrValidRSSI() {
        let signal = WiFiSignalReader().read()
        if let rssi = signal?.rssi {
            #expect((-120...0).contains(rssi))
        }
    }
}
