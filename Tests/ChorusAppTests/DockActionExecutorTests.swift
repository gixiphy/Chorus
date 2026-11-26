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
}
