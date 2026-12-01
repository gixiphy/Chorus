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
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                openCount += 1
                return NSRunningApplication.current
            },
            reopenRunning: { reopenURL in
                #expect(reopenURL.standardizedFileURL == fakeURL)
                reopenCount += 1
                return NSRunningApplication.current
            },
            runningApplications: { [sentinel] },
            unhide: { _ in },
            restoreMinimized: { _ in },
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
        let regular = fakeRef(activationPolicy: .regular)
        let regularLauncher = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in
                reopenCount += 1
                return NSRunningApplication.current
            },
            runningApplications: { [regular] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in
                activateCount += 1
                return true
            },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        )
        _ = await DockActionExecutor(launcher: regularLauncher).perform(fakeEntry())
        #expect(reopenCount == 0)
        #expect(activateCount == 1)
    }

    @Test("axExtrasFallbackOnlyWhenNoWindow")
    func axExtrasFallbackOnlyWhenNoWindow() async {
        let sentinel = fakeRef(activationPolicy: .accessory)
        var pressCount = 0
        let withWindow = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [sentinel] },
            unhide: { _ in },
            restoreMinimized: { _ in },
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

        let withoutWindow = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [sentinel] },
            unhide: { _ in },
            restoreMinimized: { _ in },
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

    /// Old path discarded activate's Bool and always returned `.activated` — that
    /// closed the overlay with no OSD while the target stayed in the background.
    @Test("regularRunningActivateFailureReportsFailed")
    func regularRunningActivateFailureReportsFailed() async {
        var openCount = 0
        var reopenCount = 0
        var activateCount = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                openCount += 1
                return NSRunningApplication.current
            },
            reopenRunning: { _ in
                reopenCount += 1
                return NSRunningApplication.current
            },
            runningApplications: { [fakeRef()] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in
                activateCount += 1
                return false
            },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .failed)
        #expect(activateCount == 1)
        #expect(openCount == 0)
        #expect(reopenCount == 0)
    }

    @Test("regularRunningActivateSuccessReportsActivated")
    func regularRunningActivateSuccessReportsActivated() async {
        var reopenCount = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in NSRunningApplication.current },
            reopenRunning: { _ in
                reopenCount += 1
                return NSRunningApplication.current
            },
            runningApplications: { [fakeRef()] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(reopenCount == 0)
    }

    @Test("coldStartOpenSuccessReturnsLaunchedWithoutFollowUpActivate")
    func coldStartOpenSuccessReturnsLaunchedWithoutFollowUpActivate() async {
        var opened: [URL] = []
        var activateCount = 0
        let target = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                opened.append(url)
                return NSRunningApplication.current
            },
            reopenRunning: { _ in NSRunningApplication.current },
            runningApplications: { [] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in
                activateCount += 1
                return false
            },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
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
        #expect(activateCount == 0)
    }

    @Test("hiddenRunningAppUnhidesThenActivates")
    func hiddenRunningAppUnhidesThenActivates() async {
        var order: [String] = []
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                Issue.record("hidden running app must not cold-open")
                return NSRunningApplication.current
            },
            reopenRunning: { _ in
                Issue.record("hidden regular app must not reopen")
                return NSRunningApplication.current
            },
            runningApplications: { [fakeRef(isHidden: true)] },
            unhide: { _ in order.append("unhide") },
            restoreMinimized: { _ in order.append("restore") },
            activate: { _ in
                order.append("activate")
                return true
            },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(order == ["unhide", "activate"])
    }

    @Test("minimizedRunningAppRestoresThenActivates")
    func minimizedRunningAppRestoresThenActivates() async {
        var order: [String] = []
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                Issue.record("minimized running app must not cold-open")
                return NSRunningApplication.current
            },
            reopenRunning: { _ in
                Issue.record("minimized regular app must not reopen")
                return NSRunningApplication.current
            },
            runningApplications: { [fakeRef(hasMinimizedWindows: true)] },
            unhide: { _ in order.append("unhide") },
            restoreMinimized: { _ in order.append("restore") },
            activate: { _ in
                order.append("activate")
                return true
            },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(order == ["restore", "activate"])
    }

    @Test("windowlessRunningAppStillActivates")
    func windowlessRunningAppStillActivates() async {
        var order: [String] = []
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                Issue.record("windowless running app must not cold-open")
                return NSRunningApplication.current
            },
            reopenRunning: { _ in
                Issue.record("windowless regular app must not reopen")
                return NSRunningApplication.current
            },
            runningApplications: { [fakeRef(isHidden: false, hasMinimizedWindows: false)] },
            unhide: { _ in order.append("unhide") },
            restoreMinimized: { _ in order.append("restore") },
            activate: { _ in
                order.append("activate")
                return true
            },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(order == ["activate"])
    }

    /// Listing must not AX-probe every running app; only the matched target is queried.
    @Test("matchingTargetDoesNotProbeMinimizedOnNonTargets")
    func matchingTargetDoesNotProbeMinimizedOnNonTargets() async {
        var probedPIDs: [pid_t] = []
        let distractor = DockRunningAppRef(
            bundleIdentifier: "com.chorus.distractor",
            appURL: URL(fileURLWithPath: "/Applications/Distractor.app"),
            processIdentifier: 1111,
            activationPolicy: .regular,
            isHidden: false,
            hasMinimizedWindows: true
        )
        let target = fakeRef(pid: 4242)
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                Issue.record("matched running app must not cold-open")
                return NSRunningApplication.current
            },
            reopenRunning: { _ in
                Issue.record("matched regular app must not reopen")
                return NSRunningApplication.current
            },
            runningApplications: { [distractor, target] },
            unhide: { _ in },
            restoreMinimized: { _ in },
            activate: { _ in true },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in false },
            hasMinimizedWindows: { ref in
                probedPIDs.append(ref.processIdentifier)
                return ref.hasMinimizedWindows
            }
        )
        let result = await DockActionExecutor(launcher: launcher).perform(fakeEntry())
        #expect(result == .activated)
        #expect(probedPIDs == [4242])
    }

    @Test("dockFrontingPolicyOrdersHiddenAndMinimizedBeforeActivate")
    func dockFrontingPolicyOrdersHiddenAndMinimizedBeforeActivate() {
        var order: [String] = []
        let ok = DockFronting.bringToFront(
            isHidden: true,
            hasMinimizedWindows: true,
            unhide: { order.append("unhide") },
            restoreMinimized: { order.append("restore") },
            activate: {
                order.append("activate")
                return true
            }
        )
        #expect(ok)
        #expect(order == ["unhide", "restore", "activate"])
    }
}
