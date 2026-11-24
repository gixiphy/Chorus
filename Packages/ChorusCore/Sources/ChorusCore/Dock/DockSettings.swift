import Foundation

public enum DockHardwareOverride: String, Codable, Sendable, Equatable, CaseIterable {
    case automatic
    case treatAsPresent
    case treatAsAbsent
}

public struct DockShortcutModifiers: Hashable, Codable, Sendable, Equatable {
    public var control: Bool
    public var option: Bool
    public var command: Bool
    public var shift: Bool

    public init(control: Bool, option: Bool, command: Bool, shift: Bool) {
        self.control = control
        self.option = option
        self.command = command
        self.shift = shift
    }

    public static let controlOption = DockShortcutModifiers(
        control: true, option: true, command: false, shift: false
    )

    public var selectedCount: Int {
        [control, option, command, shift].filter(\.self).count
    }

    public var isValidPair: Bool { selectedCount == 2 }
}

public struct DockShortcutSnapshot: Hashable, Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var pinnedIdentities: [DockAppIdentity]

    public init(version: Int = currentVersion, pinnedIdentities: [DockAppIdentity]) {
        self.version = version
        self.pinnedIdentities = pinnedIdentities
    }

    public var isSupported: Bool { version == Self.currentVersion }
}

public struct DockSettings: Hashable, Codable, Sendable, Equatable {
    public static let keyPrefix = "chorus.dock."

    public var touchBarEnabled: Bool
    public var shortcutsEnabled: Bool
    public var shortcutModifiers: DockShortcutModifiers
    public var shortcutSnapshot: DockShortcutSnapshot?
    public var includeRunningApps: Bool
    public var showHUD: Bool
    public var hardwareOverride: DockHardwareOverride

    public init(
        touchBarEnabled: Bool = false,
        shortcutsEnabled: Bool = false,
        shortcutModifiers: DockShortcutModifiers = .controlOption,
        shortcutSnapshot: DockShortcutSnapshot? = nil,
        includeRunningApps: Bool = true,
        showHUD: Bool = true,
        hardwareOverride: DockHardwareOverride = .automatic
    ) {
        self.touchBarEnabled = touchBarEnabled
        self.shortcutsEnabled = shortcutsEnabled
        self.shortcutModifiers = shortcutModifiers
        self.shortcutSnapshot = shortcutSnapshot
        self.includeRunningApps = includeRunningApps
        self.showHUD = showHUD
        self.hardwareOverride = hardwareOverride
    }

    public static let `default` = DockSettings()

    /// Shortcuts may activate only with a valid modifier pair and supported snapshot (or nil snapshot before first apply).
    public var shortcutsCanActivate: Bool {
        shortcutsEnabled && shortcutModifiers.isValidPair && (shortcutSnapshot?.isSupported ?? true)
    }
}

public enum DockSettingsCoding {
    public static let touchBarEnabledKey = DockSettings.keyPrefix + "touchBarEnabled"
    public static let shortcutsEnabledKey = DockSettings.keyPrefix + "shortcutsEnabled"
    public static let shortcutModifiersKey = DockSettings.keyPrefix + "shortcutModifiers"
    public static let shortcutSnapshotKey = DockSettings.keyPrefix + "shortcutSnapshot"
    public static let includeRunningAppsKey = DockSettings.keyPrefix + "includeRunningApps"
    public static let showHUDKey = DockSettings.keyPrefix + "showHUD"
    public static let hardwareOverrideKey = DockSettings.keyPrefix + "hardwareOverride"

    public static var allKeys: [String] {
        [
            touchBarEnabledKey,
            shortcutsEnabledKey,
            shortcutModifiersKey,
            shortcutSnapshotKey,
            includeRunningAppsKey,
            showHUDKey,
            hardwareOverrideKey,
        ]
    }

    public static func load(from defaults: UserDefaults) -> DockSettings {
        let touchBar = defaults.object(forKey: touchBarEnabledKey) as? Bool ?? false
        let shortcuts = defaults.object(forKey: shortcutsEnabledKey) as? Bool ?? false
        let includeRunning = defaults.object(forKey: includeRunningAppsKey) as? Bool ?? true
        let showHUD = defaults.object(forKey: showHUDKey) as? Bool ?? true

        let modifiers: DockShortcutModifiers
        if let data = defaults.data(forKey: shortcutModifiersKey),
           let decoded = try? JSONDecoder().decode(DockShortcutModifiers.self, from: data),
           decoded.isValidPair {
            modifiers = decoded
        } else {
            modifiers = .controlOption
        }

        let snapshot: DockShortcutSnapshot?
        if let data = defaults.data(forKey: shortcutSnapshotKey),
           let decoded = try? JSONDecoder().decode(DockShortcutSnapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = nil
        }

        let override: DockHardwareOverride
        if let raw = defaults.string(forKey: hardwareOverrideKey),
           let value = DockHardwareOverride(rawValue: raw) {
            override = value
        } else {
            override = .automatic
        }

        return DockSettings(
            touchBarEnabled: touchBar,
            shortcutsEnabled: shortcuts,
            shortcutModifiers: modifiers,
            shortcutSnapshot: snapshot,
            includeRunningApps: includeRunning,
            showHUD: showHUD,
            hardwareOverride: override
        )
    }

    public static func save(_ settings: DockSettings, to defaults: UserDefaults) {
        defaults.set(settings.touchBarEnabled, forKey: touchBarEnabledKey)
        defaults.set(settings.shortcutsEnabled, forKey: shortcutsEnabledKey)
        defaults.set(settings.includeRunningApps, forKey: includeRunningAppsKey)
        defaults.set(settings.showHUD, forKey: showHUDKey)
        defaults.set(settings.hardwareOverride.rawValue, forKey: hardwareOverrideKey)
        if let data = try? JSONEncoder().encode(settings.shortcutModifiers) {
            defaults.set(data, forKey: shortcutModifiersKey)
        }
        if let snapshot = settings.shortcutSnapshot,
           let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: shortcutSnapshotKey)
        } else {
            defaults.removeObject(forKey: shortcutSnapshotKey)
        }
    }
}
