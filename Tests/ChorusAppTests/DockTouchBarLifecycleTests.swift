import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockTouchBarLifecycle")
@MainActor
struct DockTouchBarLifecycleTests {
    @Test("presentRefusedWhileABIUnverified")
    func presentRefusedWhileABIUnverified() {
        let controller = DockTouchBarController { _ in }
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        let snapshot = DockSnapshot(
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
        let outcome = controller.presentIfAllowed(snapshot: snapshot, settings: settings)
        #expect(outcome == .refused(reason: TouchBarPrivateBridge.presentationDisabledReason))
        #expect(!controller.isPresented)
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
