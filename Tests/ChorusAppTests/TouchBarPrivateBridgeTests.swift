import Foundation
import Testing
@testable import Chorus

private final class RecordingLoader: TouchBarFrameworkLoading {
    struct OpenCall: Equatable {
        var path: String
    }

    struct ContainsCall: Equatable {
        var symbol: String
        var handleBitPattern: UInt
    }

    struct CloseCall: Equatable {
        var handleBitPattern: UInt
    }

    var openResult: UnsafeMutableRawPointer?
    var presentSymbols: Set<String> = []
    private(set) var openCalls: [OpenCall] = []
    private(set) var containsCalls: [ContainsCall] = []
    private(set) var closeCalls: [CloseCall] = []

    func open(path: String) -> UnsafeMutableRawPointer? {
        openCalls.append(OpenCall(path: path))
        return openResult
    }

    func contains(symbol: String, handle: UnsafeMutableRawPointer) -> Bool {
        containsCalls.append(
            ContainsCall(symbol: symbol, handleBitPattern: UInt(bitPattern: handle))
        )
        return presentSymbols.contains(symbol)
    }

    func close(handle: UnsafeMutableRawPointer) {
        closeCalls.append(CloseCall(handleBitPattern: UInt(bitPattern: handle)))
    }
}

private final class RecordingSelectors: TouchBarSelectorInspecting {
    struct EncodingCall: Equatable {
        var className: String
        var selectorName: String
    }

    var encodings: [String: String] = [:]
    private(set) var calls: [EncodingCall] = []

    func typeEncoding(className: String, selectorName: String) -> String? {
        calls.append(EncodingCall(className: className, selectorName: selectorName))
        return encodings["\(className).\(selectorName)"]
    }
}

@MainActor
private final class RecordingInvoker: TouchBarPrivateInvoking {
    private(set) var invocationAttempts = 0
    private(set) var presentCalls = 0
    private(set) var dismissCalls = 0

    func presentSystemModal(
        touchBar: AnyObject,
        placement: Int64,
        systemTrayItemIdentifier: String?
    ) {
        invocationAttempts += 1
        presentCalls += 1
    }

    func dismissSystemModal(touchBar: AnyObject) {
        invocationAttempts += 1
        dismissCalls += 1
    }
}

@Suite("TouchBarPrivateBridge")
@MainActor
struct TouchBarPrivateBridgeTests {
    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation"

    private static let requiredPresent =
        "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"
    private static let requiredDismiss = "dismissSystemModalTouchBar:"
    private static let optionalLegacy =
        "presentSystemModalFunctionBar:placement:systemTrayItemIdentifier:"
    private static let optionalMinimize = "minimizeSystemModalTouchBar:"
    private static let optionalAddTray = "addSystemTrayItem:"
    private static let optionalRemoveTray = "removeSystemTrayItem:"
    private static let optionalControlStrip = "DFRElementSetControlStripPresenceForIdentifier"
    private static let optionalCloseBox = "DFRSystemModalShowsCloseBoxWhenFrontMost"
    private static let optionalServerPID = "_DFRGetServerPID"

    private static let expectedSelectorOrder: [(className: String, selector: String)] = [
        ("NSTouchBar", requiredPresent),
        ("NSTouchBar", requiredDismiss),
        ("NSTouchBar", optionalLegacy),
        ("NSTouchBar", optionalMinimize),
        ("NSTouchBarItem", optionalAddTray),
        ("NSTouchBarItem", optionalRemoveTray),
    ]

    private static let expectedCSymbols = [
        optionalControlStrip,
        optionalCloseBox,
        optionalServerPID,
    ]

    private var fakeHandle: UnsafeMutableRawPointer {
        UnsafeMutableRawPointer(bitPattern: 0x5AFE_1001)!
    }

    private func makeAllPresentSelectors() -> RecordingSelectors {
        let selectors = RecordingSelectors()
        selectors.encodings = [
            "NSTouchBar.\(Self.requiredPresent)": "v@:@@",
            "NSTouchBar.\(Self.requiredDismiss)": "v@:@",
            "NSTouchBar.\(Self.optionalLegacy)": "v@:@@",
            "NSTouchBar.\(Self.optionalMinimize)": "v@:@",
            "NSTouchBarItem.\(Self.optionalAddTray)": "v@:@",
            "NSTouchBarItem.\(Self.optionalRemoveTray)": "v@:@",
        ]
        return selectors
    }

