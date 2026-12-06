import Foundation

/// Formats the Settings "版本" row string, including an optional test-build tag.
public enum AppVersionDisplay {
    public static func string(short: String, build: String, tag: String?) -> String {
        let trimmed = tag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return "\(short) (build \(build))"
        }
        return "\(short) (build \(build)) · 測試版 \(trimmed)"
    }
}
