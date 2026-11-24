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

    @Test func processReaderIncludesSelf() {
        let processes = SystemProcessReader().read()
        #expect(processes != nil)
        #expect(processes?[getpid()] != nil)
    }

    @Test func wifiSignalReaderReturnsNilOrValidRSSI() {
        let signal = WiFiSignalReader().read()
        if let rssi = signal?.rssi {
            #expect((-120...0).contains(rssi))
        }
    }
}
