import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@MainActor
@Suite("SystemMonitorStatusItemController", .serialized)
struct SystemMonitorStatusItemControllerTests {
    @Test func defaultsCreateWhenEnabledAndToggleRemoves() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        controller.attach(store: store, preferences: preferences)
        // Migration defaults: module + status item on → created once.
        #expect(hosting.created == 1)
        #expect(hosting.alive == 1)
        #expect(hosting.handles.first?.autosaveName == SystemMonitorStatusItemController.autosaveName)

        controller.preferencesChanged()
        #expect(hosting.created == 1)

        preferences.enabled = false
        controller.preferencesChanged()
        #expect(hosting.alive == 0)
        #expect(hosting.removed == 1)
    }

    @Test func clickTogglesDetailAndSchedulesFullSources() async throws {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-click-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .disk, .battery]
        )
        let sampler = RecordingPeriodsSampler()
        let ticker = ControllableTicker()
        let clock = MutableClock(0)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { clock.value() }
        )
        controller.attach(store: store, preferences: preferences)
        store.statusItemVisibilityChanged(visible: true, occluded: false)

        controller.performClickForTesting()
        for _ in 0..<40 {
            let calls = await sampler.callNames()
            if calls.contains(where: { $0.contains("disk") || $0.contains("power") }) { break }
            ticker.releaseOne()
            try await Task.sleep(for: .milliseconds(5))
        }
        let openCalls = await sampler.callNames()
        #expect(openCalls.contains(where: { $0.contains("disk") }))
        #expect(openCalls.contains(where: { $0.contains("power") }))

        controller.performClickForTesting()
        try await Task.sleep(for: .milliseconds(20))
        // After close, plan drops back toward .fast-only for the title consumer.
        let closedPlan = SystemMonitorCadence.plan(
            SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: preferences.configuration,
                statusItemEnabled: true,
                statusItemVisible: true,
                statusItemDetailOpen: false
            )
        )
        guard case .active(let schedule) = closedPlan else {
            Issue.record("expected active after close"); return
        }
        #expect(schedule.sources == [.fast])
    }

    @Test func openPopoverTracksLiveStoreSnapshotChanges() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-live-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory, .disk]
        )
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 10, memory: MemoryUsage(
            totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
        )))
        controller.attach(store: store, preferences: preferences)

        controller.performClickForTesting()
        #expect(controller.popoverBoundSnapshotForTesting()?.disk == nil)

        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 10,
            memory: MemoryUsage(
                totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
            ),
            disk: DiskCapacity(availableBytes: 400, totalBytes: 1000)
        ))

        // Panel must follow the store while open — not the snapshot copied at open.
        #expect(controller.popoverBoundSnapshotForTesting()?.disk?.availableBytes == 400)
        #expect(controller.popoverBoundSnapshotForTesting()?.disk?.totalBytes == 1000)
    }

    @Test("formalStatusItemShowsSampledDigitsWhileOccluded")
    func formalStatusItemShowsSampledDigitsWhileOccluded() async throws {
        // Fi 1505: occlusion + six-column hosting must share ONE formal NSStatusItemHandle.
        // Split tests (OccludedWindowStatusHandle title path vs separate NSStatusBarHosting
        // without occlusion) still passed when buttonWindow was always nil.
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-digits-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        var status = preferences.statusItem
        status.enabled = true
        status = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .memory, .gpu, .network, .thermal, .disk]
        )
        preferences.statusItem = status

        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true) // block live samples so injected snapshot wins
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }

        let formal = try #require(controller.statusItemHandleForTesting() as? NSStatusItemHandle)
        let buttonWindow = try #require(formal.buttonWindow)
        #expect(formal.buttonWindow === buttonWindow)

        // Occlude this handle's own window (not a stand-in OccludedWindowStatusHandle).
        let shield = NSWindow(
            contentRect: buttonWindow.frame.insetBy(dx: -40, dy: -40),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        shield.isReleasedWhenClosed = false
        shield.backgroundColor = .black
        shield.alphaValue = 1
        shield.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        shield.collectionBehavior = [.canJoinAllSpaces, .stationary]
        shield.orderFrontRegardless()
        defer { shield.close() }

        for _ in 0..<80 {
            if controller.lastReportedOccludedForTesting == true { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.lastReportedOccludedForTesting == true)
        #expect(formal.buttonWindow != nil)
        #expect(!(formal.buttonWindow?.occlusionState.contains(.visible) ?? true))

        for _ in 0..<40 {
            if controller.displayedTitleForTesting().contains("—") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(controller.displayedTitleForTesting().contains("—"))

        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 42,
            gpu: .percent(11),
            memory: MemoryUsage(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                compressedBytes: 0,
                swapUsedBytes: 0
            ),
            network: NetworkRate(downBytesPerSecond: 1_250_000, upBytesPerSecond: 40_000),
            power: PowerReading(
                hasInternalBattery: false,
                battery: nil,
                thermal: .nominal
            ),
            disk: DiskCapacity(availableBytes: 200_000_000_000, totalBytes: 500_000_000_000)
        ))

        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("42") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            button.layoutSubtreeIfNeeded()
        }
        await sampler.releaseSample()

        let title = controller.displayedTitleForTesting()
        #expect(title.contains("CPU"))
        #expect(title.contains("42"), "snapshot observation must refresh while occluded; got \(title)")
        #expect(title.contains("MEM"))
        #expect(title.contains("GPU"))
        #expect(title.contains("11"))
        #expect(title.contains("NET"))
        #expect(title.contains("DISK"))
        #expect(title.contains("TEMP"))
        #expect(title.contains("正常"))
        #expect(button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> })
        let hosted = try #require(
            button.subviews.compactMap { $0 as? NSHostingView<SystemMonitorStatusItemView> }.first
        )
        #expect(hosted.rootView.columns.count == 6)
        #expect(hosted.rootView.columns.contains { $0.header == "CPU" && $0.value.contains("42") })
        #expect(hosted.rootView.columns.contains { $0.header == "MEM" && $0.value != "—" })
        #expect(hosted.rootView.columns.contains { $0.header == "GPU" && $0.value.contains("11") })
        #expect(hosted.rootView.columns.contains { $0.header == "NET" && $0.value != "—" })
        #expect(hosted.rootView.columns.contains { $0.header == "DISK" && $0.value != "—" })
        #expect(hosted.rootView.columns.contains { $0.header == "TEMP" && $0.value == "正常" })
    }

    @Test("unchangedContentDoesNotRecreateHostingViewOrResetLength")
    func unchangedContentDoesNotRecreateHostingViewOrResetLength() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-reuse-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .memory]
        )
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 12,
            memory: MemoryUsage(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                compressedBytes: 0,
                swapUsedBytes: 0
            )
        ))
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }

        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<80 {
            if button.subviews.contains(where: { $0 is NSHostingView<SystemMonitorStatusItemView> }) {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> })
        let createsAfterFirst = controller.hostingViewCreateCountForTesting
        let lengthSetsAfterFirst = controller.itemLengthSetCountForTesting
        #expect(createsAfterFirst >= 1)
        #expect(lengthSetsAfterFirst >= 1)

        // Hold the same snapshot steady across several 500 ms ticks.
        try await Task.sleep(for: .milliseconds(1_600))
        #expect(controller.hostingViewCreateCountForTesting == createsAfterFirst)
        #expect(controller.itemLengthSetCountForTesting == lengthSetsAfterFirst)

        // Content change must still update (one more length set is fine; create stays 1).
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 77,
            memory: MemoryUsage(
                totalBytes: 16_000_000_000,
                usedBytes: 9_000_000_000,
                compressedBytes: 0,
                swapUsedBytes: 0
            )
        ))
        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("77") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            button.layoutSubtreeIfNeeded()
        }
        #expect(controller.displayedTitleForTesting().contains("77"))
        #expect(controller.hostingViewCreateCountForTesting == createsAfterFirst)
        #expect(controller.itemLengthSetCountForTesting >= lengthSetsAfterFirst)
        await sampler.releaseSample()
    }

    @Test("noDuplicateRefreshWithoutChangeAndSnapshotPushStillUpdates")
    func noDuplicateRefreshWithoutChangeAndSnapshotPushStillUpdates() async throws {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-noloop-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true) // keep the injected snapshot on screen
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 41))
        controller.attach(store: store, preferences: preferences)
        #expect(hosting.handles.first?.title.contains("CPU 41%") == true)

        // No polling loop: an unchanged snapshot must not refresh again.
        let countAfterAttach = controller.refreshTitleCountForTesting
        try await Task.sleep(for: .milliseconds(1_300))
        #expect(controller.refreshTitleCountForTesting == countAfterAttach)

        // Snapshot observation still pushes real changes.
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 42))
        for _ in 0..<80 {
            if hosting.handles.first?.title.contains("CPU 42%") == true { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(hosting.handles.first?.title.contains("CPU 42%") == true)
        let countAfterChange = controller.refreshTitleCountForTesting
        #expect(countAfterChange > countAfterAttach)
        try await Task.sleep(for: .milliseconds(1_300))
        #expect(controller.refreshTitleCountForTesting == countAfterChange)
        await sampler.releaseSample()
    }

    @Test(
        "C-3 unchanged content across styles",
        arguments: [
            "modules-twoLine",
            "modules-iconOnly",
            "combined-newInstall",
            "combined-iconOnly",
            "combined-valueOnly",
            "combined-mixed",
        ]
    )
    func unchangedContentAcrossStyles(_ style: String) async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c3-\(style)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.statusItem = configuration(forStyle: style)
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorStatusPreviewSample.snapshot)
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }

        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<80 {
            if button.subviews.contains(where: { $0 is NSHostingView<SystemMonitorStatusItemView> }) {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Wait until hosting, length, glyphs, and appearance all stop changing.
        var stableTicks = 0
        var lastGlyphs = -1
        var lastCreates = -1
        var lastLengths = -1
        var lastAppearance = controller.statusRenderForTesting()?.appearance
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(50))
            button.layoutSubtreeIfNeeded()
            let glyphs = controller.glyphRenderCountForTesting
            let creates = controller.hostingViewCreateCountForTesting
            let lengths = controller.itemLengthSetCountForTesting
            let appearance = controller.statusRenderForTesting()?.appearance
            if glyphs == lastGlyphs,
               creates == lastCreates,
               lengths == lastLengths,
               appearance == lastAppearance {
                stableTicks += 1
                if stableTicks >= 8 { break }
            } else {
                stableTicks = 0
            }
            lastGlyphs = glyphs
            lastCreates = creates
            lastLengths = lengths
            lastAppearance = appearance
        }
        let creates = controller.hostingViewCreateCountForTesting
        let lengths = controller.itemLengthSetCountForTesting
        let glyphs = controller.glyphRenderCountForTesting
        let appearance = controller.statusRenderForTesting()?.appearance
        try await Task.sleep(for: .milliseconds(1_600))
        #expect(controller.hostingViewCreateCountForTesting == creates)
        #expect(controller.itemLengthSetCountForTesting == lengths)
        // Status-item effectiveAppearance can still flip light↔dark during the
        // idle window (replicant / menu-bar chrome). That legitimately misses the
        // glyph cache; only treat glyph growth as a failure when appearance held.
        if controller.statusRenderForTesting()?.appearance == appearance {
            #expect(controller.glyphRenderCountForTesting == glyphs)
        }
        await sampler.releaseSample()
    }

    @Test("C-4 same bucket does not redraw glyphs")
    func sameBucketDoesNotRedrawGlyphs() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c4-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        var config = SystemMonitorStatusItemConfiguration.newInstall
        for group in SystemMonitorStatusGroup.allCases {
            config.setDisplayMode(.iconOnly, for: group)
        }
        preferences.statusItem = config
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        var snap = SystemMonitorStatusPreviewSample.snapshot
        snap.cpu = 41
        store.replaceSnapshotForTesting(snap)
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }
        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<40 {
            if controller.statusRenderForTesting() != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        var stableTicks = 0
        var lastGlyphs = -1
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(50))
            button.layoutSubtreeIfNeeded()
            let next = controller.glyphRenderCountForTesting
            if next == lastGlyphs {
                stableTicks += 1
                if stableTicks >= 8 { break }
            } else {
                stableTicks = 0
            }
            lastGlyphs = next
        }
        let glyphs = controller.glyphRenderCountForTesting
        let lengths = controller.itemLengthSetCountForTesting
        snap.cpu = 44
        store.replaceSnapshotForTesting(snap)
        try await Task.sleep(for: .milliseconds(700))
        #expect(controller.glyphRenderCountForTesting == glyphs)
        #expect(controller.itemLengthSetCountForTesting == lengths)
        snap.cpu = 80
        store.replaceSnapshotForTesting(snap)
        for _ in 0..<40 {
            if controller.glyphRenderCountForTesting > glyphs { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(20))
            button.layoutSubtreeIfNeeded()
        }
        #expect(controller.glyphRenderCountForTesting >= glyphs + 1)
        #expect(controller.glyphRenderCountForTesting <= glyphs + 2)
        await sampler.releaseSample()
    }

    @Test(
        "C-5 network rate digit change does not grow length",
        arguments: [
            SystemMonitorStatusDisplayMode.iconAndValue,
            .valueOnly,
        ]
    )
    func networkRateChangeDoesNotGrowLength(_ mode: SystemMonitorStatusDisplayMode) async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c5-net-\(mode.rawValue)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        var config = SystemMonitorStatusItemConfiguration.newInstall
        for group in SystemMonitorStatusGroup.allCases {
            config.setDisplayMode(group == .networkWiFi ? mode : .iconOnly, for: group)
        }
        preferences.statusItem = config
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        var snap = SystemMonitorStatusPreviewSample.snapshot
        snap.network = NetworkRate(downBytesPerSecond: 999, upBytesPerSecond: 0)
        store.replaceSnapshotForTesting(snap)
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }

        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("999 B/s") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            button.layoutSubtreeIfNeeded()
        }
        #expect(controller.displayedTitleForTesting().contains("999 B/s"))

        var stableTicks = 0
        var lastLengths = -1
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(50))
            button.layoutSubtreeIfNeeded()
            let lengths = controller.itemLengthSetCountForTesting
            if lengths == lastLengths {
                stableTicks += 1
                if stableTicks >= 8 { break }
            } else {
                stableTicks = 0
            }
            lastLengths = lengths
        }
        let lengths = controller.itemLengthSetCountForTesting

        snap.network = NetworkRate(downBytesPerSecond: 99_900_000, upBytesPerSecond: 0)
        store.replaceSnapshotForTesting(snap)
        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("99.9 MB/s") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            button.layoutSubtreeIfNeeded()
        }
        #expect(controller.displayedTitleForTesting().contains("99.9 MB/s"))
        try await Task.sleep(for: .milliseconds(700))
        #expect(controller.itemLengthSetCountForTesting == lengths)

        // Mode change is allowed to set length once.
        config.setDisplayMode(mode == .iconAndValue ? .valueOnly : .iconAndValue, for: .networkWiFi)
        preferences.statusItem = config
        controller.preferencesChanged()
        try await Task.sleep(for: .milliseconds(700))
        #expect(controller.itemLengthSetCountForTesting >= lengths + 1)
        await sampler.releaseSample()
    }

    @Test("C-5 percent digit change does not grow length")
    func percentDigitChangeDoesNotGrowLength() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c5-pct-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        var config = SystemMonitorStatusItemConfiguration.newInstall
        for group in SystemMonitorStatusGroup.allCases {
            config.setDisplayMode(group == .cpuGPU ? .iconAndValue : .iconOnly, for: group)
        }
        preferences.statusItem = config
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        var snap = SystemMonitorStatusPreviewSample.snapshot
        snap.cpu = 9
        store.replaceSnapshotForTesting(snap)
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }

        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("9%") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            button.layoutSubtreeIfNeeded()
        }
        #expect(controller.displayedTitleForTesting().contains("9%"))

        var stableTicks = 0
        var lastLengths = -1
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(50))
            button.layoutSubtreeIfNeeded()
            let lengths = controller.itemLengthSetCountForTesting
            if lengths == lastLengths {
                stableTicks += 1
                if stableTicks >= 8 { break }
            } else {
                stableTicks = 0
            }
            lastLengths = lengths
        }
        let lengths = controller.itemLengthSetCountForTesting

        snap.cpu = 12
        store.replaceSnapshotForTesting(snap)
        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("12%") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            button.layoutSubtreeIfNeeded()
        }
        #expect(controller.displayedTitleForTesting().contains("12%"))
        try await Task.sleep(for: .milliseconds(700))
        #expect(controller.itemLengthSetCountForTesting == lengths)
        await sampler.releaseSample()
    }

    @Test("C-6 appearance KVO and teardown")
    func appearanceKVOAndTeardown() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c6-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.statusItem = .newInstall
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorStatusPreviewSample.snapshot)
        controller.attach(store: store, preferences: preferences)

        let button = try #require(controller.statusItemButtonForTesting())
        for _ in 0..<40 {
            if controller.statusRenderForTesting()?.appearance == .light { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let glyphsBefore = controller.glyphRenderCountForTesting
        button.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<40 {
            if controller.statusRenderForTesting()?.appearance == .dark { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.statusRenderForTesting()?.appearance == .dark)
        #expect(controller.glyphRenderCountForTesting > glyphsBefore)

        #expect(
            SystemMonitorStatusItemController.normalizedAppearance(
                NSAppearance(named: .vibrantDark)!
            ) == .dark
        )
        #expect(
            SystemMonitorStatusItemController.normalizedAppearance(
                NSAppearance(named: .vibrantLight)!
            ) == .light
        )

        let refreshBeforeDisable = controller.refreshTitleCountForTesting
        preferences.statusItem.enabled = false
        controller.preferencesChanged()
        button.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(200))
        #expect(controller.refreshTitleCountForTesting == refreshBeforeDisable)
        await sampler.releaseSample()
    }

    @Test("C-8 preference changes update render without recreate")
    func preferenceChangesUpdateRender() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let hosting = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c8-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.statusItem = .newInstall
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorStatusPreviewSample.snapshot)
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem.enabled = false
            controller.preferencesChanged()
        }
        for _ in 0..<40 {
            if controller.statusRenderForTesting() != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let creates = controller.hostingViewCreateCountForTesting
        var status = preferences.statusItem
        status.layout = .singleLine
        preferences.statusItem = status
        controller.preferencesChanged()
        try await Task.sleep(for: .milliseconds(600))
        #expect(controller.statusRenderForTesting()?.layout == .singleLine)
        #expect(controller.hostingViewCreateCountForTesting == creates)
        await sampler.releaseSample()
    }

    @Test("C-9 fake handle title uses statusTitle digits")
    func fakeHandleTitleUsesStatusTitle() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-c9-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        var config = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu])
        config.setDisplayMode(.iconOnly, for: .cpu)
        preferences.statusItem = config
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 41))
        controller.attach(store: store, preferences: preferences)
        #expect(hosting.handles.first?.title.contains("CPU 41%") == true)
    }

    private func configuration(forStyle style: String) -> SystemMonitorStatusItemConfiguration {
        switch style {
        case "modules-twoLine":
            return SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu, .memory])
        case "modules-iconOnly":
            var config = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu, .memory])
            config.setDisplayMode(.iconOnly, for: .cpu)
            config.setDisplayMode(.iconOnly, for: .memory)
            config.layout = .singleLine
            return config
        case "combined-newInstall":
            return .newInstall
        case "combined-iconOnly":
            var config = SystemMonitorStatusItemConfiguration.newInstall
            for group in SystemMonitorStatusGroup.allCases {
                config.setDisplayMode(.iconOnly, for: group)
            }
            return config
        case "combined-valueOnly":
            var config = SystemMonitorStatusItemConfiguration.newInstall
            for group in SystemMonitorStatusGroup.allCases {
                config.setDisplayMode(.valueOnly, for: group)
            }
            return config
        default:
            var config = SystemMonitorStatusItemConfiguration.newInstall
            config.setDisplayMode(.valueOnly, for: .cpuGPU)
            config.setDisplayMode(.iconOnly, for: .memoryDisk)
            config.setDisplayMode(.iconAndValue, for: .networkWiFi)
            config.setDisplayMode(.iconAndValue, for: .batteryThermal)
            return config
        }
    }

    @Test func statusItemVisibleKeepsSamplingWhenMenuClosed() async throws {
        let suite = "test-status-sample-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.sectionExpanded = false
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .network]
        )
        var status = preferences.statusItem
        status.enabled = true
        status = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu, .memory])
        preferences.statusItem = status

        let sampler = RecordingPeriodsSampler()
        let ticker = ControllableTicker()
        let clock = MutableClock(0)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { clock.value() }
        )

        store.statusItemVisibilityChanged(visible: true, occluded: true)
        for _ in 0..<40 {
            let calls = await sampler.callNames()
            if calls.contains(where: { $0.hasPrefix("sample") }) { break }
            ticker.releaseOne()
            try await Task.sleep(for: .milliseconds(5))
        }
        var periods = await sampler.lastPeriods
        #expect(periods[.fast] == 20)

        clock.now = 20.05
        ticker.releaseOne()
        for _ in 0..<40 {
            let cpu = await sampler.lastCPU
            if cpu != nil { break }
            ticker.releaseOne()
            try await Task.sleep(for: .milliseconds(5))
        }
        periods = await sampler.lastPeriods
        #expect(periods[.fast] == 20)
        let cpu = await sampler.lastCPU
        #expect(cpu != nil)

        store.statusItemVisibilityChanged(visible: false, occluded: false)
        let before = await sampler.callNames().count
        ticker.releaseOne()
        try await Task.sleep(for: .milliseconds(20))
        let after = await sampler.callNames().count
        #expect(after == before)
        #expect(store.isSampling == false)
    }

    @Test("SC-1 hysteresis reaches stackColumns and statusRender")
    func sc1HysteresisReachesStatusItem() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-sc1-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        controller.attach(store: store, preferences: preferences)

        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 61))
        controller.preferencesChanged()
        #expect(controller.stackColumnsForTesting().first { $0.metric == .cpu }?.tint == .caution)

        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 57))
        controller.preferencesChanged()
        #expect(controller.stackColumnsForTesting().first { $0.metric == .cpu }?.tint == .caution)
        let renderTint = controller.statusRenderForTesting()?.columns.first {
            $0.metric == .cpu || $0.group == .cpuGPU
        }?.tint
        #expect(renderTint == .caution)
    }
}

