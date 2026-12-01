import Foundation
import Testing
@testable import MenuBarTidyKit

@Suite("RestrictionKeeper", .serialized)
@MainActor
struct RestrictionKeeperTests {
    @Test func retriesThenGivesUp() async {
        var attempts = 0
        let policy = RestrictionKeeper.Policy(
            firstDelay: [
                .failed: .milliseconds(5),
                .agentRestarted: .milliseconds(5),
                .woke: .milliseconds(5),
                .sessionActivated: .milliseconds(5),
            ],
            maxAttempts: 4
        )
        let keeper = RestrictionKeeper(
            policy: policy,
            isWanted: { true },
            resend: { done in
                attempts += 1
                done(false)
            }
        )
        keeper.trigger(.failed)
        for _ in 0..<40 where keeper.lastOutcome == nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(attempts == 4)
        #expect(keeper.lastOutcome == .gaveUp(.failed, attempts: 4))
    }

    @Test func restoresOnSuccess() async {
        var attempts = 0
        let policy = RestrictionKeeper.Policy(
            firstDelay: [
                .agentRestarted: .milliseconds(5),
                .failed: .milliseconds(5),
                .woke: .milliseconds(5),
                .sessionActivated: .milliseconds(5),
            ],
            maxAttempts: 4
        )
        let keeper = RestrictionKeeper(
            policy: policy,
            isWanted: { true },
            resend: { done in
                attempts += 1
                done(attempts >= 2)
            }
        )
        keeper.trigger(.agentRestarted)
        for _ in 0..<40 where keeper.lastOutcome == nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(attempts == 2)
        #expect(keeper.lastOutcome == .restored(.agentRestarted, attempt: 2))
    }
}
