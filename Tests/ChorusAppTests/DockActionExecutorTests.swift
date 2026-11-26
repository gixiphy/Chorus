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
        let accessory = NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .accessory
                && $0.bundleIdentifier != nil
                && $0.bundleURL != nil
                && !($0.bundleURL?.path.hasPrefix("/System/") ?? true)
        }
        guard let accessory,
              let bundleID = accessory.bundleIdentifier,
              let url = accessory.bundleURL
        else {
            // No suitable accessory on this machine — mark skipped-none-present.
            return
        }

        var reopenCount = 0
        var activateCount = 0
        var pressCount = 0
        var openCount = 0
        let launcher = DockWorkspaceLaunching(
            openApplication: { _ in
                openCount += 1
                return accessory
            },
            reopenRunning: { reopenURL in
                #expect(reopenURL.standardizedFileURL == url.standardizedFileURL)
                reopenCount += 1
                return accessory
            },
            runningApplications: { [accessory] },
            activate: { _ in activateCount += 1 },
            hasOnScreenWindow: { _ in false },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        let executor = DockActionExecutor(launcher: launcher)
        let entry = DockAppEntry(
            identity: DockAppIdentity(bundleIdentifier: bundleID, appURL: url),
            displayName: accessory.localizedName ?? bundleID,
            isRunning: true,
            isMenuBarOnly: true
        )
        let result = await executor.perform(entry)
        #expect(result == .activated)
        #expect(reopenCount == 1)
        #expect(activateCount == 1)
        #expect(pressCount == 1)
        #expect(openCount == 0)

        // Regular Safari (if running) must not reopen.
        reopenCount = 0
        activateCount = 0
        let safari = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == "com.apple.Safari"
        }
        if let safari, let safariURL = safari.bundleURL {
            let regularLauncher = DockWorkspaceLaunching(
                openApplication: { _ in safari },
                reopenRunning: { _ in
                    reopenCount += 1
                    return safari
                },
                runningApplications: { [safari] },
                activate: { _ in activateCount += 1 }
            )
            let regularExecutor = DockActionExecutor(launcher: regularLauncher)
            let regular = DockAppEntry(
                identity: DockAppIdentity(bundleIdentifier: "com.apple.Safari", appURL: safariURL),
                displayName: "Safari",
                isRunning: true
            )
            _ = await regularExecutor.perform(regular)
            #expect(reopenCount == 0)
            #expect(activateCount == 1)
        }
    }

    @Test("axExtrasFallbackOnlyWhenNoWindow")
    func axExtrasFallbackOnlyWhenNoWindow() async throws {
        let accessory = NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .accessory
                && $0.bundleIdentifier != nil
                && $0.bundleURL != nil
                && !($0.bundleURL?.path.hasPrefix("/System/") ?? true)
        }
        guard let accessory,
              let bundleID = accessory.bundleIdentifier,
              let url = accessory.bundleURL
        else { return }

        var pressCount = 0
        let withWindow = DockWorkspaceLaunching(
            openApplication: { _ in accessory },
            reopenRunning: { _ in accessory },
            runningApplications: { [accessory] },
            activate: { _ in },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in
                pressCount += 1
                return true
            }
        )
        let entry = DockAppEntry(
            identity: DockAppIdentity(bundleIdentifier: bundleID, appURL: url),
            displayName: "Menu",
            isRunning: true,
            isMenuBarOnly: true
        )
        _ = await DockActionExecutor(launcher: withWindow).perform(entry)
        #expect(pressCount == 0)

        let withoutWindow = DockWorkspaceLaunching(
            openApplication: { _ in accessory },
            reopenRunning: { _ in accessory },
            runningApplications: { [accessory] },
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