@MainActor
private final class FakeStatusHandle: StatusItemHandle {
    var title: String = ""
    var buttonWindow: NSWindow? { nil }
    var autosaveName: String?
    private var target: AnyObject?
    private var action: Selector?

    func setButtonAction(target: AnyObject?, action: Selector?) {
        self.target = target
        self.action = action
    }

    func performClick() {
        guard let target, let action else { return }
        _ = target.perform(action)
    }
}

@MainActor
private final class FakeStatusHosting: StatusItemHosting {
    private(set) var created = 0
    private(set) var removed = 0
    private(set) var handles: [FakeStatusHandle] = []
    var alive: Int { handles.count }

    func make() -> StatusItemHandle {
        created += 1
        let handle = FakeStatusHandle()
        handles.append(handle)
        return handle
    }

    func remove(_ handle: StatusItemHandle) {
        removed += 1
        handles.removeAll { $0 === handle }
    }
}

actor RecordingPeriodsSampler: SystemMonitorSampling {
    private(set) var calls: [String] = []
    private(set) var lastPeriods: [SystemMonitorSource: Double] = [:]
    private(set) var lastCPU: Double?
    private var tick = 0

    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial {
        lastPeriods = request.periods
        calls.append("sample:\(request.sources.map(\.rawValue).sorted().joined(separator: ","))")
        tick += 1
        var partial = SystemMonitorPartial()
        if request.metrics.contains(.cpu) {
            if tick == 1 {
                partial.cpu = .sampled(nil)
                lastCPU = nil
            } else {
                partial.cpu = .sampled(25)
                lastCPU = 25
            }
        }
        if request.metrics.contains(.network) {
            partial.network = .sampled(
                tick == 1
                    ? nil
                    : NetworkRate(downBytesPerSecond: 1, upBytesPerSecond: 1)
            )
        }
        if request.metrics.contains(.memory) {
            partial.memory = .sampled(MemoryUsage(
                totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
            ))
        }
        if request.metrics.contains(.disk) {
            partial.disk = .sampled(DiskCapacity(availableBytes: 400, totalBytes: 1000))
        }
        if request.metrics.contains(.battery) || request.metrics.contains(.thermal) {
            partial.power = .sampled(PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 80, isCharging: false, onAC: false,
                    minutesToEmpty: 120, minutesToFull: nil
                ),
                thermal: .nominal
            ))
        }
        return partial
    }

    func reset() async {
        calls.append("reset")
        tick = 0
        lastCPU = nil
    }

    func stopSMC() async {}

    func callNames() -> [String] { calls }
}

