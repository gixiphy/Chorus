import Foundation
import Testing
@testable import MenuBarTidyKit

@Suite("UpstreamCapyBarWatch", .serialized)
@MainActor
struct UpstreamCapyBarWatchTests {
    @Test func launchAndTerminateTransitions() {
        var changes: [Bool] = []
        let watch = UpstreamCapyBarWatch(runningNow: false) { changes.append($0) }
        #expect(!watch.isUpstreamRunning)
        watch.observeBundleID(UpstreamCapyBarWatch.upstreamBundleID, running: true)
        #expect(watch.isUpstreamRunning)
        #expect(changes == [true])
        watch.observeBundleID(UpstreamCapyBarWatch.upstreamBundleID, running: false)
        #expect(!watch.isUpstreamRunning)
        #expect(changes == [true, false])
        watch.observeBundleID("com.other.app", running: true)
        #expect(changes == [true, false])
    }
}
