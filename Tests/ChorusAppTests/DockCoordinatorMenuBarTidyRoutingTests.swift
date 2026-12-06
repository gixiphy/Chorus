import AppKit
import ChorusCore
import Foundation
import MenuBarTidyKit
import Testing
@testable import Chorus

@Suite("DockCoordinatorMenuBarTidyRouting", .serialized)
@MainActor
struct DockCoordinatorMenuBarTidyRoutingTests {
    private func makeTidy(
        hidden: [String] = [],
        backend: MenuBarTidyRecordingBackend = MenuBarTidyRecordingBackend()
    ) -> (SettingsStore, MenuBarTidyController, MenuBarTidyRecordingBackend, String) {
        let suite = "test-mbt-route-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = true
        settings.menuBarTidyHiddenBundleIDs = hidden
        let tidy = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: backend
        )
        tidy.installLocationOKForTesting = true
        tidy.accessibilityTrustedForTesting = true
        tidy.privateAPIAvailableForTesting = true
        tidy.clockTapOKForTesting = true
        tidy.osSupportsForTesting = true
        return (settings, tidy, backend, suite)
    }

    private func menuEntry(
        id: String = "com.example.menu",
        pid: pid_t = 1234,
        isMenuBarOnly: Bool = true
    ) -> DockAppEntry {
        DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: id,
                appURL: URL(fileURLWithPath: "/Applications/Menu.app")
            ),
            displayName: "Menu",
            isRunning: true,
            processIdentifier: pid,
            isMenuBarOnly: isMenuBarOnly
        )
    }

    @Test func routesHiddenMenuBarOnlyWhenHolding() async {
        let (_, tidy, _, suite) = makeTidy(hidden: ["com.example.menu"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        tidy.runningBundleIDsForTesting = ["com.example.menu", "com.hermes.Chorus"]
        tidy.start()
        tidy.forceHoldingForTesting(true)
        let router = MenuBarTidyOverlayRouter(controller: tidy)
        #expect(router.shouldHandle(menuEntry()))

        let coordinator = DockCoordinator()
        coordinator.menuBarTidyRouter = router
        let normal = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.normal",
                appURL: URL(fileURLWithPath: "/Applications/Normal.app")
            ),
            displayName: "Normal",
            isRunning: true,
            isMenuBarOnly: false
        )
        #expect(!router.shouldHandle(normal))
        let result = await coordinator.perform(normal)
        #expect([DockActionResult.unavailable, .failed, .activated, .launched].contains(result))
    }

    @Test func nonHiddenGoesToExecutor() async {
        let coordinator = DockCoordinator()
        let entry = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.open",
                appURL: URL(fileURLWithPath: "/Applications/Open.app")
            ),
            displayName: "Open",
            isMenuBarOnly: true
        )
        let result = await coordinator.perform(entry)
        #expect([DockActionResult.unavailable, .failed, .activated, .launched, .menuBarNotDrawn].contains(result))
    }

    @Test func routesWhenOnlyUIChildHidden() {
        let (_, tidy, _, suite) = makeTidy(hidden: ["com.box.desktop.ui"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        tidy.familyMembersForTesting = [
            .init(bundleID: "com.box.desktop", displayName: "Box", bundlePath: "/Applications/Box.app", kind: .accessory),
            .init(
                bundleID: "com.box.desktop.ui", displayName: "Box UI",
                bundlePath: "/Applications/Box.app/Contents/Resources/Box UI.app", kind: .accessory,
                enclosingApp: EnclosingApp(
                    bundleID: "com.box.desktop", kind: .accessory,
                    bundlePath: "/Applications/Box.app", displayName: "Box"
                )
            ),
        ]
        tidy.forceHoldingForTesting(true)
        let router = MenuBarTidyOverlayRouter(controller: tidy)
        #expect(router.shouldHandle(menuEntry(id: "com.box.desktop", pid: 1450)))
    }

    @Test func zeroEvidenceRecoveryReachesDockOverlay() async {
        let (settings, tidy, _, suite) = makeTidy()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let candidates: [MenuBarAppCandidate] = [
            .init(bundleID: "com.box.desktop", kind: .accessory, bundlePath: "/Applications/Box.app", displayName: "Box"),
            .init(
                bundleID: "com.box.desktop.ui", kind: .accessory,
                bundlePath: "/Applications/Box.app/Contents/Resources/Box UI.app", displayName: "Box UI",
                enclosingApp: EnclosingApp(
                    bundleID: "com.box.desktop", kind: .accessory,
                    bundlePath: "/Applications/Box.app", displayName: "Box"
                )
            ),
            .init(
                bundleID: "com.box.desktop.helper", kind: .accessory,
                bundlePath: "/Library/Application Support/Box/Box/Autoupdater/Box Helper.app",
                displayName: "Box Helper"
            ),
            .init(
                bundleID: "com.google.drivefs", kind: .accessory,
                bundlePath: "/Applications/Google Drive.app", displayName: "Google Drive"
            ),
        ]
        tidy.runningCandidatesForTesting = candidates
        tidy.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])
        let coordinator = DockCoordinator(menuBarTidySettingsStore: settings)
        let records: [DockRunningAppRecord] = candidates.map {
            DockRunningAppRecord(
                bundleIdentifier: $0.bundleID,
                bundleURL: URL(fileURLWithPath: $0.bundlePath ?? "/Applications/X.app"),
                localizedName: $0.displayName,
                activationPolicy: .accessory,
                processIdentifier: 1
            )
        }
        _ = coordinator.catalog.reload(records: records)
        #expect(!coordinator.catalog.snapshot.menuBarOnly.contains { $0.identity.bundleIdentifier == "com.box.desktop" })
        #expect(!coordinator.catalog.snapshot.menuBarOnly.contains { $0.identity.bundleIdentifier == "com.google.drivefs" })

        _ = await tidy.refreshMenuBarIcons()
        _ = coordinator.catalog.reload(records: records)
        #expect(coordinator.catalog.snapshot.menuBarOnly.contains { $0.identity.bundleIdentifier == "com.box.desktop" })
        #expect(coordinator.catalog.snapshot.menuBarOnly.contains { $0.identity.bundleIdentifier == "com.google.drivefs" })
    }

    @Test func nonHiddenPressedIsActivatedWithoutMakeRoom() async {
        let (_, tidy, _, suite) = makeTidy()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let url = URL(fileURLWithPath: "/Applications/Menu.app")
        let ref = DockRunningAppRef(
            bundleIdentifier: "com.example.menu", appURL: url, processIdentifier: 11,
            activationPolicy: .accessory, isHidden: false, hasMinimizedWindows: false
        )
        let executor = DockActionExecutor(launcher: DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [ref] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in true }
        ))
        let coordinator = DockCoordinator(actionExecutor: executor)
        coordinator.menuBarTidyRouter = MenuBarTidyOverlayRouter(controller: tidy)
        let result = await coordinator.perform(menuEntry(pid: 11))
        #expect(result == .activated)
    }

    @Test func nonHiddenWindowShownIsActivated() async {
        let (_, tidy, _, suite) = makeTidy()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let url = URL(fileURLWithPath: "/Applications/Menu.app")
        let ref = DockRunningAppRef(
            bundleIdentifier: "com.example.menu", appURL: url, processIdentifier: 11,
            activationPolicy: .accessory, isHidden: false, hasMinimizedWindows: false
        )
        let executor = DockActionExecutor(launcher: DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [ref] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        ))
        let coordinator = DockCoordinator(actionExecutor: executor)
        coordinator.menuBarTidyRouter = MenuBarTidyOverlayRouter(controller: tidy)
        let result = await coordinator.perform(menuEntry(pid: 11))
        #expect(result == .activated)
    }

    @Test func nonHiddenNotPressedUsesMakeRoomAndReturnsItsResult() async {
        let backend = MenuBarTidyRecordingBackend()
        let (_, tidy, _, suite) = makeTidy(backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        tidy.runningBundleIDsForTesting = ["com.example.menu", "com.hermes.Chorus"]
        tidy.resolvedApplicationsCopyForTesting = true
        tidy.sameAppForTesting = true
        tidy.pressHandlerForTesting = { _, _ in .finished(.accessibility) }
        tidy.start()

        let url = URL(fileURLWithPath: "/Applications/Menu.app")
        let ref = DockRunningAppRef(
            bundleIdentifier: "com.example.menu", appURL: url, processIdentifier: 11,
            activationPolicy: .accessory, isHidden: false, hasMinimizedWindows: false
        )
        let executor = DockActionExecutor(launcher: DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [ref] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
        ))
        let coordinator = DockCoordinator(actionExecutor: executor)
        coordinator.menuBarTidyRouter = MenuBarTidyOverlayRouter(controller: tidy)
        let activated = await coordinator.perform(menuEntry(pid: 11))
        #expect(activated == .activated)

        tidy.pressHandlerForTesting = { _, _ in .notDrawn }
        tidy.fallbackOpenForTesting = { _, _ in false }
        let noRoom = await coordinator.perform(menuEntry(pid: 11))
        #expect(noRoom == .menuBarNoRoom)
    }

    @Test func nonHiddenAllFallbacksFailIsNotActivated() async {
        let backend = MenuBarTidyRecordingBackend()
        let (settings, tidy, _, suite) = makeTidy(backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyEnabled = false
        let url = URL(fileURLWithPath: "/Applications/Menu.app")
        let ref = DockRunningAppRef(
            bundleIdentifier: "com.example.menu", appURL: url, processIdentifier: 11,
            activationPolicy: .accessory, isHidden: false, hasMinimizedWindows: false
        )
        let executor = DockActionExecutor(launcher: DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [ref] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
        ))
        let coordinator = DockCoordinator(actionExecutor: executor)
        coordinator.menuBarTidyRouter = MenuBarTidyOverlayRouter(controller: tidy)
        let blocked = await coordinator.perform(menuEntry(pid: 11))
        #expect(blocked == .menuBarNotDrawn)
        #expect(blocked != DockActionResult.activated)

        settings.menuBarTidyEnabled = true
        tidy.runningBundleIDsForTesting = ["com.example.menu", "com.hermes.Chorus"]
        tidy.resolvedApplicationsCopyForTesting = true
        tidy.sameAppForTesting = true
        tidy.pressHandlerForTesting = { _, _ in .notDrawn }
        tidy.fallbackOpenForTesting = { _, _ in false }
        tidy.start()
        let noRoom = await coordinator.perform(menuEntry(pid: 11))
        #expect(noRoom == .menuBarNoRoom)
        #expect(noRoom != DockActionResult.activated)
    }

    @Test func temporarilyRevealedBlocksMakeRoom() async {
        let backend = MenuBarTidyRecordingBackend()
        let (_, tidy, _, suite) = makeTidy(hidden: ["com.example.x"], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        tidy.runningBundleIDsForTesting = ["com.example.x", "com.example.menu", "com.hermes.Chorus"]
        tidy.start()
        tidy.setTemporarilyRevealed(true)
        let allowCount = backend.allowlists.count

        let url = URL(fileURLWithPath: "/Applications/Menu.app")
        let ref = DockRunningAppRef(
            bundleIdentifier: "com.example.menu", appURL: url, processIdentifier: 11,
            activationPolicy: .accessory, isHidden: false, hasMinimizedWindows: false
        )
        let executor = DockActionExecutor(launcher: DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [ref] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
        ))
        let coordinator = DockCoordinator(actionExecutor: executor)
        let router = MenuBarTidyOverlayRouter(controller: tidy)
        coordinator.menuBarTidyRouter = router
        let result = await coordinator.perform(menuEntry(pid: 11))
        #expect(result == .menuBarNotDrawn)
        #expect(backend.allowlists.count == allowCount)
        #expect(tidy.isTemporarilyRevealed)
    }

    @Test func reloadCatalogDoesNotBlockOnRefresh() async {
        let (_, tidy, _, suite) = makeTidy()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        tidy.backgroundRefreshMinIntervalForTesting = .zero
        let gate = AsyncStream.makeStream(of: Bool.self)
        var continuation: CheckedContinuation<MenuBarScanTestDouble?, Never>?
        tidy.menuBarScanHandlerForTesting = {
            await withCheckedContinuation { cont in
                continuation = cont
                gate.continuation.yield(true)
            }
        }
        let coordinator = DockCoordinator()
        coordinator.menuBarTidyRouter = MenuBarTidyOverlayRouter(controller: tidy)
        coordinator.reloadCatalog()
        var iterator = gate.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(tidy.backgroundRefreshStartCountForTesting == 1)
        #expect(tidy.backgroundRefreshCompletedCountForTesting == 0)
        continuation?.resume(returning: MenuBarScanTestDouble(found: [], folded: []))
        let deadline = ContinuousClock.now + .seconds(2)
        while tidy.backgroundRefreshCompletedCountForTesting < 1,
              ContinuousClock.now < deadline
        {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(tidy.backgroundRefreshCompletedCountForTesting == 1)
        gate.continuation.finish()
    }
}
