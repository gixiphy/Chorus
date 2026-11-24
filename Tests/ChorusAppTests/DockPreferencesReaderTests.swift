import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockPreferencesReader")
struct DockPreferencesReaderTests {
    @Test("parsesPersistentAppsAndSkipsSpacers")
    func parsesPersistentAppsAndSkipsSpacers() throws {
        let safariTile: [String: Any] = [
            "bundle-identifier": "com.apple.Safari",
            "file-label": "Safari",
            "file-data": ["_CFURLString": "file:///Applications/Safari.app/"] as [String: Any],
        ]
        let mailTile: [String: Any] = [
            "bundle-identifier": "com.apple.mail",
            "file-label": "Mail",
            "file-data": ["_CFURLString": "file:///System/Applications/Mail.app/"] as [String: Any],
        ]
        let reader = DockPreferencesReader {
            [
                [
                    "tile-type": "file-tile",
                    "tile-data": safariTile,
                ],
                [
                    "tile-type": "spacer-tile",
                    "tile-data": [:] as [String: Any],
                ],
                [
                    "tile-data": mailTile,
                ],
            ]
        }
        let entries = try reader.loadPinnedEntries()
        #expect(entries.map(\.identity.bundleIdentifier) == ["com.apple.Safari", "com.apple.mail"])
    }

    @Test("readFailurePropagates")
    func readFailurePropagates() {
        let reader = DockPreferencesReader { throw DockPreferencesReader.ReadError.preferencesUnavailable }
        #expect(throws: DockPreferencesReader.ReadError.preferencesUnavailable) {
            try reader.loadPinnedEntries()
        }
    }
}
