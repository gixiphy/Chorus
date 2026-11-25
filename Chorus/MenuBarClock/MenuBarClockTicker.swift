import Foundation

@MainActor
protocol MenuBarClockClock: AnyObject {
    func now() -> Date
    func sleep(until date: Date) async throws
}

@MainActor
final class SystemMenuBarClockClock: MenuBarClockClock {
    func now() -> Date { Date() }

    func sleep(until date: Date) async throws {
        let delay = date.timeIntervalSince(Date())
        guard delay > 0 else { return }
        try await Task.sleep(for: .seconds(delay))
    }
}

/// Test clock: advance manually; sleep waits until `now` reaches the deadline.
@MainActor
final class ManualMenuBarClockClock: MenuBarClockClock {
    private(set) var current: Date
    private var waiters: [CheckedContinuation<Void, any Error>] = []

    init(now: Date) {
        self.current = now
    }

    func now() -> Date { current }

    func advance(to date: Date) {
        current = date
        resumeWaiters()
    }

    /// Move `now` without waking sleepers — used to assert wake-notification refresh.
    func setNowSilently(_ date: Date) {
        current = date
    }

    func sleep(until date: Date) async throws {
        if current >= date { return }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            if current >= date {
                cont.resume()
            } else {
                waiters.append(cont)
            }
        }
        try Task.checkCancellation()
        if current < date {
            try await sleep(until: date)
        }
    }

    private func resumeWaiters() {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}
