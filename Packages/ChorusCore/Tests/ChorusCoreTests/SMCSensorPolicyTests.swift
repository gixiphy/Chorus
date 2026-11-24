import Foundation
import Testing
@testable import ChorusCore

@Suite("SMCSensorPolicy")
struct SMCSensorPolicyTests {
    @Test func classifiesKeys() {
        #expect(SMCSensorPolicy.classify(SMCKey("Tp01")) == .temperature)
        #expect(SMCSensorPolicy.classify(SMCKey("FNum")) == .fanCount)
        #expect(SMCSensorPolicy.classify(SMCKey("F0Ac")) == .fanActual(index: 0))
        #expect(SMCSensorPolicy.classify(SMCKey("Bxxx")) == .ignored)
    }

    @Test func temperatureRangeFilter() {
        #expect(!SMCSensorPolicy.isTemperatureInRange(0.5))
        #expect(!SMCSensorPolicy.isTemperatureInRange(131))
        #expect(SMCSensorPolicy.isTemperatureInRange(42))
    }

    @Test func sampleBudgetAtMostTen() {
        let temps = (0..<20).map { (SMCKey(String(format: "T%02dP", $0)), Double(50 + $0)) }
        let fans = [SMCKey("F0Ac"), SMCKey("F1Ac"), SMCKey("F2Ac")]
        let selected = SMCSensorPolicy.selectSampleKeys(
            temperatures: temps.map { (key: $0.0, celsius: $0.1) },
            fanActualKeys: fans,
            rotation: 0
        )
        #expect(selected.count <= 10)
        #expect(selected.filter { $0.string.hasPrefix("T") }.count <= 8)
        #expect(selected.filter { $0.string.hasSuffix("Ac") }.count <= 2)
    }

    @Test func discoveryTickBudget() {
        #expect(SMCSensorPolicy.discoveryTicksNeeded(keyCount: 1500) == 15)
        #expect(SMCSensorPolicy.maxDiscoverPerTick == 100)
    }

    @Test func failureReasons() {
        #expect(SMCSensorPolicy.unavailableAfterOpenFailure() == .openFailed)
        #expect(SMCSensorPolicy.unavailableAfterDiscovery(temperatures: 0, fans: 0) == .noSensors)
        #expect(SMCSensorPolicy.unavailableAfterDiscovery(temperatures: 1, fans: 0) == nil)
        #expect(SMCSensorPolicy.unavailableAfterReadFailures(2) == nil)
        #expect(SMCSensorPolicy.unavailableAfterReadFailures(3) == .readFailed)
    }
}
