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
}