// MARK: - b148 Net menu-bar pair layout (formal path)

enum NetMenuBarHarness {
    struct Case: Sendable {
        var name: String
        var downPerSecond: UInt64
        var upPerSecond: UInt64
        var expectedDown: String
        var expectedUp: String
    }

    static let cases: [Case] = [
        .init(name: "bothNonZero", downPerSecond: 4_800, upPerSecond: 35_000,
              expectedDown: "5 KB/s", expectedUp: "35 KB/s"),
        .init(name: "upZero", downPerSecond: 4_800, upPerSecond: 0,
              expectedDown: "5 KB/s", expectedUp: "0 B/s"),
        .init(name: "downZero", downPerSecond: 0, upPerSecond: 1_250_000,
              expectedDown: "0 B/s", expectedUp: "1.3 MB/s"),
        .init(name: "bytesToKilobytes", downPerSecond: 1_000, upPerSecond: 1_500,
              expectedDown: "1 KB/s", expectedUp: "2 KB/s"),
        .init(name: "largeUnits", downPerSecond: 250_000_000, upPerSecond: 1_200_000_000,
              expectedDown: "250 MB/s", expectedUp: "1.2 GB/s"),
        .init(name: "roundingPromotes", downPerSecond: 999_600, upPerSecond: 99_960_000,
              expectedDown: "1.0 MB/s", expectedUp: "100 MB/s"),
    ]
}

