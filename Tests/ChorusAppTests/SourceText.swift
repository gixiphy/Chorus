import Foundation

/// Active Swift source for string locks — strip `//` and `/* */` so commented-out
/// formal wires cannot satisfy positive assertions, and commented leftovers cannot
/// hide a bare replacement.
enum SourceText {
    static func withoutComments(_ source: String) -> String {
        var result = ""
        result.reserveCapacity(source.count)
        var i = source.startIndex
        var inString = false
        var stringDelim: Character = "\""
        while i < source.endIndex {
            let ch = source[i]
            let next = source.index(after: i)

            if inString {
                result.append(ch)
                if ch == "\\" && next < source.endIndex {
                    result.append(source[next])
                    i = source.index(after: next)
                    continue
                }
                if ch == stringDelim {
                    inString = false
                }
                i = next
                continue
            }

            if ch == "\"" || ch == "#" && next < source.endIndex && source[next] == "\"" {
                // Treat #"..."# roughly as a string start for stripping purposes.
                inString = true
                stringDelim = "\""
                result.append(ch)
                i = next
                continue
            }

            if ch == "/", next < source.endIndex, source[next] == "/" {
                // Line comment — skip through newline, keep the newline.
                i = next
                while i < source.endIndex, source[i] != "\n" {
                    i = source.index(after: i)
                }
                continue
            }

            if ch == "/", next < source.endIndex, source[next] == "*" {
                // Nested /* */ — depth must reach 0; an inner */ must not
                // resume code mode while an outer block is still open.
                var depth = 1
                i = source.index(after: next)
                while i < source.endIndex, depth > 0 {
                    let c = source[i]
                    let n = source.index(after: i)
                    if c == "/", n < source.endIndex, source[n] == "*" {
                        depth += 1
                        i = source.index(after: n)
                        continue
                    }
                    if c == "*", n < source.endIndex, source[n] == "/" {
                        depth -= 1
                        i = source.index(after: n)
                        continue
                    }
                    i = n
                }
                continue
            }

            result.append(ch)
            i = next
        }
        return result
    }

    /// Collapse whitespace so multi-line `MenuBarLabel()\n.environment(...)` matches.
    static func compact(_ source: String) -> String {
        withoutComments(source)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
    }

    /// Comment-stripped source as compiled for macOS: drop `#if os(iOS)` (and other
    /// non-macOS) regions so a modifier wrapped only for iOS cannot satisfy wiring asserts.
    static func activeOnMacOS(_ source: String) -> String {
        stripInactivePlatformConditionals(withoutComments(source), assumeMacOS: true)
    }

    static func load(repoRelative path: String, fromFile filePath: String = #filePath) throws -> String {
        let repoRoot = URL(fileURLWithPath: filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repoRoot.appendingPathComponent(path),
            encoding: .utf8
        )
    }

    /// Keeps only branches that are active when the compilation target is macOS.
    /// Unknown/`#if` shapes keep every branch's body (directives removed) so real
    /// macOS code is never dropped by accident.
    static func stripInactivePlatformConditionals(
        _ source: String,
        assumeMacOS: Bool
    ) -> String {
        var result = ""
        result.reserveCapacity(source.count)
        var i = source.startIndex
        var inString = false

        while i < source.endIndex {
            let ch = source[i]
            let next = source.index(after: i)

            if inString {
                result.append(ch)
                if ch == "\\" && next < source.endIndex {
                    result.append(source[next])
                    i = source.index(after: next)
                    continue
                }
                if ch == "\"" {
                    inString = false
                }
                i = next
                continue
            }

            if ch == "\"" {
                inString = true
                result.append(ch)
                i = next
                continue
            }

            if ch == "#", let directive = matchDirective(in: source, at: i) {
                switch directive.name {
                case "if":
                    let (emitted, advanced) = emitPlatformConditional(
                        in: source,
                        at: directive.bodyStart,
                        firstCondition: directive.condition,
                        assumeMacOS: assumeMacOS
                    )
                    result.append(emitted)
                    i = advanced
                    continue
                case "elseif", "else", "endif":
                    // Orphan directive — drop the marker, keep scanning.
                    i = directive.bodyStart
                    continue
                default:
                    break
                }
            }

            result.append(ch)
            i = next
        }
        return result
    }

    private struct DirectiveMatch {
        var name: String
        var condition: String
        /// Index just past the end of the directive line (after newline if present).
        var bodyStart: String.Index
    }

