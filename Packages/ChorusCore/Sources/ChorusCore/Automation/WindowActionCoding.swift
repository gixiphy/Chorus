import Foundation

/// 視窗動作的 `value` 字串編碼。`ControlRequest` 不加欄位，參數沿用這層文法。
public enum WindowActionCoding {
    public enum ArrangeLayout: Equatable, Sendable, Hashable {
        case auto
        case arrangement(WindowArrangement)
    }

    public enum ArrangeDisplay: Equatable, Sendable, Hashable {
        case builtin
        case uuid(String)
    }

    public enum ArrangePrimary: Equatable, Sendable, Hashable {
        case bundleID(String)
        case meeting
    }

    public struct ArrangeWindows: Equatable, Sendable, Hashable {
        public var layout: ArrangeLayout
        public var display: ArrangeDisplay?
        public var primary: ArrangePrimary?

        public init(
            layout: ArrangeLayout,
            display: ArrangeDisplay? = nil,
            primary: ArrangePrimary? = nil
        ) {
            self.layout = layout
            self.display = display
            self.primary = primary
        }
    }

    public enum HideApps: Equatable, Sendable, Hashable {
        /// `others`；`keep` 空＝執行時保留前景 App。
        case others(keep: [String])
        case listed([String])
    }

    public enum RestoreWindows: String, Equatable, Sendable, Hashable {
        case last
        case group
    }

    public static func parseArrange(_ raw: String?) throws(ControlError) -> ArrangeWindows {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw ControlError.badValue(
                raw ?? "",
                hint: String(localized: "arrangeWindows 需要排列名稱，例如 leftRight 或 auto")
            )
        }
        let parts = text.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let first = parts.first, !first.isEmpty else {
            throw ControlError.badValue(text, hint: String(localized: "arrangeWindows 的排列名稱不可空白"))
        }
        let layout: ArrangeLayout
        if first == "auto" {
            layout = .auto
        } else if let arrangement = WindowArrangement(rawValue: first) {
            layout = .arrangement(arrangement)
        } else {
            throw ControlError.badValue(
                first,
                hint: String(localized: "可用排列：auto、")
                    + WindowArrangement.allCases.map(\.rawValue).joined(separator: "、")
            )
        }

        var display: ArrangeDisplay?
        var primary: ArrangePrimary?
        var seen = Set<String>()
        for part in parts.dropFirst() {
            guard !part.isEmpty else {
                throw ControlError.badValue(text, hint: String(localized: "arrangeWindows 參數不可空白"))
            }
            guard let eq = part.firstIndex(of: "=") else {
                throw ControlError.badValue(part, hint: String(localized: "arrangeWindows 只接受 display 與 primary"))
            }
            let key = String(part[..<eq])
            let value = String(part[part.index(after: eq)...])
            guard !key.isEmpty, !value.isEmpty else {
                throw ControlError.badValue(part, hint: String(localized: "arrangeWindows 的鍵與值都不可空白"))
            }
            guard seen.insert(key).inserted else {
                throw ControlError.badValue(key, hint: String(localized: "arrangeWindows 參數不可重複"))
            }
            switch key {
            case "display":
                display = value == "builtin" ? .builtin : .uuid(value)
            case "primary":
                primary = value == "meeting" ? .meeting : .bundleID(value)
            default:
                throw ControlError.badValue(key, hint: String(localized: "arrangeWindows 只接受 display 與 primary"))
            }
        }
        return ArrangeWindows(layout: layout, display: display, primary: primary)
    }

    public static func encode(_ value: ArrangeWindows) -> String {
        var parts: [String] = []
        switch value.layout {
        case .auto: parts.append("auto")
        case .arrangement(let arrangement): parts.append(arrangement.rawValue)
        }
        if let display = value.display {
            switch display {
            case .builtin: parts.append("display=builtin")
            case .uuid(let uuid): parts.append("display=\(uuid)")
            }
        }
        if let primary = value.primary {
            switch primary {
            case .meeting: parts.append("primary=meeting")
            case .bundleID(let id): parts.append("primary=\(id)")
            }
        }
        return parts.joined(separator: ",")
    }

    public static func parseHide(_ raw: String?) throws(ControlError) -> HideApps {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw ControlError.badValue(
                raw ?? "",
                hint: String(localized: "hideApps 需要 others 或 bundle id 清單")
            )
        }
        if text == "others" {
            return .others(keep: [])
        }
        if text.hasPrefix("others,") {
            let rest = String(text.dropFirst("others,".count))
            guard rest.hasPrefix("keep=") else {
                throw ControlError.badValue(text, hint: String(localized: "hideApps others 只接受 keep"))
            }
            let keep = try parseBundleList(String(rest.dropFirst("keep=".count)), original: text)
            return .others(keep: keep)
        }
        if text.hasPrefix("others") {
            throw ControlError.badValue(text, hint: String(localized: "hideApps others 只接受 keep"))
        }
        return .listed(try parseBundleList(text, original: text))
    }

    public static func encode(_ value: HideApps) -> String {
        switch value {
        case .others(let keep):
            keep.isEmpty ? "others" : "others,keep=\(keep.joined(separator: "+"))"
        case .listed(let ids):
            ids.joined(separator: "+")
        }
    }

    public static func parseRestore(_ raw: String?) throws(ControlError) -> RestoreWindows {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .group }
        guard let value = RestoreWindows(rawValue: text) else {
            throw ControlError.badValue(text, hint: String(localized: "restoreWindows 只接受 last 或 group"))
        }
        return value
    }

    public static func encode(_ value: RestoreWindows) -> String {
        value.rawValue
    }

    private static func parseBundleList(_ raw: String, original: String) throws(ControlError) -> [String] {
        let ids = raw.split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !ids.isEmpty, ids.allSatisfy({ !$0.isEmpty }) else {
            throw ControlError.badValue(original, hint: String(localized: "hideApps 的 App 清單不可空白"))
        }
        return ids
    }
}
