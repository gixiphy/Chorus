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

    /// Drop `#if DEBUG` / `#if DEBUG || …` bodies (and their `#else`) so Release-path
    /// string locks ignore test-only NSViewRepresentable helpers.
    static func withoutDebugBlocks(_ source: String) -> String {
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
                if ch == "\"" { inString = false }
                i = next
                continue
            }
            if ch == "\"" {
                inString = true
                result.append(ch)
                i = next
                continue
            }
            if ch == "#", let directive = matchDirective(in: source, at: i),
               directive.name == "if",
               directive.condition == "DEBUG"
                || directive.condition.hasPrefix("DEBUG ")
                || directive.condition.contains(" DEBUG")
            {
                // Skip the DEBUG branch; keep `#else` body if present.
                var depth = 1
                var i2 = directive.bodyStart
                var keptElse = ""
                var inElse = false
                var inStr = false
                while i2 < source.endIndex, depth > 0 {
                    let c = source[i2]
                    let n = source.index(after: i2)
                    if inStr {
                        if inElse { keptElse.append(c) }
                        if c == "\\" && n < source.endIndex {
                            if inElse { keptElse.append(source[n]) }
                            i2 = source.index(after: n)
                            continue
                        }
                        if c == "\"" { inStr = false }
                        i2 = n
                        continue
                    }
                    if c == "\"" {
                        inStr = true
                        if inElse { keptElse.append(c) }
                        i2 = n
                        continue
                    }
                    if c == "#", let inner = matchDirective(in: source, at: i2) {
                        switch inner.name {
                        case "if":
                            depth += 1
                            if inElse { keptElse.append(contentsOf: source[i2..<inner.bodyStart]) }
                            i2 = inner.bodyStart
                            continue
                        case "else" where depth == 1:
                            inElse = true
                            i2 = inner.bodyStart
                            continue
                        case "elseif" where depth == 1:
                            inElse = false
                            i2 = inner.bodyStart
                            continue
                        case "endif":
                            depth -= 1
                            if depth == 0 {
                                i2 = inner.bodyStart
                                continue
                            }
                            if inElse { keptElse.append(contentsOf: source[i2..<inner.bodyStart]) }
                            i2 = inner.bodyStart
                            continue
                        default:
                            break
                        }
                    }
                    if inElse { keptElse.append(c) }
                    i2 = n
                }
                result.append(keptElse)
                i = i2
                continue
            }
            result.append(ch)
            i = next
        }
        return result
    }

    /// Comment-stripped source as compiled for macOS: drop regions that are inactive
    /// on macOS (`os(iOS)`, `os(Linux)`, `os(iOS) || os(tvOS)`, any unrecognized
    /// `os(...)`, etc.) so a modifier that would not compile in cannot satisfy wiring.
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
    /// Non-`os(...)` `#if` shapes (e.g. `DEBUG`) keep every branch's body so real
    /// macOS code is never dropped by accident. Every `os(...)` form — including
    /// unrecognized platforms and `||` / `&&` combinations — is evaluated for macOS.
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
        // Non-os shapes (DEBUG, canImport, …) → keep all bodies.
        // Evaluable os(...) trees (including unknown platforms / || / &&) → pick.
        let allEvaluable = branches.allSatisfy { branch in
            guard let condition = branch.condition else { return true }
            return platformConditionValue(condition, assumeMacOS: assumeMacOS) != nil
        }
        if !allEvaluable {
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

    /// `true`/`false` for `os(…)` / `!os(…)` / `||` / `&&` trees; `nil` if the
    /// condition is not an os()-only shape (e.g. `DEBUG`). Unrecognized platforms
    /// evaluate as inactive on macOS — they must not leave the branch body behind.
    private static func platformConditionValue(
        _ raw: String,
        assumeMacOS: Bool
    ) -> Bool? {
        var condition = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while condition.hasPrefix("("),
              condition.hasSuffix(")"),
              isBalancedParentheses(String(condition.dropFirst().dropLast()))
        {
            condition = String(condition.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let orParts = splitTopLevel(condition, separator: "||"), orParts.count > 1 {
            var values: [Bool] = []
            for part in orParts {
                guard let value = platformConditionValue(part, assumeMacOS: assumeMacOS) else {
                    return nil
                }
                values.append(value)
            }
            return values.contains(true)
        }

        if let andParts = splitTopLevel(condition, separator: "&&"), andParts.count > 1 {
            var values: [Bool] = []
            for part in andParts {
                guard let value = platformConditionValue(part, assumeMacOS: assumeMacOS) else {
                    return nil
                }
                values.append(value)
            }
            return values.allSatisfy(\.self)
        }

        if condition.hasPrefix("!") {
            guard let inner = platformConditionValue(
                String(condition.dropFirst()).trimmingCharacters(in: .whitespaces),
                assumeMacOS: assumeMacOS
            ) else { return nil }
            return !inner
        }

        guard condition.hasPrefix("os("), condition.hasSuffix(")") else { return nil }
        let platform = String(
            condition.dropFirst(3).dropLast()
        ).trimmingCharacters(in: .whitespaces)
        guard !platform.isEmpty,
              !platform.contains("("),
              !platform.contains(")"),
              platform.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else { return nil }

        // Only os(macOS) is active when compiling for macOS. Every other os(...) —
        // iOS/tvOS/watchOS/visionOS/Linux and any unrecognized name — is inactive.
        if platform == "macOS" {
            return assumeMacOS
        }
        return !assumeMacOS
    }

    /// Split `text` on `separator` only at parenthesis depth 0.
    private static func splitTopLevel(
        _ text: String,
        separator: String
    ) -> [String]? {
        guard text.contains(separator) else { return [text] }
        var parts: [String] = []
        var depth = 0
        var current = ""
        var i = text.startIndex
        while i < text.endIndex {
            if text[i] == "(" {
                depth += 1
                current.append(text[i])
                i = text.index(after: i)
                continue
            }
            if text[i] == ")" {
                depth = max(0, depth - 1)
                current.append(text[i])
                i = text.index(after: i)
                continue
            }
            if depth == 0,
               text[i...].hasPrefix(separator)
            {
                parts.append(current)
                current = ""
                i = text.index(i, offsetBy: separator.count)
                continue
            }
            current.append(text[i])
            i = text.index(after: i)
        }
        parts.append(current)
        return parts.count > 1 ? parts : [text]
    }

    private static func isBalancedParentheses(_ text: String) -> Bool {
        var depth = 0
        for ch in text {
            if ch == "(" { depth += 1 }
            if ch == ")" {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0
    }
}
