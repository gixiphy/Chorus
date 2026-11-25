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
    /// Menu-bar Touch Bar status item (3rd item). Default true when key missing.
    public var statusItemEnabled: Bool
    /// Hotkey Dock overlay. Default true when key missing (no TCC on carbon path).
    public var overlayEnabled: Bool
    public var overlayHotKey: KeyChord
    public var overlayCapturesMediaKeys: Bool

    public init(
        touchBarEnabled: Bool = false,
        shortcutsEnabled: Bool = false,
        shortcutModifiers: DockShortcutModifiers = .controlOption,
        shortcutSnapshot: DockShortcutSnapshot? = nil,
        includeRunningApps: Bool = true,
        showHUD: Bool = true,
        hardwareOverride: DockHardwareOverride = .automatic,
        statusItemEnabled: Bool = true,
        overlayEnabled: Bool = true,
        overlayHotKey: KeyChord = DockOverlayHotKeyPolicy.defaultChord,
        overlayCapturesMediaKeys: Bool = false
    ) {
        self.touchBarEnabled = touchBarEnabled
        self.shortcutsEnabled = shortcutsEnabled
        self.shortcutModifiers = shortcutModifiers
        self.shortcutSnapshot = shortcutSnapshot
        self.includeRunningApps = includeRunningApps
        self.showHUD = showHUD
        self.hardwareOverride = hardwareOverride
        self.statusItemEnabled = statusItemEnabled
        self.overlayEnabled = overlayEnabled
        self.overlayHotKey = overlayHotKey
        self.overlayCapturesMediaKeys = overlayCapturesMediaKeys
    }

    public static let `default` = DockSettings()

    /// Shortcuts may activate only with a valid modifier pair and supported snapshot (or nil snapshot before first apply).
    public var shortcutsCanActivate: Bool {
        shortcutsEnabled && shortcutModifiers.isValidPair && (shortcutSnapshot?.isSupported ?? true)
    }

    public var overlayKeyRoute: DockOverlayKeyRoute {
        overlayCapturesMediaKeys ? .carbonPlusMediaKeyTap : .carbonHotKeys
    }

    private enum CodingKeys: String, CodingKey {
        case touchBarEnabled, shortcutsEnabled, shortcutModifiers, shortcutSnapshot
        case includeRunningApps, showHUD, hardwareOverride, statusItemEnabled
        case overlayEnabled, overlayHotKey, overlayCapturesMediaKeys
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        touchBarEnabled = try container.decodeIfPresent(Bool.self, forKey: .touchBarEnabled) ?? false
        shortcutsEnabled = try container.decodeIfPresent(Bool.self, forKey: .shortcutsEnabled) ?? false
        shortcutModifiers = try container.decodeIfPresent(
            DockShortcutModifiers.self, forKey: .shortcutModifiers
        ) ?? .controlOption
        shortcutSnapshot = try container.decodeIfPresent(
            DockShortcutSnapshot.self, forKey: .shortcutSnapshot
        )
        includeRunningApps = try container.decodeIfPresent(Bool.self, forKey: .includeRunningApps) ?? true
        showHUD = try container.decodeIfPresent(Bool.self, forKey: .showHUD) ?? true
        hardwareOverride = try container.decodeIfPresent(
            DockHardwareOverride.self, forKey: .hardwareOverride
        ) ?? .automatic
        statusItemEnabled = try container.decodeIfPresent(Bool.self, forKey: .statusItemEnabled) ?? true
        overlayEnabled = try container.decodeIfPresent(Bool.self, forKey: .overlayEnabled) ?? true
        if let chord = try container.decodeIfPresent(KeyChord.self, forKey: .overlayHotKey),
           DockOverlayHotKeyPolicy.validate(
               chord,
               dockShortcutModifiers: shortcutModifiers
           ) == .ok {
            overlayHotKey = chord
        } else {
            overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        }
        overlayCapturesMediaKeys = try container.decodeIfPresent(
            Bool.self, forKey: .overlayCapturesMediaKeys
        ) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(touchBarEnabled, forKey: .touchBarEnabled)
        try container.encode(shortcutsEnabled, forKey: .shortcutsEnabled)
        try container.encode(shortcutModifiers, forKey: .shortcutModifiers)
        try container.encodeIfPresent(shortcutSnapshot, forKey: .shortcutSnapshot)
        try container.encode(includeRunningApps, forKey: .includeRunningApps)
        try container.encode(showHUD, forKey: .showHUD)
        try container.encode(hardwareOverride, forKey: .hardwareOverride)
        try container.encode(statusItemEnabled, forKey: .statusItemEnabled)
        try container.encode(overlayEnabled, forKey: .overlayEnabled)
        try container.encode(overlayHotKey, forKey: .overlayHotKey)
        try container.encode(overlayCapturesMediaKeys, forKey: .overlayCapturesMediaKeys)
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
    public static let statusItemEnabledKey = DockSettings.keyPrefix + "statusItemEnabled"
    public static let overlayEnabledKey = DockSettings.keyPrefix + "overlayEnabled"
    public static let overlayHotKeyKey = DockSettings.keyPrefix + "overlayHotKey"
    public static let overlayCapturesMediaKeysKey = DockSettings.keyPrefix + "overlayCapturesMediaKeys"

    public static var allKeys: [String] {
        [
            touchBarEnabledKey,
            shortcutsEnabledKey,
            shortcutModifiersKey,
            shortcutSnapshotKey,
            includeRunningAppsKey,
            showHUDKey,
            hardwareOverrideKey,
            statusItemEnabledKey,
            overlayEnabledKey,
            overlayHotKeyKey,
            overlayCapturesMediaKeysKey,
        ]
    }

    public static func load(from defaults: UserDefaults) -> DockSettings {
        let touchBar = defaults.object(forKey: touchBarEnabledKey) as? Bool ?? false
        let shortcuts = defaults.object(forKey: shortcutsEnabledKey) as? Bool ?? false
        let includeRunning = defaults.object(forKey: includeRunningAppsKey) as? Bool ?? true
        let showHUD = defaults.object(forKey: showHUDKey) as? Bool ?? true
        let statusItem = defaults.object(forKey: statusItemEnabledKey) as? Bool ?? true
        let overlayEnabled = defaults.object(forKey: overlayEnabledKey) as? Bool ?? true
        let overlayCapturesMediaKeys =
            defaults.object(forKey: overlayCapturesMediaKeysKey) as? Bool ?? false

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

        let overlayHotKey: KeyChord
        if let data = defaults.data(forKey: overlayHotKeyKey),
           let decoded = try? JSONDecoder().decode(KeyChord.self, from: data),
           DockOverlayHotKeyPolicy.validate(
               decoded,
               dockShortcutModifiers: modifiers
           ) == .ok {
            overlayHotKey = decoded
        } else {
            overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        }

        return DockSettings(
            touchBarEnabled: touchBar,
            shortcutsEnabled: shortcuts,
            shortcutModifiers: modifiers,
            shortcutSnapshot: snapshot,
            includeRunningApps: includeRunning,
            showHUD: showHUD,
            hardwareOverride: override,
            statusItemEnabled: statusItem,
            overlayEnabled: overlayEnabled,
            overlayHotKey: overlayHotKey,
            overlayCapturesMediaKeys: overlayCapturesMediaKeys
        )
    }

    public static func save(_ settings: DockSettings, to defaults: UserDefaults) {
        defaults.set(settings.touchBarEnabled, forKey: touchBarEnabledKey)
        defaults.set(settings.shortcutsEnabled, forKey: shortcutsEnabledKey)
        defaults.set(settings.includeRunningApps, forKey: includeRunningAppsKey)
        defaults.set(settings.showHUD, forKey: showHUDKey)
        defaults.set(settings.hardwareOverride.rawValue, forKey: hardwareOverrideKey)
        defaults.set(settings.statusItemEnabled, forKey: statusItemEnabledKey)
        defaults.set(settings.overlayEnabled, forKey: overlayEnabledKey)
        defaults.set(settings.overlayCapturesMediaKeys, forKey: overlayCapturesMediaKeysKey)
        if let data = try? JSONEncoder().encode(settings.shortcutModifiers) {
            defaults.set(data, forKey: shortcutModifiersKey)
        }
        if let snapshot = settings.shortcutSnapshot,
           let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: shortcutSnapshotKey)
        } else {
            defaults.removeObject(forKey: shortcutSnapshotKey)
        }
        if let data = try? JSONEncoder().encode(settings.overlayHotKey) {
            defaults.set(data, forKey: overlayHotKeyKey)
        }
    }
}