    private static func matchDirective(
        in source: String,
        at hash: String.Index
    ) -> DirectiveMatch? {
        guard source[hash] == "#" else { return nil }
        var i = source.index(after: hash)
        while i < source.endIndex, source[i].isWhitespace, source[i] != "\n" {
            i = source.index(after: i)
        }
        let nameStart = i
        while i < source.endIndex, source[i].isLetter {
            i = source.index(after: i)
        }
        guard nameStart < i else { return nil }
        let name = String(source[nameStart..<i])
        guard ["if", "elseif", "else", "endif"].contains(name) else { return nil }

        while i < source.endIndex, source[i] == " " || source[i] == "\t" {
            i = source.index(after: i)
        }
        let condStart = i
        while i < source.endIndex, source[i] != "\n" {
            i = source.index(after: i)
        }
        let condition = String(source[condStart..<i])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if i < source.endIndex, source[i] == "\n" {
            i = source.index(after: i)
        }
        return DirectiveMatch(name: name, condition: condition, bodyStart: i)
    }

    /// Parse one `#if` … `#endif` tree and emit the macOS-active body.
    private static func emitPlatformConditional(
        in source: String,
        at start: String.Index,
        firstCondition: String,
        assumeMacOS: Bool
    ) -> (String, String.Index) {
        typealias Branch = (condition: String?, body: String)
        var branches: [Branch] = []
        var currentCondition: String? = firstCondition
        var body = ""
        var i = start
        var inString = false

        func flush() {
            branches.append((currentCondition, body))
            body = ""
        }

        while i < source.endIndex {
            let ch = source[i]
            let next = source.index(after: i)

            if inString {
                body.append(ch)
                if ch == "\\" && next < source.endIndex {
                    body.append(source[next])
                    i = source.index(after: next)
                    continue
                }
                if ch == "\"" {
                    inString = false
                }
                i = next
                continue
            }

            if ch == "\"" {
                inString = true
                body.append(ch)
                i = next
                continue
            }

            if ch == "#", let directive = matchDirective(in: source, at: i) {
                switch directive.name {
                case "if":
                    // Nested — recursively strip so inner `#if os(iOS)` cannot leak.
                    let (nested, advanced) = emitPlatformConditional(
                        in: source,
                        at: directive.bodyStart,
                        firstCondition: directive.condition,
                        assumeMacOS: assumeMacOS
                    )
                    body.append(nested)
                    i = advanced
                    continue
                case "elseif":
                    flush()
                    currentCondition = directive.condition
                    i = directive.bodyStart
                    continue
                case "else":
                    flush()
                    currentCondition = nil // unconditional else
                    i = directive.bodyStart
                    continue
                case "endif":
                    flush()
                    i = directive.bodyStart
                    return (pickMacOSBranches(branches, assumeMacOS: assumeMacOS), i)
                default:
                    break
                }
            }

            body.append(ch)
            i = next
        }

        flush()
        return (pickMacOSBranches(branches, assumeMacOS: assumeMacOS), i)
    }

    private static func pickMacOSBranches(
        _ branches: [(condition: String?, body: String)],
        assumeMacOS: Bool
    ) -> String {
        // If any condition is not a simple os()/!os() platform check, keep all bodies.
        let allSimple = branches.allSatisfy { branch in
            guard let condition = branch.condition else { return true }
            return platformConditionValue(condition, assumeMacOS: assumeMacOS) != nil
        }
        if !allSimple {
            return branches.map(\.body).joined()
        }

        for branch in branches {
            if let condition = branch.condition {
                if platformConditionValue(condition, assumeMacOS: assumeMacOS) == true {
                    return branch.body
                }
            } else {
                // `#else` — active only when no prior branch matched.
                return branch.body
            }
        }
        return ""
    }

    /// `true`/`false` for simple `os(…)` / `!os(…)` forms; `nil` if unknown.
    private static func platformConditionValue(
        _ raw: String,
        assumeMacOS: Bool
    ) -> Bool? {
        let condition = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if condition.hasPrefix("!"),
           let inner = platformConditionValue(
            String(condition.dropFirst()).trimmingCharacters(in: .whitespaces),
            assumeMacOS: assumeMacOS
           )
        {
            return !inner
        }
        // Single os(Platform) token only — no || / && (those stay unknown).
        guard condition.hasPrefix("os("),
              condition.hasSuffix(")"),
              !condition.contains("||"),
              !condition.contains("&&")
        else { return nil }
        let platform = String(
            condition.dropFirst(3).dropLast()
        ).trimmingCharacters(in: .whitespaces)
        switch platform {
        case "macOS":
            return assumeMacOS
        case "iOS", "tvOS", "watchOS", "visionOS":
            return !assumeMacOS
        default:
            return nil
        }
    }
}
