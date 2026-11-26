import Foundation
import os

/// NSStatusBar is process-global; formal `NSStatusBarHosting` tests must take this lock.
enum StatusBarTestGate {
    private static let state = OSAllocatedUnfairLock(initialState: false)

    static func acquire() async {
        while true {
            let acquired = state.withLock { busy -> Bool in
                if busy { return false }
                busy = true
                return true
            }
            if acquired { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    static func release() {
        state.withLock { busy in
            busy = false
        }
    }
}
