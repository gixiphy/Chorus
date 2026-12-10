import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("SystemMonitorSlice3Readers")
struct SystemMonitorSlice3ReaderTests {
    @Test("local address prefers IPv4 on primary interface")
    func localAddressPrefersIPv4OnPrimary() {
        let entries: [(interface: String, address: String, isIPv4: Bool)] = [
            ("lo0", "127.0.0.1", true),
            ("en0", "fe80::1%en0", false),
            ("en0", "192.168.1.20", true),
            ("en1", "10.0.0.5", true),
        ]
        #expect(
            SystemNetworkReader.selectLocalAddress(entries: entries, primaryInterface: "en0")
                == "192.168.1.20"
        )
        #expect(
            SystemNetworkReader.selectLocalAddress(
                entries: [
                    ("en0", "fe80::1%en0", false),
                    ("en1", "10.0.0.5", true),
                ],
                primaryInterface: "en0"
            ) == "fe80::1%en0"
        )
    }

    @Test("disk reader lists root and keeps external local volumes")
    func diskReaderListsRootAndCanIncludeExternal() {
        let volumes = SystemDiskReader().readVolumes()
        #expect(!volumes.isEmpty)
        #expect(volumes.contains(where: { $0.isRoot }) || volumes.first?.path == "/")
        // Deduped identifiers.
        let ids = volumes.map(\.id)
        #expect(Set(ids).count == ids.count)
        for volume in volumes {
            #expect(volume.capacity.totalBytes > 0)
            #expect(volume.capacity.availableBytes <= volume.capacity.totalBytes)
            #expect(volume.capacity.occupiedBytes <= volume.capacity.totalBytes)
        }
    }

    @Test("processes block no longer shows scope caption")
    func processesBlockDropsScopeCaption() throws {
        let source = try SourceText.load(repoRelative: "Chorus/UI/TopProcessRow.swift")
        #expect(!source.contains("scopeCaption"))
        #expect(!source.contains("依 %CPU 由高到低"))
        let extended = try SourceText.load(repoRelative: "Chorus/UI/SystemMonitorExtendedRows.swift")
        #expect(extended.contains("monitor-processes-sort"))
        #expect(extended.contains("ProcessSortMode"))
    }
}