    @Test("failedOpenNeverLooksUpSymbols")
    func failedOpenNeverLooksUpSymbols() {
        let loader = RecordingLoader()
        loader.openResult = nil
        let selectors = makeAllPresentSelectors()
        let invoker = RecordingInvoker()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors, invoker: invoker)

        #expect(bridge.frameworkState() == .missing)
        let symbols = bridge.inspectSymbols()
        #expect(loader.containsCalls.isEmpty)
        #expect(symbols.filter { Self.expectedCSymbols.contains($0.name) }.allSatisfy { $0.state == .unknown })
        #expect(loader.openCalls == [RecordingLoader.OpenCall(path: Self.frameworkPath)])
        #expect(invoker.invocationAttempts == 0)
        #expect(bridge.invocationAttempts == 0)
    }

    @Test("missingSymbolIsReportedWithoutCall")
    func missingSymbolIsReportedWithoutCall() {
        let loader = RecordingLoader()
        loader.openResult = fakeHandle
        loader.presentSymbols = [Self.optionalCloseBox]
        let selectors = makeAllPresentSelectors()
        let invoker = RecordingInvoker()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors, invoker: invoker)

        #expect(bridge.frameworkState() == .present)
        let symbols = bridge.inspectSymbols()
        let byName = Dictionary(uniqueKeysWithValues: symbols.map { ($0.name, $0) })
        #expect(byName[Self.optionalControlStrip]?.state == .missing)
        #expect(byName[Self.optionalCloseBox]?.state == .present)
        #expect(byName[Self.optionalServerPID]?.state == .missing)
        #expect(loader.containsCalls.map(\.symbol) == Self.expectedCSymbols)
        #expect(invoker.invocationAttempts == 0)
        bridge.shutdown()
    }

    @Test("selectorEncodingIsRecordedWithoutInvocation")
    func selectorEncodingIsRecordedWithoutInvocation() {
        let loader = RecordingLoader()
        loader.openResult = fakeHandle
        loader.presentSymbols = Set(Self.expectedCSymbols)
        let selectors = makeAllPresentSelectors()
        let invoker = RecordingInvoker()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors, invoker: invoker)

        let symbols = bridge.inspectSymbols()
        let expectedCalls = Self.expectedSelectorOrder.map {
            RecordingSelectors.EncodingCall(className: $0.className, selectorName: $0.selector)
        }
        #expect(selectors.calls == expectedCalls)
        let present = symbols.first { $0.name == Self.requiredPresent }
        #expect(present?.typeEncoding == "v@:@@")
        #expect(present?.state == .present)
        #expect(invoker.invocationAttempts == 0)
        bridge.shutdown()
    }

    @Test("legacySelectorDoesNotSubstituteRequiredSelector")
    func legacySelectorDoesNotSubstituteRequiredSelector() {
        let loader = RecordingLoader()
        loader.openResult = fakeHandle
        loader.presentSymbols = Set(Self.expectedCSymbols)
        let selectors = RecordingSelectors()
        selectors.encodings = [
            "NSTouchBar.\(Self.optionalLegacy)": "v@:@@",
            "NSTouchBar.\(Self.requiredDismiss)": "v@:@",
        ]
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors)
        let symbols = bridge.inspectSymbols()
        let byName = Dictionary(uniqueKeysWithValues: symbols.map { ($0.name, $0) })
        #expect(byName[Self.requiredPresent]?.state == .missing)
        #expect(byName[Self.requiredPresent]?.required == true)
        #expect(byName[Self.optionalLegacy]?.state == .present)
        #expect(byName[Self.optionalLegacy]?.required == false)
        bridge.shutdown()
    }

    @Test("shutdownClosesOnce")
    func shutdownClosesOnce() {
        let loader = RecordingLoader()
        let handle = fakeHandle
        loader.openResult = handle
        loader.presentSymbols = Set(Self.expectedCSymbols)
        let selectors = makeAllPresentSelectors()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors)

        _ = bridge.frameworkState()
        _ = bridge.inspectSymbols()
        bridge.shutdown()
        bridge.shutdown()
        #expect(loader.closeCalls.count == 1)
        #expect(loader.closeCalls.first?.handleBitPattern == UInt(bitPattern: handle))
    }

    @Test("failedOpenNeverCloses")
    func failedOpenNeverCloses() {
        let loader = RecordingLoader()
        loader.openResult = nil
        let selectors = makeAllPresentSelectors()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors)
        _ = bridge.frameworkState()
        _ = bridge.inspectSymbols()
        bridge.shutdown()
        bridge.shutdown()
        #expect(loader.closeCalls.isEmpty)
    }

    @Test("probeAfterShutdownIsUnknown")
    func probeAfterShutdownIsUnknown() {
        let loader = RecordingLoader()
        loader.openResult = fakeHandle
        loader.presentSymbols = Set(Self.expectedCSymbols)
        let selectors = makeAllPresentSelectors()
        let invoker = RecordingInvoker()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors, invoker: invoker)

        #expect(bridge.frameworkState() == .present)
        bridge.shutdown()
        #expect(bridge.frameworkState() == .unknown)
        let symbols = bridge.inspectSymbols()
        #expect(symbols.allSatisfy { $0.state == .unknown })
        #expect(loader.openCalls.count == 1)
        let containsBefore = loader.containsCalls.count
        _ = bridge.inspectSymbols()
        #expect(loader.containsCalls.count == containsBefore)
        #expect(invoker.invocationAttempts == 0)
    }

    @Test("frameworkFailureStillInspectsSelectors")
    func frameworkFailureStillInspectsSelectors() {
        let loader = RecordingLoader()
        loader.openResult = nil
        let selectors = makeAllPresentSelectors()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors)

        let symbols = bridge.inspectSymbols()
        #expect(bridge.frameworkState() == .missing)
        #expect(symbols.count == Self.expectedSelectorOrder.count + Self.expectedCSymbols.count)
        #expect(selectors.calls.count == Self.expectedSelectorOrder.count)
        #expect(symbols.filter { $0.required }.map(\.name) == [Self.requiredPresent, Self.requiredDismiss])
        #expect(symbols.filter { Self.expectedCSymbols.contains($0.name) }.allSatisfy { $0.state == .unknown })
        #expect(loader.containsCalls.isEmpty)
    }

    @Test("unverifiedPresentRefusesWithoutInvocation")
    func unverifiedPresentRefusesWithoutInvocation() {
        let loader = RecordingLoader()
        loader.openResult = fakeHandle
        loader.presentSymbols = Set(Self.expectedCSymbols)
        let selectors = makeAllPresentSelectors()
        let invoker = RecordingInvoker()
        let bridge = TouchBarPrivateBridge(loader: loader, selectors: selectors, invoker: invoker)
        let bar = NSObject()

        let outcome = bridge.present(touchBar: bar)
        #expect(outcome == .refused(reason: TouchBarPrivateBridge.presentationDisabledReason))
        #expect(invoker.invocationAttempts == 0)
        #expect(bridge.invocationAttempts == 0)
        #expect(!bridge.isPresenting)
        #expect(TouchBarPrivateBridge.abiVerified == false)
    }

    @Test("invocationAttemptsIncrementsWhenInvokerCalled")
    func invocationAttemptsIncrementsWhenInvokerCalled() {
        // Proves the counter is live: if probe paths ever called private entry
        // points, `invocationAttempts == 0` assertions would fail.
        let invoker = RecordingInvoker()
        #expect(invoker.invocationAttempts == 0)
        invoker.presentSystemModal(touchBar: NSObject(), placement: 0, systemTrayItemIdentifier: nil)
        #expect(invoker.invocationAttempts == 1)
        invoker.dismissSystemModal(touchBar: NSObject())
        #expect(invoker.invocationAttempts == 2)
    }
}
