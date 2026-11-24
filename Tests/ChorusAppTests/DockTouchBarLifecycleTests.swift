import ChorusCore
import Foundation
import Testing
@testable import Chorus

private final class LifecycleRecordingLoader: TouchBarFrameworkLoading {
    var openResult: UnsafeMutableRawPointer?
    var presentSymbols: Set<String> = []

    func open(path: String) -> UnsafeMutableRawPointer? { openResult }
    func contains(symbol: String, handle: UnsafeMutableRawPointer) -> Bool {
        presentSymbols.contains(symbol)
    }
    func close(handle: UnsafeMutableRawPointer) {}
}

private final class LifecycleRecordingSelectors: TouchBarSelectorInspecting {
    var encodings: [String: String] = [:]

    func typeEncoding(className: String, selectorName: String) -> String? {
        encodings["\(className).\(selectorName)"]
    }
}

@MainActor
private final class LifecycleRecordingInvoker: TouchBarPrivateInvoking {
    private(set) var invocationAttempts = 0

    func presentSystemModal(
        touchBar: AnyObject,
        placement: Int64,
        systemTrayItemIdentifier: String?
    ) {
        invocationAttempts += 1
    }

    func dismissSystemModal(touchBar: AnyObject) {
        invocationAttempts += 1
    }
}

@Suite("DockTouchBarLifecycle")
@MainActor
struct DockTouchBarLifecycleTests {
    private func sampleSnapshot() -> DockSnapshot {
        DockSnapshot(
            version: 1,
            pinned: [
                DockAppEntry(
                    identity: DockAppIdentity(
                        bundleIdentifier: DockCatalogPolicy.finderBundleIdentifier,
                        appURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
                    ),
                    displayName: "Finder",
                    isFinder: true,
                    isPinned: true
                )
            ],
            running: []
        )
    }

    @Test("presentRefusedWhileABIUnverified")
    func presentRefusedWhileABIUnverified() {
        let controller = DockTouchBarController { _ in }
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        let outcome = controller.presentIfAllowed(snapshot: sampleSnapshot(), settings: settings)
        #expect(outcome == .refused(reason: TouchBarPrivateBridge.presentationDisabledReason))
        #expect(!controller.isPresented)
        controller.shutdown()
    }

    @Test("presentTwiceDoesNotRecurse")
    func presentTwiceDoesNotRecurse() {
        let loader = LifecycleRecordingLoader()
        loader.openResult = UnsafeMutableRawPointer(bitPattern: 0x5AFE_2001)
        loader.presentSymbols = [
            "DFRElementSetControlStripPresenceForIdentifier",
            "DFRSystemModalShowsCloseBoxWhenFrontMost",
            "_DFRGetServerPID",
        ]
        let selectors = LifecycleRecordingSelectors()
        selectors.encodings = [
            "NSTouchBar.presentSystemModalTouchBar:placement:systemTrayItemIdentifier:": "v@:@@",
            "NSTouchBar.dismissSystemModalTouchBar:": "v@:@",
            "NSTouchBar.presentSystemModalFunctionBar:placement:systemTrayItemIdentifier:": "v@:@@",
            "NSTouchBar.minimizeSystemModalTouchBar:": "v@:@",
            "NSTouchBarItem.addSystemTrayItem:": "v@:@",
            "NSTouchBarItem.removeSystemTrayItem:": "v@:@",
        ]
        let invoker = LifecycleRecordingInvoker()
        let bridge = TouchBarPrivateBridge(
            loader: loader,
            selectors: selectors,
            invoker: invoker,
            abiRoute: TouchBarABIRoute(macOSMajorVersion: 26)
        )
        let controller = DockTouchBarController(bridge: bridge) { _ in }
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        let snapshot = sampleSnapshot()

        let first = controller.presentIfAllowed(snapshot: snapshot, settings: settings)
        #expect(first == .presented)
        controller.update(snapshot: snapshot, settings: settings)
        let third = controller.presentIfAllowed(snapshot: snapshot, settings: settings)
        #expect(third == .presented)
        #expect(invoker.invocationAttempts == 3)
        #expect(controller.isPresented)
        controller.shutdown()
    }

    @Test("repeatedShutdownIsSafe")
    func repeatedShutdownIsSafe() {
        let controller = DockTouchBarController { _ in }
        controller.dismiss()
        controller.shutdown()
        controller.shutdown()
        #expect(!controller.isPresented)
    }
}