@MainActor
@Suite("SystemMonitorStatusItemController.NetPair", .serialized)
struct SystemMonitorStatusItemNetPairTests {
    private func runCase(_ netCase: NetMenuBarHarness.Case) async throws -> (
        button: NSButton,
        hosting: NSHostingView<SystemMonitorStatusItemView>,
        downFrame: CGRect,
        upFrame: CGRect
    ) {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let hostingBar = NSStatusBarHosting()
        let controller = SystemMonitorStatusItemController(hosting: hostingBar)
        let suiteName = "b148-net-\(netCase.name)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.sectionExpanded = false
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .network]
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .network]
        )

        let clock = MutableClock(0)
        // Counters track fake time so formal delta/elapsed always equals the case rate,
        // even when the store wakes after a multi-second clock jump.
        let sampler = SystemMonitorSampler(
            now: clock.value,
            cpuReadHook: { CPUTicks(user: 1, system: 1, nice: 0, idle: 1) },
            networkReadHook: {
                let t = max(0, clock.now)
                let received = 1_000_000 + UInt64((Double(netCase.downPerSecond) * t).rounded())
                let sent = 1_000_000 + UInt64((Double(netCase.upPerSecond) * t).rounded())
                return [
                    NetworkInterfaceCounters(index: 1, name: "en0", received: received, sent: sent),
                ]
            }
        )
        let ticker = ClockBoundTicker(clock: clock)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: clock.value
        )
        controller.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.cpu])
            controller.preferencesChanged()
        }
        store.statusItemVisibilityChanged(visible: true, occluded: false)

        for step in 0..<500 {
            if store.snapshot != nil { break }
            clock.now = Double(step) * 0.05
            ticker.releaseDue()
            try? await Task.sleep(for: .milliseconds(1))
        }
        try #require(store.snapshot != nil, "status-item store never sampled")

        var matched = false
        let rateAnchor = clock.now
        for step in 1...40 {
            clock.now = rateAnchor + Double(step)
            ticker.releaseDue()
            try? await Task.sleep(for: .milliseconds(2))
            let down = store.snapshot?.network.map {
                SystemMonitorFormatting.menuBarRate($0.downBytesPerSecond)
            }
            let up = store.snapshot?.network.map {
                SystemMonitorFormatting.menuBarRate($0.upBytesPerSecond)
            }
            if down == netCase.expectedDown, up == netCase.expectedUp {
                matched = true
                break
            }
        }
        // Do not advance the clock further — keeps the matched rate on screen.
        try #require(
            matched,
            "rate never reached \(netCase.expectedDown)/\(netCase.expectedUp); snapshot=\(String(describing: store.snapshot?.network)); title=\(controller.displayedTitleForTesting())"
        )

        let button = try #require(controller.statusItemButtonForTesting())
        var hosting: NSHostingView<SystemMonitorStatusItemView>?
        var downFrame = CGRect.zero
        var upFrame = CGRect.zero
        var sawPair = false
        for _ in 0..<120 {
            button.layoutSubtreeIfNeeded()
            hosting = button.subviews
                .compactMap { $0 as? NSHostingView<SystemMonitorStatusItemView> }
                .first
            if let hosting {
                _ = hosting.fittingSize
                hosting.layoutSubtreeIfNeeded()
                let frames = SystemMonitorStatusItemTesting.reportedFramesByToken[hosting.rootView.reportToken] ?? [:]
                let downField = AccessibilityRenderProbe.textField(
                    forIdentifier: "status-item-net-down",
                    in: button
                )
                let upField = AccessibilityRenderProbe.textField(
                    forIdentifier: "status-item-net-up",
                    in: button
                )
                if let d = frames["status-item-net-down"], let u = frames["status-item-net-up"],
                   d.width > 1, u.width > 1, d.height > 0.5, u.height > 0.5,
                   let downField, let upField,
                   downField.stringValue == netCase.expectedDown,
                   upField.stringValue == netCase.expectedUp,
                   downField.isHidden == false,
                   upField.isHidden == false,
                   downField.textColor != nil, downField.textColor != .clear,
                   upField.textColor != nil, upField.textColor != .clear,
                   hosting.rootView.columns.contains(where: {
                       $0.header == "NET"
                           && $0.pair?.down == netCase.expectedDown
                           && $0.pair?.up == netCase.expectedUp
                   })
                {
                    downFrame = d
                    upFrame = u
                    sawPair = true
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        let hosted = try #require(hosting)
        try #require(sawPair, "NET pair visible rates never appeared for \(netCase.name)")
        return (button, hosted, downFrame, upFrame)
    }

    @Test("formalNetPairFitsInButton", arguments: NetMenuBarHarness.cases)
    func formalNetPairFitsInButton(_ netCase: NetMenuBarHarness.Case) async throws {
        let result = try await runCase(netCase)
        let button = result.button
        let hosted = result.hosting
        let downFrame = result.downFrame
        let upFrame = result.upFrame

        // Formal NSTextField rates on the button — `.hidden()` / clear textColor
        // keep frames / columns / ideal widths but must fail here.
        let downField = try #require(
            AccessibilityRenderProbe.textField(forIdentifier: "status-item-net-down", in: button)
        )
        let upField = try #require(
            AccessibilityRenderProbe.textField(forIdentifier: "status-item-net-up", in: button)
        )
        #expect(downField.stringValue == netCase.expectedDown)
        #expect(upField.stringValue == netCase.expectedUp)
        #expect(downField.isHidden == false)
        #expect(upField.isHidden == false)
        #expect(downField.textColor != nil && downField.textColor != .clear)
        #expect(upField.textColor != nil && upField.textColor != .clear)
        // Formal status-item button itself must draw — alpha 0 / hidden / window
        // content hide keep stringValue but must fail here.
        #expect(button.isHidden == false)
        #expect(button.alphaValue >= 0.01)
        if let window = button.window {
            #expect(window.alphaValue >= 0.01)
            if let content = window.contentView {
                #expect(content.isHidden == false)
                #expect(content.alphaValue >= 0.01)
            }
        }

        #expect(downFrame.width > 1 && upFrame.width > 1)
        #expect(downFrame.height > 0.5 && upFrame.height > 0.5)
        #expect(hosted.rootView.columns.contains {
            $0.header == "NET"
                && $0.pair?.down == netCase.expectedDown
                && $0.pair?.up == netCase.expectedUp
        })
        #expect(!hosted.rootView.columns.contains { $0.header == "NET" && $0.value.contains("\n") })
        #expect(!AccessibilityRenderProbe.containsIdentifier("status-item-header-NET", in: button))

        let downInButton = hosted.convert(downFrame, to: button)
        let upInButton = hosted.convert(upFrame, to: button)
        #expect(downInButton.minY >= -0.5)
        #expect(downInButton.maxY <= button.bounds.height + 0.5)
        #expect(upInButton.minY >= -0.5)
        #expect(upInButton.maxY <= button.bounds.height + 0.5)

        let ideals = SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[hosted.rootView.reportToken] ?? [:]
        let idealDown = try #require(ideals["status-item-net-down"])
        let idealUp = try #require(ideals["status-item-net-up"])
        #expect(idealDown <= NetPairMetrics.valueWidth + 0.5)
        #expect(idealUp <= NetPairMetrics.valueWidth + 0.5)

        #expect(hosted.frame.minY >= -0.5)
        #expect(hosted.frame.maxY <= button.bounds.height + 0.5)
        let expectedY = (button.bounds.height - hosted.frame.height) / 2
        #expect(abs(hosted.frame.origin.y - expectedY) <= 0.5)
    }

    @Test("netColumnWidthStaysFixedAcrossRates")
    func netColumnWidthStaysFixedAcrossRates() async throws {
        let quiet = try await runCase(
            .init(name: "widthQuiet", downPerSecond: 512, upPerSecond: 0,
                  expectedDown: "512 B/s", expectedUp: "0 B/s")
        )
        let busy = try await runCase(
            .init(name: "widthBusy", downPerSecond: 999_000_000, upPerSecond: 99_900_000,
                  expectedDown: "999 MB/s", expectedUp: "99.9 MB/s")
        )
        #expect(abs(quiet.downFrame.width - busy.downFrame.width) < 0.5)
        #expect(abs(quiet.upFrame.width - busy.upFrame.width) < 0.5)
    }
}
