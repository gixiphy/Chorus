import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockActionExecutor")
@MainActor
struct DockActionExecutorTests {
    private let fakeURL = URL(fileURLWithPath: "/Applications/FakeDockTarget.app")
    private let fakeBundleID = "com.chorus.fake-dock-target"

    private func fakeRef(
        isHidden: Bool = false,
        hasMinimizedWindows: Bool = false,
        activationPolicy: NSApplication.ActivationPolicy = .regular,
        pid: pid_t = 4242
    ) -> DockRunningAppRef {
        DockRunningAppRef(
            bundleIdentifier: fakeBundleID,
            appURL: fakeURL,
            processIdentifier: pid,
            activationPolicy: activationPolicy,
            isHidden: isHidden,
            hasMinimizedWindows: hasMinimizedWindows
        )
    }

    private func fakeEntry(isMenuBarOnly: Bool = false) -> DockAppEntry {
        DockAppEntry(
            identity: DockAppIdentity(bundleIdentifier: fakeBundleID, appURL: fakeURL),
            displayName: "FakeDockTarget",
            isRunning: true,
            isMenuBarOnly: isMenuBarOnly
        )
    }

    /// Helper: full launcher with frontmost control. Fake activate alone cannot force success.
    private func makeLauncher(
        running: [DockRunningAppRef] = [],
        open: ((URL) async throws -> NSRunningApplication)? = nil,
        reopen: ((URL) async throws -> NSRunningApplication)? = nil,
        unhide: @escaping (DockRunningAppRef) -> Void = { _ in },
        restoreMinimized: @escaping (DockRunningAppRef) -> Void = { _ in },
        activate: @escaping (DockRunningAppRef) -> Bool = { _ in true },
        hasMinimizedWindows: ((DockRunningAppRef) -> Bool)? = nil,
        isChorusActive: @escaping () -> Bool = { false },
        yieldAndActivate: @escaping (DockRunningAppRef) -> Bool = { _ in false },
        frontmostPID: @escaping () -> pid_t? = { nil },
        awaitFrontmost: ((pid_t) async -> Bool)? = nil,
        awaitFinishedLaunching: ((pid_t) async -> Bool)? = nil,
        awaitFrontmostCold: ((pid_t) async -> Bool)? = nil,
        axSetFrontmost: @escaping (pid_t) -> Bool = { _ in false },
        hasOnScreenWindow: @escaping (pid_t) -> Bool = { _ in true },
        pressExtrasMenuBar: @escaping (pid_t) -> Bool = { _ in false },
        launchedPolicy: @escaping (NSRunningApplication) -> NSApplication.ActivationPolicy? = { _ in .regular }
    ) -> DockWorkspaceLaunching {
        let resolvedAwait: (pid_t) async -> Bool
        if let awaitFrontmost {
            resolvedAwait = awaitFrontmost
        } else {
            resolvedAwait = { pid in frontmostPID() == pid }
        }
        let resolvedFinished: (pid_t) async -> Bool = awaitFinishedLaunching ?? { _ in true }
        let resolvedCold: (pid_t) async -> Bool
        if let awaitFrontmostCold {
            resolvedCold = awaitFrontmostCold
        } else {
            resolvedCold = resolvedAwait
        }
        return DockWorkspaceLaunching(
            openApplication: open ?? { _ in NSRunningApplication.current },
            reopenRunning: reopen ?? { _ in NSRunningApplication.current },
            runningApplications: { running },
            unhide: unhide,
            restoreMinimized: restoreMinimized,
            activate: activate,
            hasOnScreenWindow: hasOnScreenWindow,
            pressExtrasMenuBar: pressExtrasMenuBar,
            hasMinimizedWindows: hasMinimizedWindows ?? { $0.hasMinimizedWindows },
            isChorusActive: isChorusActive,
            yieldAndActivate: yieldAndActivate,
            frontmostPID: frontmostPID,
            awaitFrontmost: resolvedAwait,
            awaitFinishedLaunching: resolvedFinished,
            awaitFrontmostCold: resolvedCold,
            axSetFrontmost: axSetFrontmost,
            launchedPolicy: launchedPolicy
        )
    }

