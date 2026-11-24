import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockSettingsStore")
@MainActor
struct DockSettingsTests {
    @Test("defaultsOptInFalseAndInstanceIsolated")
    func defaultsOptInFalseAndInstanceIsolated() {
        let suiteA = "dock-a-\(UUID().uuidString)"
        let suiteB = "dock-b-\(UUID().uuidString)"
        let a = UserDefaults(suiteName: suiteA)!
        let b = UserDefaults(suiteName: suiteB)!
        defer {
            a.removePersistentDomain(forName: suiteA)
            b.removePersistentDomain(forName: suiteB)
        }

        let storeA = SettingsStore(defaults: a)
        #expect(storeA.dock.touchBarEnabled == false)
        #expect(storeA.dock.shortcutsEnabled == false)

        var dock = storeA.dock
        dock.touchBarEnabled = true
        dock.shortcutsEnabled = true
        storeA.dock = dock

        let storeB = SettingsStore(defaults: b)
        #expect(storeB.dock.touchBarEnabled == false)
        #expect(storeB.dock.shortcutsEnabled == false)

        let reloadedA = SettingsStore(defaults: a)
        #expect(reloadedA.dock.touchBarEnabled == true)
        #expect(reloadedA.dock.shortcutsEnabled == true)
    }

    @Test("cloudBackupSnapshotDoesNotIncludeDockKeys")
    func cloudBackupSnapshotDoesNotIncludeDockKeys() throws {
        let suite = "dock-backup-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        var dock = settings.dock
        dock.touchBarEnabled = true
        dock.shortcutsEnabled = true
        settings.dock = dock

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let scenes = SceneStore(defaults: defaults)
        let backup = CloudBackup(
            files: CloudBackupFiles(location: .fixed(root), deviceName: "Test", deviceID: "dock-test"),
            settings: settings,
            scenes: scenes
        )
        let snapshot = backup.snapshot()
        let data = try BackupCodec.encode(snapshot)
        let json = String(data: data, encoding: .utf8) ?? ""
        for key in DockSettingsCoding.allKeys {
            #expect(!json.contains(key))
        }
        #expect(!json.contains("touchBarEnabled"))
        #expect(!json.contains("shortcutsEnabled"))
        #expect(!json.contains("chorus.dock"))
    }
}
