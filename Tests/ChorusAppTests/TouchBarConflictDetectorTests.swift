import Foundation
import Testing
@testable import Chorus

@Suite("TouchBarConflictDetector")
struct TouchBarConflictDetectorTests {
    @Test("emptyVerifiedListNeverClaimsDetection")
    func emptyVerifiedListNeverClaimsDetection() {
        #expect(TouchBarConflictDetector.verifiedHosts.isEmpty)
        let found = TouchBarConflictDetector.detect(
            runningBundleIdentifiers: ["com.pock.pock", "com.toxblh.mtmr", "com.apple.finder"]
        )
        #expect(found.isEmpty)
    }

    @Test("knownHostIsDetectedOnlyWhenListed")
    func knownHostIsDetectedOnlyWhenListed() {
        let known = [
            TouchBarConflictHost(bundleIdentifier: "com.example.VerifiedHost", displayName: "Verified")
        ]
        let found = TouchBarConflictDetector.detect(
            runningBundleIdentifiers: ["com.example.VerifiedHost", "com.apple.Safari"],
            knownHosts: known
        )
        #expect(found.map(\.bundleIdentifier) == ["com.example.VerifiedHost"])

        let unknown = TouchBarConflictDetector.detect(
            runningBundleIdentifiers: ["com.example.Other"],
            knownHosts: known
        )
        #expect(unknown.isEmpty)
    }
}