    @Test("unavailableShortCircuits")
    func unavailableShortCircuits() async {
        var openedURLs: [URL] = []
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                openedURLs.append(url)
                throw NSError(domain: "test", code: 1)
            },
            runningApplications: { [] },
            activate: { _ in }
        )
        let executor = DockActionExecutor(launcher: launcher)
        let identity = DockAppIdentity(
            bundleIdentifier: "com.apple.Safari",
            appURL: URL(fileURLWithPath: "/Applications/Safari.app")
        )
        let result = await executor.perform(identity, availability: .unavailable)
        #expect(result == .unavailable)
        #expect(openedURLs.isEmpty)
    }

    @Test("failedOpenReportsFailed")
    func failedOpenReportsFailed() async {
        var openedURLs: [URL] = []
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                openedURLs.append(url)
                throw NSError(domain: "test", code: 2)
            },
            runningApplications: { [] },
            activate: { _ in }
        )
        let executor = DockActionExecutor(launcher: launcher)
        let identity = DockAppIdentity(
            bundleIdentifier: "com.apple.Safari",
            appURL: URL(fileURLWithPath: "/Applications/Safari.app")
        )
        let result = await executor.perform(identity, availability: .available)
        #expect(result == .failed)
        #expect(openedURLs.count == 1)
    }

    @Test("executorReopensMenuBarOnly")
    func executorReopensMenuBarOnly() async throws {
        let sentinel = fakeRef(activationPolicy: .accessory)
        var reopenCount = 0
        var activateCount = 0
        var pressCount = 0
        var openCount = 0
        let launcher = makeLauncher(
            running: [sentinel],
            open: { _ in
                openCount += 1
                return NSRunningApplication.current
            },
            reopen: { reopenURL in
                #expect(reopenURL.standardizedFileURL == fakeURL)
                reopenCount += 1
                return NSRunningApplication.current
            },
            activate: { _ in
                activateCount += 1
                return true
            },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        let executor = DockActionExecutor(launcher: launcher)
        let result = await executor.perform(fakeEntry(isMenuBarOnly: true))
        #expect(result == .activated)
        #expect(reopenCount == 1)
        #expect(activateCount == 1)
        #expect(pressCount == 1)
        #expect(openCount == 0)

        reopenCount = 0
        activateCount = 0
        var regularFrontmost: pid_t?
        let regularLauncher = makeLauncher(
            running: [fakeRef(activationPolicy: .regular)],
            reopen: { _ in
                reopenCount += 1
                regularFrontmost = 4242
                return NSRunningApplication.current
            },
            activate: { _ in
                activateCount += 1
                return true
            },
            frontmostPID: { regularFrontmost },
            awaitFrontmost: { pid in regularFrontmost == pid }
        )
        _ = await DockActionExecutor(launcher: regularLauncher).perform(fakeEntry())
        #expect(reopenCount == 1)
        #expect(activateCount == 0)
    }

    @Test("axExtrasFallbackOnlyWhenNoWindow")
    func axExtrasFallbackOnlyWhenNoWindow() async {
        let sentinel = fakeRef(activationPolicy: .accessory)
        var pressCount = 0
        let withWindow = makeLauncher(
            running: [sentinel],
            activate: { _ in true },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        let entry = fakeEntry(isMenuBarOnly: true)
        _ = await DockActionExecutor(launcher: withWindow).perform(entry)
        #expect(pressCount == 0)

        let withoutWindow = makeLauncher(
            running: [sentinel],
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        _ = await DockActionExecutor(launcher: withoutWindow).perform(entry)
        #expect(pressCount == 1)
    }

    /// Fake activate returning true must not report .activated when frontmost never matches.
    @Test("regularRunningFakeActivateWithoutFrontmostReportsFailed")
    func regularRunningFakeActivateWithoutFrontmostReportsFailed() async {
        var reopenCount = 0
        var activateCount = 0
        var axCount = 0
        let launcher = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in
                reopenCount += 1
                return NSRunningApplication.current
            },
            activate: { _ in
                activateCount += 1
                return true
            },
            frontmostPID: { 9999 },
            awaitFrontmost: { _ in false },
            axSetFrontmost: { _ in
                axCount += 1
                return true
            }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .failed)
        #expect(reopenCount == 1)
        #expect(activateCount == 0)
        #expect(axCount == 1)
    }

    @Test("regularRunningFrontmostAfterReopenReportsActivated")
    func regularRunningFrontmostAfterReopenReportsActivated() async {
        var reopenCount = 0
        var axCount = 0
        var frontmost: pid_t?
        let launcher = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in
                reopenCount += 1
                frontmost = 4242
                return NSRunningApplication.current
            },
            activate: { _ in
                Issue.record("bare activate must not run when Chorus is inactive")
                return true
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid },
            axSetFrontmost: { _ in
                axCount += 1
                return false
            }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(reopenCount == 1)
        #expect(axCount == 0)
    }

    @Test("regularRunningYieldsOnlyWhenChorusActive")
    func regularRunningYieldsOnlyWhenChorusActive() async {
        var yieldCount = 0
        var frontmost: pid_t?
        let inactive = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in
                frontmost = 4242
                return NSRunningApplication.current
            },
            isChorusActive: { false },
            yieldAndActivate: { _ in
                yieldCount += 1
                return true
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid }
        )
        _ = await DockActionExecutor(launcher: inactive).perform(fakeEntry())
        #expect(yieldCount == 0)

        frontmost = nil
        yieldCount = 0
        let active = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in NSRunningApplication.current },
            isChorusActive: { true },
            yieldAndActivate: { _ in
                yieldCount += 1
                frontmost = 4242
                return true
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid }
        )
        let result = await DockActionExecutor(launcher: active).perform(fakeEntry())
        #expect(result == .activated)
        #expect(yieldCount == 1)
    }

    @Test("regularRunningUsesAXFrontmostWhenReopenLeavesBackground")
    func regularRunningUsesAXFrontmostWhenReopenLeavesBackground() async {
        var axCount = 0
        var frontmost: pid_t?
        let launcher = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in NSRunningApplication.current },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid },
            axSetFrontmost: { pid in
                axCount += 1
                frontmost = pid
                return true
            }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(axCount == 1)
    }

    @Test("coldStartOpenWithoutFrontmostReportsFailed")
    func coldStartOpenWithoutFrontmostReportsFailed() async {
        var opened: [URL] = []
        var axCount = 0
        let target = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        let launcher = makeLauncher(
            open: { url in
                opened.append(url)
                return NSRunningApplication.current
            },
            awaitFrontmost: { _ in
                Issue.record("cold start must use awaitFrontmostCold, not short awaitFrontmost")
                return false
            },
            awaitFinishedLaunching: { _ in true },
            awaitFrontmostCold: { _ in false },
            axSetFrontmost: { _ in
                axCount += 1
                return false
            }
        )
        let identity = DockAppIdentity(
            bundleIdentifier: "com.apple.systempreferences",
            appURL: target
        )
        let result = await DockActionExecutor(launcher: launcher).perform(
            identity,
            availability: .available
        )
        #expect(result == .failed)
        #expect(opened == [target.standardizedFileURL])
        #expect(axCount == 1)
    }

    /// Apps launcher exits immediately after a successful open (policy nil, unfinished launch).
    @Test("coldStartAppsLauncherWithoutFrontmostReportsLaunched")
    func coldStartAppsLauncherWithoutFrontmostReportsLaunched() async {
        var opened: [URL] = []
        var axCount = 0
        var coldCount = 0
        var finishedCount = 0
        let target = URL(fileURLWithPath: "/System/Applications/Apps.app")
        let launcher = makeLauncher(
            open: { url in
                opened.append(url)
                return NSRunningApplication.current
            },
            awaitFrontmost: { _ in
                Issue.record("cold start must use awaitFrontmostCold, not short awaitFrontmost")
                return false
            },
            awaitFinishedLaunching: { _ in
                finishedCount += 1
                return false
            },
            awaitFrontmostCold: { _ in
                coldCount += 1
                return false
            },
            axSetFrontmost: { _ in
                axCount += 1
                return false
            },
            launchedPolicy: { _ in nil }
        )
        let identity = DockAppIdentity(
            bundleIdentifier: "com.apple.apps.launcher",
            appURL: target
        )
        let result = await DockActionExecutor(launcher: launcher).perform(
            identity,
            availability: .available
        )
        #expect(result == .launched)
        #expect(opened == [target.standardizedFileURL])
        #expect(finishedCount == 0)
        #expect(coldCount == 0)
        #expect(axCount == 0)
    }

    @Test("coldStartLaunchedPolicyDecidesFrontmostCheck")
    func coldStartLaunchedPolicyDecidesFrontmostCheck() async {
        let target = URL(fileURLWithPath: "/Applications/FakeAccessory.app")

        func run(
            bundle: String,
            policy: NSApplication.ActivationPolicy?,
            finished: Bool
        ) async -> (DockActionResult, Int, Int) {
            var axCount = 0
            var coldCount = 0
            let launcher = makeLauncher(
                open: { _ in NSRunningApplication.current },
                frontmostPID: { 9999 },
                awaitFinishedLaunching: { _ in finished },
                awaitFrontmostCold: { _ in
                    coldCount += 1
                    return false
                },
                axSetFrontmost: { _ in
                    axCount += 1
                    return false
                },
                launchedPolicy: { _ in policy }
            )
            let identity = DockAppIdentity(bundleIdentifier: bundle, appURL: target)
            let result = await DockActionExecutor(launcher: launcher).perform(
                identity,
                availability: .available
            )
            return (result, coldCount, axCount)
        }

        let accessory = await run(bundle: fakeBundleID, policy: .accessory, finished: true)
        #expect(accessory.0 == .launched)
        #expect(accessory.1 == 0)
        #expect(accessory.2 == 0)

        let accessoryUnfinished = await run(bundle: fakeBundleID, policy: .accessory, finished: false)
        #expect(accessoryUnfinished.0 == .launched)
        #expect(accessoryUnfinished.1 == 0)
        #expect(accessoryUnfinished.2 == 0)

        let regular = await run(bundle: fakeBundleID, policy: .regular, finished: true)
        #expect(regular.0 == .failed)
        // confirmFrontmost polls once, tries AX, then polls again.
        #expect(regular.1 == 2)
        #expect(regular.2 == 1)

        let terminatedLauncher = await run(
            bundle: "com.apple.apps.launcher",
            policy: nil,
            finished: false
        )
        #expect(terminatedLauncher.0 == .launched)
        #expect(terminatedLauncher.1 == 0)
        #expect(terminatedLauncher.2 == 0)

        let otherTerminated = await run(
            bundle: fakeBundleID,
            policy: nil,
            finished: true
        )
        #expect(otherTerminated.0 == .failed)
        #expect(otherTerminated.1 == 2)
        #expect(otherTerminated.2 == 1)
    }

    @Test("coldStartOpenBecomesFrontmostReportsLaunched")
    func coldStartOpenBecomesFrontmostReportsLaunched() async {
        var opened: [URL] = []
        var axCount = 0
        var frontmost: pid_t?
        let target = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        let launcher = makeLauncher(
            open: { url in
                opened.append(url)
                frontmost = NSRunningApplication.current.processIdentifier
                return NSRunningApplication.current
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { _ in
                Issue.record("cold start must use awaitFrontmostCold, not short awaitFrontmost")
                return false
            },
            awaitFinishedLaunching: { _ in true },
            awaitFrontmostCold: { pid in frontmost == pid },
            axSetFrontmost: { _ in
                axCount += 1
                return false
            }
        )
        let identity = DockAppIdentity(
            bundleIdentifier: "com.apple.systempreferences",
            appURL: target
        )
        let result = await DockActionExecutor(launcher: launcher).perform(
            identity,
            availability: .available
        )
        #expect(result == .launched)
        #expect(opened == [target.standardizedFileURL])
        #expect(axCount == 0)
    }

    /// M1: cold start waits for finished launching, then the long frontmost poll; AX only after.
    @Test("coldStartWaitsForFinishedLaunchingBeforeLongFrontmostPoll")
    func coldStartWaitsForFinishedLaunchingBeforeLongFrontmostPoll() async {
        var order: [String] = []
        var frontmost: pid_t?
        let target = URL(fileURLWithPath: "/Applications/SlowCold.app")
        let launcher = makeLauncher(
            open: { _ in
                order.append("open")
                return NSRunningApplication.current
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { _ in
                order.append("short")
                return false
            },
            awaitFinishedLaunching: { _ in
                order.append("finished")
                return true
            },
            awaitFrontmostCold: { pid in
                order.append("cold")
                frontmost = pid
                return true
            },
            axSetFrontmost: { _ in
                order.append("ax")
                return false
            }
        )
        let identity = DockAppIdentity(
            bundleIdentifier: "com.chorus.slow-cold",
            appURL: target
        )
        let result = await DockActionExecutor(launcher: launcher).perform(
            identity,
            availability: .available
        )
        #expect(result == .launched)
        #expect(order == ["open", "finished", "cold"])
    }

    /// M1: unfinished launch still gets one frontmost check; no AX; no fake success.
    @Test("coldStartUnfinishedLaunchSingleFrontmostCheckWithoutAX")
    func coldStartUnfinishedLaunchSingleFrontmostCheckWithoutAX() async {
        var axCount = 0
        var coldCount = 0
        var shortCount = 0
        let target = URL(fileURLWithPath: "/Applications/NeverFinishes.app")
        let notFront = makeLauncher(
            open: { _ in NSRunningApplication.current },
            frontmostPID: { 9999 },
            awaitFrontmost: { _ in
                shortCount += 1
                return false
            },
            awaitFinishedLaunching: { _ in false },
            awaitFrontmostCold: { _ in
                coldCount += 1
                return false
            },
            axSetFrontmost: { _ in
                axCount += 1
                return false
            }
        )
        let identity = DockAppIdentity(
            bundleIdentifier: "com.chorus.never-finishes",
            appURL: target
        )
        let failed = await DockActionExecutor(launcher: notFront).perform(
            identity,
            availability: .available
        )
        #expect(failed == .failed)
        #expect(axCount == 0)
        #expect(coldCount == 0)
        #expect(shortCount == 0)

        let pid = NSRunningApplication.current.processIdentifier
        let alreadyFront = makeLauncher(
            open: { _ in NSRunningApplication.current },
            frontmostPID: { pid },
            awaitFinishedLaunching: { _ in false },
            awaitFrontmostCold: { _ in
                coldCount += 1
                return true
            },
            axSetFrontmost: { _ in
                axCount += 1
                return false
            }
        )
        let launched = await DockActionExecutor(launcher: alreadyFront).perform(
            identity,
            availability: .available
        )
        #expect(launched == .launched)
        #expect(axCount == 0)
        #expect(coldCount == 0)
    }

    /// M1: running path keeps the short frontmost seam; never the cold-start long wait.
    @Test("runningPathUsesShortFrontmostNotColdWait")
    func runningPathUsesShortFrontmostNotColdWait() async {
        var shortCount = 0
        var coldCount = 0
        var finishedCount = 0
        var frontmost: pid_t?
        let launcher = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in NSRunningApplication.current },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in
                shortCount += 1
                frontmost = pid
                return true
            },
            awaitFinishedLaunching: { _ in
                finishedCount += 1
                return true
            },
            awaitFrontmostCold: { _ in
                coldCount += 1
                return false
            }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(shortCount == 1)
        #expect(coldCount == 0)
        #expect(finishedCount == 0)
    }

    @Test("hiddenSnapshotStillUnhidesThenReopens")
    func hiddenSnapshotStillUnhidesThenReopens() async {
        var order: [String] = []
        var frontmost: pid_t?
        let launcher = makeLauncher(
            running: [fakeRef(isHidden: false)],
            open: { _ in
                Issue.record("hidden running app must not cold-open")
                return NSRunningApplication.current
            },
            reopen: { _ in
                order.append("reopen")
                frontmost = 4242
                return NSRunningApplication.current
            },
            unhide: { _ in order.append("unhide") },
            restoreMinimized: { _ in order.append("restore") },
            activate: { _ in
                order.append("activate")
                return true
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(order == ["unhide", "reopen"])
    }

    @Test("minimizedRunningAppUnhidesRestoresThenReopens")
    func minimizedRunningAppUnhidesRestoresThenReopens() async {
        var order: [String] = []
        var frontmost: pid_t?
        let launcher = makeLauncher(
            running: [fakeRef(hasMinimizedWindows: true)],
            open: { _ in
                Issue.record("minimized running app must not cold-open")
                return NSRunningApplication.current
            },
            reopen: { _ in
                order.append("reopen")
                frontmost = 4242
                return NSRunningApplication.current
            },
            unhide: { _ in order.append("unhide") },
            restoreMinimized: { _ in order.append("restore") },
            activate: { _ in
                order.append("activate")
                return true
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(order == ["unhide", "restore", "reopen"])
    }

    @Test("windowlessRunningAppUnhidesThenReopens")
    func windowlessRunningAppUnhidesThenReopens() async {
        var order: [String] = []
        var frontmost: pid_t?
        let launcher = makeLauncher(
            running: [fakeRef(isHidden: false, hasMinimizedWindows: false)],
            open: { _ in
                Issue.record("windowless running app must not cold-open")
                return NSRunningApplication.current
            },
            reopen: { _ in
                order.append("reopen")
                frontmost = 4242
                return NSRunningApplication.current
            },
            unhide: { _ in order.append("unhide") },
            restoreMinimized: { _ in order.append("restore") },
            activate: { _ in
                order.append("activate")
                return true
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(order == ["unhide", "reopen"])
    }

    /// Listing must not AX-probe every running app; only the matched target is queried.
    @Test("matchingTargetDoesNotProbeMinimizedOnNonTargets")
    func matchingTargetDoesNotProbeMinimizedOnNonTargets() async {
        var probedPIDs: [pid_t] = []
        var frontmost: pid_t?
        let distractor = DockRunningAppRef(
            bundleIdentifier: "com.chorus.distractor",
            appURL: URL(fileURLWithPath: "/Applications/Distractor.app"),
            processIdentifier: 1111,
            activationPolicy: .regular,
            isHidden: false,
            hasMinimizedWindows: true
        )
        let target = fakeRef(pid: 4242)
        let launcher = makeLauncher(
            running: [distractor, target],
            open: { _ in
                Issue.record("matched running app must not cold-open")
                return NSRunningApplication.current
            },
            reopen: { _ in
                frontmost = 4242
                return NSRunningApplication.current
            },
            hasMinimizedWindows: { ref in
                probedPIDs.append(ref.processIdentifier)
                return ref.hasMinimizedWindows
            },
            frontmostPID: { frontmost },
            awaitFrontmost: { pid in frontmost == pid }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(probedPIDs == [4242])
    }

    @Test("alreadyFrontmostSkipsReopen")
    func alreadyFrontmostSkipsReopen() async {
        var reopenCount = 0
        let launcher = makeLauncher(
            running: [fakeRef()],
            reopen: { _ in
                reopenCount += 1
                return NSRunningApplication.current
            },
            frontmostPID: { 4242 },
            awaitFrontmost: { pid in pid == 4242 }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(reopenCount == 0)
    }

    @Test("dockFrontingPolicyAlwaysUnhidesBeforeRestoreAndActivate")
    func dockFrontingPolicyAlwaysUnhidesBeforeRestoreAndActivate() {
        var order: [String] = []
        let ok = DockFronting.bringToFront(
            unhide: { order.append("unhide") },
            hasMinimizedWindows: {
                order.append("probe")
                return true
            },
            restoreMinimized: { order.append("restore") },
            activate: {
                order.append("activate")
                return true
            }
        )
        #expect(ok)
        #expect(order == ["unhide", "probe", "restore", "activate"])
    }

    @Test("dockFrontingAlwaysUnhidesEvenWhenSnapshotSaysVisible")
    func dockFrontingAlwaysUnhidesEvenWhenSnapshotSaysVisible() {
        var unhideCount = 0
        let ok = DockFronting.bringToFront(
            unhide: { unhideCount += 1 },
            hasMinimizedWindows: { false },
            restoreMinimized: { Issue.record("must not restore") },
            activate: { true }
        )
        #expect(ok)
        #expect(unhideCount == 1)
    }

    @Test func menuBarOnlyPressesFamilyOwnerPID() async {
        let root = fakeRef(activationPolicy: .accessory, pid: 1450)
        let child = DockRunningAppRef(
            bundleIdentifier: "com.chorus.fake-dock-target.ui",
            appURL: URL(fileURLWithPath: "/Applications/FakeDockTarget.app/Contents/Resources/UI.app"),
            processIdentifier: 1913,
            activationPolicy: .accessory,
            isHidden: false,
            hasMinimizedWindows: false
        )
        var pressed: [pid_t] = []
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [root, child] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { pid in
                pressed.append(pid)
                return pid == 1913
            },
            familyPIDs: { _ in [1450, 1913] }
        )
        let outcome = await DockActionExecutor(launcher: launcher).performMenuBarOnly(
            fakeEntry(isMenuBarOnly: true)
        )
        #expect(outcome == .pressed)
        #expect(pressed.contains(1913))
    }

    @Test func menuBarOnlyNotPressedWhenNoFamilyItem() async {
        let root = fakeRef(activationPolicy: .accessory, pid: 1450)
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [root] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false },
            familyPIDs: { [$0.processIdentifier] }
        )
        let outcome = await DockActionExecutor(launcher: launcher).performMenuBarOnly(
            fakeEntry(isMenuBarOnly: true)
        )
        #expect(outcome == .notPressed)
    }

    @Test func menuBarOnlyWindowShownSkipsPress() async {
        let root = fakeRef(activationPolicy: .accessory, pid: 1450)
        var pressed = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [root] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in
                pressed += 1
                return true
            }
        )
        let outcome = await DockActionExecutor(launcher: launcher).performMenuBarOnly(
            fakeEntry(isMenuBarOnly: true)
        )
        #expect(outcome == .shownWindow)
        #expect(pressed == 0)
    }

    @Test func performMenuBarOnlyNilForNotRunning() async {
        let launcher = makeLauncher(running: [])
        let outcome = await DockActionExecutor(launcher: launcher).performMenuBarOnly(
            fakeEntry(isMenuBarOnly: true)
        )
        #expect(outcome == nil)
    }
}
