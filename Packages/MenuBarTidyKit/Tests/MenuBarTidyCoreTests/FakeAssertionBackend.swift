import Foundation
@testable import MenuBarTidyKit

@MainActor
final class FakeAssertionBackend: AssertionBackend {
    var isAvailable = true
    var refuseActivation = false
    private var tokens: [Token] = []
    private var replies: [Int: @Sendable (String?) -> Void] = [:]
    private var released: [Int: Int] = [:]

    final class Token {
        let id: Int
        let ids: [String]
        init(id: Int, ids: [String]) {
            self.id = id
            self.ids = ids
        }
    }

    func activate(allowing bundleIDs: [String], reply: @escaping @Sendable (String?) -> Void) -> AnyObject? {
        if refuseActivation { return nil }
        let token = Token(id: tokens.count, ids: bundleIDs)
        tokens.append(token)
        replies[token.id] = reply
        return token
    }

    func invalidate(_ assertion: AnyObject?) {
        guard let token = assertion as? Token else { return }
        released[token.id, default: 0] += 1
    }

    func reply(_ index: Int, error: String? = nil) {
        replies.removeValue(forKey: index)?(error)
    }

    var activations: Int { tokens.count }
    func ids(of index: Int) -> [String] { tokens[index].ids }
    func releaseCount(_ index: Int) -> Int { released[index, default: 0] }
    var alive: Set<Int> { Set(tokens.map(\.id)).subtracting(released.keys) }
}

@MainActor
final class RestrictionOutcome {
    private(set) var results: [Restriction.Failure?] = []
    var called: Bool { !results.isEmpty }
    func record(_ failure: Restriction.Failure?) { results.append(failure) }
}
