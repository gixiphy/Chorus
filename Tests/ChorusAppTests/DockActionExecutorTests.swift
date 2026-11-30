import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockActionExecutor")
@MainActor
struct DockActionExecutorTests {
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
        // Stub launcher + host-process identity — never launches a real user app,
        // and never early-returns when this machine has no accessory.
        let sentinel = NSRunningApplication.current
        let bundleID = try #require(sentinel.bundleIdentifier)
        let url = try #require(sentinel.bundleURL).standardizedFileURL
        let fixtureIdentity = DockAppIdentity(bundleIdentifier: bundleID, appURL: url)

        var reopenCount = 0
        var activateCount = 0
        var pressCount = 0
        var openCount = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                openCount += 1
                return sentinel
            },
            reopenRunning: { reopenURL in
                #expect(reopenURL.standardizedFileURL == url)
                reopenCount += 1
                return sentinel
            },
            runningApplications: { [sentinel] },
            activate: { _ in activateCount += 1 },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        let executor = DockActionExecutor(launcher: launcher)
        let entry = DockAppEntry(
            identity: fixtureIdentity,
            displayName: "MenuBarFixture",
            isRunning: true,
            isMenuBarOnly: true
        )
        let result = await executor.perform(entry)
        #expect(result == .activated)
        #expect(reopenCount == 1)
        #expect(activateCount == 1)
        #expect(pressCount == 1)
        #expect(openCount == 0)

        // Non-menuBarOnly + .regular must not reopen.
        if sentinel.activationPolicy == .regular {
            reopenCount = 0
            activateCount = 0
            let regular = DockAppEntry(
                identity: fixtureIdentity,
                displayName: "Regular",
                isRunning: true,
                isMenuBarOnly: false
            )
            _ = await executor.perform(regular)
            #expect(reopenCount == 0)
            #expect(activateCount == 1)
        }
    }

    @Test("axExtrasFallbackOnlyWhenNoWindow")
    func axExtrasFallbackOnlyWhenNoWindow() async throws {
        let sentinel = NSRunningApplication.current
        let bundleID = try #require(sentinel.bundleIdentifier)
        let url = try #require(sentinel.bundleURL).standardizedFileURL
        let fixtureIdentity = DockAppIdentity(bundleIdentifier: bundleID, appURL: url)

        var pressCount = 0
        let withWindow = DockWorkspaceLaunching(
            openApplication: { _ in sentinel },
            reopenRunning: { _ in sentinel },
            runningApplications: { [sentinel] },
            activate: { _ in },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        let entry = DockAppEntry(
            identity: fixtureIdentity,
            displayName: "Menu",
            isRunning: true,
            isMenuBarOnly: true
        )
        _ = await DockActionExecutor(launcher: withWindow).perform(entry)
        #expect(pressCount == 0)

        let withoutWindow = DockWorkspaceLaunching(
            openApplication: { _ in sentinel },
            reopenRunning: { _ in sentinel },
            runningApplications: { [sentinel] },
            activate: { _ in },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        _ = await DockActionExecutor(launcher: withoutWindow).perform(entry)
        #expect(pressCount == 1)
    }

    /// Host is LSUIElement (`.accessory`); pick a real `.regular` running app
    /// for identity only — activate/open stay fakes, never front a user app.
    private func requireRegularRunningFixture() throws -> NSRunningApplication {
        let finder = NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular
                && $0.bundleIdentifier == "com.apple.finder"
                && $0.bundleURL != nil
        }
        let anyRegular = NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular
                && $0.bundleIdentifier != nil
                && $0.bundleURL != nil
        }
        return try #require(finder ?? anyRegular)
    }

    /// Old path discarded activate's Bool and always returned `.activated` — that
    /// closed the overlay with no OSD while the target stayed in the background.
    @Test("regularRunningActivateFailureReportsFailed")
    func regularRunningActivateFailureReportsFailed() async throws {
        let sentinel = try requireRegularRunningFixture()
        #expect(sentinel.activationPolicy == .regular)
        let bundleID = try #require(sentinel.bundleIdentifier)
        let url = try #require(sentinel.bundleURL).standardizedFileURL
        let fixtureIdentity = DockAppIdentity(bundleIdentifier: bundleID, appURL: url)

        var openCount = 0
        var reopenCount = 0
        var activateCount = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                openCount += 1
                return sentinel
            },
            reopenRunning: { _ in
                reopenCount += 1
                return sentinel
            },
            runningApplications: { [sentinel] },
            activate: { _ in
                activateCount += 1
                return false
            },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        )
        let entry = DockAppEntry(
            identity: fixtureIdentity,
            displayName: "Regular",
            isRunning: true,
            isMenuBarOnly: false
        )
        let result = await DockActionExecutor(launcher: launcher).perform(entry)
        #expect(result == .failed)
        #expect(activateCount == 1)
        #expect(openCount == 0)
        #expect(reopenCount == 0)
    }

    @Test("regularRunningActivateSuccessReportsActivated")
    func regularRunningActivateSuccessReportsActivated() async throws {
        let sentinel = try requireRegularRunningFixture()
        #expect(sentinel.activationPolicy == .regular)
        let bundleID = try #require(sentinel.bundleIdentifier)
        let url = try #require(sentinel.bundleURL).standardizedFileURL
        let fixtureIdentity = DockAppIdentity(bundleIdentifier: bundleID, appURL: url)

        var reopenCount = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in sentinel },
            reopenRunning: { _ in
                reopenCount += 1
                return sentinel
            },
            runningApplications: { [sentinel] },
            activate: { _ in true },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        )
        let entry = DockAppEntry(
            identity: fixtureIdentity,
            displayName: "Regular",
            isRunning: true,
            isMenuBarOnly: false
        )
        let result = await DockActionExecutor(launcher: launcher).perform(entry)
        #expect(result == .activated)
        #expect(reopenCount == 0)
    }

    @Test("coldStartOpenSuccessReturnsLaunchedWithoutFollowUpActivate")
    func coldStartOpenSuccessReturnsLaunchedWithoutFollowUpActivate() async {
        let sentinel = NSRunningApplication.current
        var opened: [URL] = []
        var activateCount = 0
        let target = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                opened.append(url)
                return sentinel
            },
            reopenRunning: { _ in sentinel },
            runningApplications: { [] },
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
}
