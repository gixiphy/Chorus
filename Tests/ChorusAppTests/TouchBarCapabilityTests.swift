import Foundation
import Testing
@testable import Chorus

private struct FakeEnvironment: TouchBarEnvironmentReading {
    var model: String?
    var service: TouchBarService

    func modelIdentifier() -> String? { model }
    func serviceObservation() -> TouchBarService { service }
}

private struct FakeRunningApps: TouchBarRunningApplicationReading {
    var names: [String] = []
    var error: TouchBarRunningApplicationReadError?

    func runningApplicationNames() throws -> [String] {
        if let error { throw error }
        return names
    }
}

@MainActor
private final class FakeRuntime: TouchBarRuntimeInspecting {
    var framework: TouchBarProbeState
    var symbols: [TouchBarSymbolObservation]
    private(set) var shutdownCount = 0

    init(
        framework: TouchBarProbeState = .present,
        symbols: [TouchBarSymbolObservation] = TouchBarCapabilityTests.allPresentSymbols()
    ) {
        self.framework = framework
        self.symbols = symbols
    }

    func frameworkState() -> TouchBarProbeState { framework }
    func inspectSymbols() -> [TouchBarSymbolObservation] { symbols }
    func shutdown() { shutdownCount += 1 }
}

@Suite("TouchBarCapability")
@MainActor
struct TouchBarCapabilityTests {
    static let requiredPresentSelector =
        "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"
    static let requiredDismissSelector = "dismissSystemModalTouchBar:"
    static let optionalLegacySelector =
        "presentSystemModalFunctionBar:placement:systemTrayItemIdentifier:"
    static let optionalMinimizeSelector = "minimizeSystemModalTouchBar:"
    static let optionalAddTraySelector = "addSystemTrayItem:"
    static let optionalRemoveTraySelector = "removeSystemTrayItem:"
    static let optionalControlStripSymbol = "DFRElementSetControlStripPresenceForIdentifier"
    static let optionalCloseBoxSymbol = "DFRSystemModalShowsCloseBoxWhenFrontMost"
    static let optionalServerPIDSymbol = "_DFRGetServerPID"

    static func allPresentSymbols() -> [TouchBarSymbolObservation] {
        [
            .init(name: requiredPresentSelector, required: true, state: .present, typeEncoding: "v@:@@"),
            .init(name: requiredDismissSelector, required: true, state: .present, typeEncoding: "v@:@"),
            .init(name: optionalLegacySelector, required: false, state: .present, typeEncoding: "v@:@@"),
            .init(name: optionalMinimizeSelector, required: false, state: .present, typeEncoding: "v@:@"),
            .init(name: optionalAddTraySelector, required: false, state: .present, typeEncoding: "v@:@"),
            .init(name: optionalRemoveTraySelector, required: false, state: .present, typeEncoding: "v@:@"),
            .init(name: optionalControlStripSymbol, required: false, state: .present, typeEncoding: nil),
            .init(name: optionalCloseBoxSymbol, required: false, state: .present, typeEncoding: nil),
            .init(name: optionalServerPIDSymbol, required: false, state: .present, typeEncoding: nil),
        ]
    }

