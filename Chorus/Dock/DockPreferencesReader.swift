import ChorusCore
import Foundation

/// Read-only adapter over Dock CFPreferences (`com.apple.dock` persistent-apps).
struct DockPreferencesReader {
    struct PersistentAppRecord: Equatable {
        var bundleIdentifier: String?
        var fileURLString: String?
        var tileType: String?
    }

    enum ReadError: Error, Equatable {
        case preferencesUnavailable
        case malformed
    }

    var readPersistentApps: () throws -> [[String: Any]]

    init(readPersistentApps: @escaping () throws -> [[String: Any]] = DockPreferencesReader.defaultRead) {
        self.readPersistentApps = readPersistentApps
    }

    static func defaultRead() throws -> [[String: Any]] {
        let suite = UserDefaults(suiteName: "com.apple.dock")
        guard let suite else { throw ReadError.preferencesUnavailable }
        guard let apps = suite.array(forKey: "persistent-apps") as? [[String: Any]] else {
            // Missing key → empty dock list (not a failure).
            return []
        }
        return apps
    }

    func loadPinnedEntries() throws -> [DockAppEntry] {
        let raw = try readPersistentApps()
        var result: [DockAppEntry] = []
        for item in raw {
            guard let tileData = item["tile-data"] as? [String: Any] else { continue }
            let tileType = (item["tile-type"] as? String)
                ?? (tileData["tile-type"] as? String)
            // App tiles are usually `file-tile`; only skip spacers / folders / recents.
            if let tileType, Self.excludedTileTypes.contains(tileType) {
                continue
            }
            let bundleID = tileData["bundle-identifier"] as? String
            // Helpers / documents without a bundle id never occupy an app slot.
            guard let bundleID else { continue }
            let fileData = tileData["file-data"] as? [String: Any]
            let urlString = fileData?["_CFURLString"] as? String
            guard let urlString, let url = URL(string: urlString) else {
                continue
            }
            let name = (tileData["file-label"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            // Pinned tiles: path-only omit (nested / LoginItems / Helpers). Keep user-pinned
            // apps whose display name merely contains Helper or Agent.
            if DockAppDedupePolicy.shouldOmitPinned(displayName: name, appPath: url.path) {
                continue
            }
            result.append(
                DockAppEntry(
                    identity: DockAppIdentity(bundleIdentifier: bundleID, appURL: url),
                    displayName: name,
                    isFinder: bundleID == DockCatalogPolicy.finderBundleIdentifier,
                    isPinned: true,
                    availability: FileManager.default.fileExists(atPath: url.path) ? .available : .unavailable
                )
            )
        }
        return result
    }

    private static let excludedTileTypes: Set<String> = [
        "spacer-tile",
        "directory-tile",
        "recent-tile",
    ]
}
