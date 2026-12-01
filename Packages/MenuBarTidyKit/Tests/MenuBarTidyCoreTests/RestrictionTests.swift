import Foundation
import Testing
@testable import MenuBarTidyKit

@Suite("Restriction", .serialized)
@MainActor
struct RestrictionTests {
    @Test func confirmsBeforeReleasingPrevious() {
        let fake = FakeAssertionBackend()
        let restriction = Restriction(backend: fake, replyTimeout: .seconds(60))
        let first = RestrictionOutcome()
        restriction.apply(allowing: ["b", "a"], completion: first.record)
        #expect(fake.activations == 1)
        #expect(fake.ids(of: 0) == ["a", "b"])
        #expect(!first.called)
        fake.reply(0)
        #expect(first.results == [nil])
        #expect(fake.alive == [0])

        restriction.apply(allowing: ["a", "b", "c"])
        #expect(fake.activations == 2)
        #expect(fake.alive == [0, 1])
        fake.reply(1)
        #expect(fake.alive == [1])
    }

    @Test func newestRejectedClearsAll() {
        let fake = FakeAssertionBackend()
        let restriction = Restriction(backend: fake, replyTimeout: .seconds(60))
        restriction.apply(allowing: ["a"])
        fake.reply(0)
        let outcome = RestrictionOutcome()
        restriction.apply(allowing: ["a", "b"], completion: outcome.record)
        fake.reply(1, error: "denied")
        #expect(outcome.results == [.rejected("denied")])
        #expect(fake.alive.isEmpty)
        #expect(restriction.allowed == nil)
    }

    @Test func timeoutClearsAndLateReplyReleasesAgain() async {
        let fake = FakeAssertionBackend()
        let restriction = Restriction(backend: fake, replyTimeout: .milliseconds(30))
        let outcome = RestrictionOutcome()
        restriction.apply(allowing: ["a"], completion: outcome.record)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(outcome.results == [.rejected("MenuBarAgent did not answer")])
        #expect(fake.alive.isEmpty)
        // Late reply releases again (abandoned path).
        fake.reply(0, error: "late")
        #expect(fake.releaseCount(0) >= 1)
    }

    @Test func suspendAndResumeSendsLatestList() {
        let fake = FakeAssertionBackend()
        let restriction = Restriction(backend: fake, replyTimeout: .seconds(60))
        restriction.apply(allowing: ["a", "b"])
        fake.reply(0)
        #expect(restriction.suspend())
        #expect(restriction.isSuspended)
        #expect(restriction.allowed == nil)
        restriction.apply(allowing: ["a", "c"])
        let resume = RestrictionOutcome()
        restriction.resume(completion: resume.record)
        #expect(fake.activations == 2)
        #expect(fake.ids(of: 1) == ["a", "c"])
        fake.reply(1)
        #expect(resume.results == [nil])
    }

    @Test func staleGenerationReplyIgnored() {
        let fake = FakeAssertionBackend()
        let restriction = Restriction(backend: fake, replyTimeout: .seconds(60))
        restriction.apply(allowing: ["a"])
        restriction.apply(allowing: ["a", "b"])
        #expect(fake.activations == 2)
        fake.reply(0) // older pending
        #expect(fake.alive.contains(1))
        fake.reply(1)
        #expect(fake.alive == [1])
    }

    @Test func unavailableBackendNeverActivates() {
        let fake = FakeAssertionBackend()
        fake.isAvailable = false
        let restriction = Restriction(backend: fake, replyTimeout: .seconds(60))
        let outcome = RestrictionOutcome()
        restriction.apply(allowing: ["a"], completion: outcome.record)
        #expect(outcome.results == [.unavailable])
        #expect(fake.activations == 0)
    }
}