    @Test("unknownModelRemainsUnknown")
    func unknownModelRemainsUnknown() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "Mac16,7", service: .notObserved),
            runtime: FakeRuntime()
        )
        #expect(report.hardware == .unknown)
        #expect(report.reasons.contains("hardwareUnknown"))
        #expect(!report.reasons.contains("hardwareAbsent"))
    }

    @Test("hardwareOverrideChangesHardwareOnly")
    func hardwareOverrideChangesHardwareOnly() {
        let present = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "Mac16,7", service: .notObserved),
            runtime: FakeRuntime(),
            route: nil,
            hardwareOverride: .treatAsPresent
        )
        #expect(present.hardware == .present)
        #expect(!present.reasons.contains("hardwareUnknown"))
        #expect(!present.reasons.contains("hardwareAbsent"))

        let absent = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime(),
            route: nil,
            hardwareOverride: .treatAsAbsent
        )
        #expect(absent.hardware == .absent)
        #expect(absent.reasons.contains("hardwareAbsent"))
    }

    @Test("overrideNeverAllowsPresentationWithoutABI")
    func overrideNeverAllowsPresentationWithoutABI() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime(framework: .present, symbols: Self.allPresentSymbols()),
            route: nil,
            hardwareOverride: .treatAsPresent
        )
        #expect(report.hardware == .present)
        #expect(report.presentationAllowed == false)
        #expect(report.reasons.contains("abiUnverified"))
    }

    @Test("knownM1IsPresent")
    func knownM1IsPresent() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime()
        )
        #expect(report.hardware == .present)
        #expect(!report.reasons.contains("hardwareUnknown"))
        #expect(!report.reasons.contains("hardwareAbsent"))
    }

    @Test("serviceDoesNotProveHardware")
    func serviceDoesNotProveHardware() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "Mac16,7", service: .observed),
            runtime: FakeRuntime()
        )
        #expect(report.service == .observed)
        #expect(report.hardware == .unknown)
        #expect(report.presentationAllowed == false)
    }

    @Test("missingModelIsUnknown")
    func missingModelIsUnknown() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: nil, service: .unknown),
            runtime: FakeRuntime()
        )
        #expect(report.model == nil)
        #expect(report.hardware == .unknown)
        #expect(report.reasons.contains("hardwareUnknown"))
    }

    @Test("allMetadataPresentStillDisablesPresentation")
    func allMetadataPresentStillDisablesPresentation() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime(framework: .present, symbols: Self.allPresentSymbols()),
            route: nil
        )
        #expect(report.schemaVersion == 1)
        #expect(report.abiVerified == false)
        #expect(report.presentationAllowed == false)
        #expect(report.reasons == ["abiUnverified"])
        #expect(report.symbols.count == 9)
    }

    @Test(
        "presentationPolicyTable",
        arguments: [
            (TouchBarHardware.present, TouchBarProbeState.present, true, true, true),
            (.present, .present, true, false, false),
            (.present, .present, false, true, false),
            (.present, .missing, true, true, false),
            (.unknown, .present, true, true, false),
            (.absent, .present, true, true, false),
        ] as [(TouchBarHardware, TouchBarProbeState, Bool, Bool, Bool)]
    )
    func presentationPolicyTable(
        hardware: TouchBarHardware,
        framework: TouchBarProbeState,
        requiredOK: Bool,
        hasRoute: Bool,
        expected: Bool
    ) {
        let route: TouchBarABIRoute? = hasRoute ? TouchBarABIRoute(macOSMajorVersion: 26) : nil
        #expect(
            TouchBarPresentationPolicy.allows(
                hardware: hardware,
                framework: framework,
                requiredSymbolsOK: requiredOK,
                route: route
            ) == expected
        )
    }

    @Test("injectedRouteAllowsPresentationWhenReady")
    func injectedRouteAllowsPresentationWhenReady() {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime(framework: .present, symbols: Self.allPresentSymbols()),
            route: TouchBarABIRoute(macOSMajorVersion: 26)
        )
        #expect(report.presentationAllowed == true)
        #expect(report.abiVerified == true)
        #expect(!report.reasons.contains("abiUnverified"))
    }

    @Test("missingRequiredDisablesPresentation present selector")
    func missingRequiredPresentDisablesPresentation() {
        assertMissingRequiredDisablesPresentation(Self.requiredPresentSelector)
    }

    @Test("missingRequiredDisablesPresentation dismiss selector")
    func missingRequiredDismissDisablesPresentation() {
        assertMissingRequiredDisablesPresentation(Self.requiredDismissSelector)
    }

    private func assertMissingRequiredDisablesPresentation(_ missingName: String) {
        var symbols = Self.allPresentSymbols()
        symbols = symbols.map { symbol in
            guard symbol.name == missingName else { return symbol }
            return TouchBarSymbolObservation(
                name: symbol.name,
                required: true,
                state: .missing,
                typeEncoding: nil
            )
        }
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime(framework: .present, symbols: symbols)
        )
        #expect(report.presentationAllowed == false)
        #expect(report.abiVerified == false)
        #expect(report.reasons.contains("missing:\(missingName)"))
        #expect(report.reasons.last == "abiUnverified")
    }

    @Test("missingOptionalIsDiagnosticOnly")
    func missingOptionalIsDiagnosticOnly() {
        var symbols = Self.allPresentSymbols()
        symbols = symbols.map { symbol in
            guard !symbol.required else { return symbol }
            return TouchBarSymbolObservation(
                name: symbol.name,
                required: false,
                state: .missing,
                typeEncoding: nil
            )
        }
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime(framework: .present, symbols: symbols)
        )
        #expect(report.presentationAllowed == false)
        #expect(report.abiVerified == false)
        #expect(report.reasons == ["abiUnverified"])
        for symbol in symbols where !symbol.required {
            #expect(!report.reasons.contains("missing:\(symbol.name)"))
        }
        #expect(report.symbols.filter { !$0.required && $0.state == .missing }.count == 7)
    }

    @Test("reportRoundTripsJSON")
    func reportRoundTripsJSON() throws {
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: .observed),
            runtime: FakeRuntime()
        )
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(TouchBarProbeReport.self, from: data)
        #expect(decoded == report)
        #expect(decoded.schemaVersion == 1)
    }

    @Test("reasonsHaveStableOrder")
    func reasonsHaveStableOrder() {
        var symbols = Self.allPresentSymbols()
        symbols = symbols.map { symbol in
            if symbol.name == Self.requiredPresentSelector {
                return TouchBarSymbolObservation(
                    name: symbol.name,
                    required: true,
                    state: .missing,
                    typeEncoding: nil
                )
            }
            if symbol.name == Self.requiredDismissSelector {
                return TouchBarSymbolObservation(
                    name: symbol.name,
                    required: true,
                    state: .unknown,
                    typeEncoding: nil
                )
            }
            return symbol
        }
        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "UnknownBook", service: .notObserved),
            runtime: FakeRuntime(framework: .missing, symbols: symbols)
        )
        #expect(report.reasons == [
            "hardwareUnknown",
            "serviceNotObserved",
            "frameworkMissing",
            "missing:\(Self.requiredPresentSelector)",
            "unknown:\(Self.requiredDismissSelector)",
            "abiUnverified",
        ])
    }

    @Test("serviceReadFailureIsUnknownNotAbsent")
    func serviceReadFailureIsUnknownNotAbsent() {
        let environment = TouchBarSystemEnvironment(
            runningApplications: FakeRunningApps(error: .enumerationFailed)
        )
        #expect(environment.serviceObservation() == .unknown)

        let report = TouchBarCapability.probe(
            environment: FakeEnvironment(model: "MacBookPro17,1", service: environment.serviceObservation()),
            runtime: FakeRuntime()
        )
        #expect(report.service == .unknown)
        #expect(report.reasons.contains("serviceUnknown"))
        #expect(!report.reasons.contains("serviceNotObserved"))
        #expect(report.hardware == .present)
        #expect(report.presentationAllowed == false)
    }

    @Test("serviceNotSeeingCandidatesIsNotObserved")
    func serviceNotSeeingCandidatesIsNotObserved() {
        let environment = TouchBarSystemEnvironment(
            runningApplications: FakeRunningApps(names: ["Finder", "Safari"])
        )
        #expect(environment.serviceObservation() == .notObserved)
        #expect(environment.serviceObservation() != .unknown)
    }

    @Test("serviceSeeingCandidateIsObserved")
    func serviceSeeingCandidateIsObserved() {
        let environment = TouchBarSystemEnvironment(
            runningApplications: FakeRunningApps(names: ["ControlStrip", "Dock"])
        )
        #expect(environment.serviceObservation() == .observed)
    }
}
