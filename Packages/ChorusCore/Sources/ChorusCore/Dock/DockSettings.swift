import Foundation

public enum DockHardwareOverride: String, Codable, Sendable, Equatable, CaseIterable {
    case automatic
    case treatAsPresent
    case treatAsAbsent
}

public struct DockSettings: Hashable, Codable, Sendable, Equatable {
    public static let keyPrefix = "chorus.dock."

    public var touchBarEnabled: Bool
    public var includeRunningApps: Bool
    public var hardwareOverride: DockHardwareOverride
    /// Menu-bar Touch Bar status item (3rd item). Default true when key missing.
    public var statusItemEnabled: Bool
    /// Hotkey Dock overlay. Default true when key missing (no TCC on carbon path).
    public var overlayEnabled: Bool
    public var overlayHotKey: KeyChord

    public init(
        touchBarEnabled: Bool = false,
        includeRunningApps: Bool = true,
        hardwareOverride: DockHardwareOverride = .automatic,
        statusItemEnabled: Bool = true,
        overlayEnabled: Bool = true,
        overlayHotKey: KeyChord = DockOverlayHotKeyPolicy.defaultChord
    ) {
        self.touchBarEnabled = touchBarEnabled
        self.includeRunningApps = includeRunningApps
        self.hardwareOverride = hardwareOverride
        self.statusItemEnabled = statusItemEnabled
        self.overlayEnabled = overlayEnabled
        self.overlayHotKey = overlayHotKey
    }

    public static let `default` = DockSettings()

    private enum CodingKeys: String, CodingKey {
        case touchBarEnabled, includeRunningApps, hardwareOverride, statusItemEnabled
        case overlayEnabled, overlayHotKey
        // Legacy keys — ignored on decode (media-key capture removed in b148).
        case overlayCapturesMediaKeys
        case shortcutsEnabled, shortcutModifiers, shortcutSnapshot, showHUD
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        touchBarEnabled = try container.decodeIfPresent(Bool.self, forKey: .touchBarEnabled) ?? false
        includeRunningApps = try container.decodeIfPresent(Bool.self, forKey: .includeRunningApps) ?? true
        hardwareOverride = try container.decodeIfPresent(
            DockHardwareOverride.self, forKey: .hardwareOverride
        ) ?? .automatic
        statusItemEnabled = try container.decodeIfPresent(Bool.self, forKey: .statusItemEnabled) ?? true
        overlayEnabled = try container.decodeIfPresent(Bool.self, forKey: .overlayEnabled) ?? true
        if let chord = try container.decodeIfPresent(KeyChord.self, forKey: .overlayHotKey),
           DockOverlayHotKeyPolicy.validate(chord) == .ok {
            overlayHotKey = chord
        } else {
            overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        }
        // Intentionally ignore legacy media-key and keyboard-fallback keys.
        _ = try container.decodeIfPresent(Bool.self, forKey: .overlayCapturesMediaKeys)
        _ = try container.decodeIfPresent(Bool.self, forKey: .shortcutsEnabled)
        _ = try container.decodeIfPresent(Bool.self, forKey: .showHUD)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(touchBarEnabled, forKey: .touchBarEnabled)
        try container.encode(includeRunningApps, forKey: .includeRunningApps)
        try container.encode(hardwareOverride, forKey: .hardwareOverride)
        try container.encode(statusItemEnabled, forKey: .statusItemEnabled)
        try container.encode(overlayEnabled, forKey: .overlayEnabled)
        try container.encode(overlayHotKey, forKey: .overlayHotKey)
    }
}

public enum DockSettingsCoding {
    public static let touchBarEnabledKey = DockSettings.keyPrefix + "touchBarEnabled"
    public static let includeRunningAppsKey = DockSettings.keyPrefix + "includeRunningApps"
    public static let hardwareOverrideKey = DockSettings.keyPrefix + "hardwareOverride"
    public static let statusItemEnabledKey = DockSettings.keyPrefix + "statusItemEnabled"
    public static let overlayEnabledKey = DockSettings.keyPrefix + "overlayEnabled"
    public static let overlayHotKeyKey = DockSettings.keyPrefix + "overlayHotKey"
    /// Legacy media-key capture (removed in b148).
    public static let overlayCapturesMediaKeysKey = DockSettings.keyPrefix + "overlayCapturesMediaKeys"
    public static let overlayMediaKeysRemovedKey = DockSettings.keyPrefix + "overlayMediaKeysRemoved"

    /// Legacy keyboard-fallback keys removed in b147.
    public static let shortcutsEnabledKey = DockSettings.keyPrefix + "shortcutsEnabled"
    public static let shortcutModifiersKey = DockSettings.keyPrefix + "shortcutModifiers"
    public static let shortcutSnapshotKey = DockSettings.keyPrefix + "shortcutSnapshot"
    public static let showHUDKey = DockSettings.keyPrefix + "showHUD"
    public static let keyboardFallbackRemovedKey = DockSettings.keyPrefix + "keyboardFallbackRemoved"

    public static var allKeys: [String] {
        [
            touchBarEnabledKey,
            includeRunningAppsKey,
            hardwareOverrideKey,
            statusItemEnabledKey,
            overlayEnabledKey,
            overlayHotKeyKey,
        ]
    }

    public static func load(from defaults: UserDefaults) -> DockSettings {
        let touchBar = defaults.object(forKey: touchBarEnabledKey) as? Bool ?? false
        let includeRunning = defaults.object(forKey: includeRunningAppsKey) as? Bool ?? true
        let statusItem = defaults.object(forKey: statusItemEnabledKey) as? Bool ?? true
        let overlayEnabled = defaults.object(forKey: overlayEnabledKey) as? Bool ?? true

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
           DockOverlayHotKeyPolicy.validate(decoded) == .ok {
            overlayHotKey = decoded
        } else {
            overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        }

        return DockSettings(
            touchBarEnabled: touchBar,
            includeRunningApps: includeRunning,
            hardwareOverride: override,
            statusItemEnabled: statusItem,
            overlayEnabled: overlayEnabled,
            overlayHotKey: overlayHotKey
        )
    }

    public static func save(_ settings: DockSettings, to defaults: UserDefaults) {
        defaults.set(settings.touchBarEnabled, forKey: touchBarEnabledKey)
        defaults.set(settings.includeRunningApps, forKey: includeRunningAppsKey)
        defaults.set(settings.hardwareOverride.rawValue, forKey: hardwareOverrideKey)
        defaults.set(settings.statusItemEnabled, forKey: statusItemEnabledKey)
        defaults.set(settings.overlayEnabled, forKey: overlayEnabledKey)
        if let data = try? JSONEncoder().encode(settings.overlayHotKey) {
            defaults.set(data, forKey: overlayHotKeyKey)
        }
    }

    /// One-shot cleanup of legacy keyboard-fallback defaults (b147).
    public static func clearLegacyKeyboardFallbackKeys(from defaults: UserDefaults) {
        if defaults.object(forKey: keyboardFallbackRemovedKey) as? Bool == true { return }
        defaults.removeObject(forKey: shortcutsEnabledKey)
        defaults.removeObject(forKey: shortcutModifiersKey)
        defaults.removeObject(forKey: shortcutSnapshotKey)
        defaults.removeObject(forKey: showHUDKey)
        defaults.set(true, forKey: keyboardFallbackRemovedKey)
    }

    /// One-shot cleanup of legacy media-key capture defaults (b148).
    public static func clearLegacyOverlayMediaKeys(from defaults: UserDefaults) {
        if defaults.object(forKey: overlayMediaKeysRemovedKey) as? Bool == true { return }
        defaults.removeObject(forKey: overlayCapturesMediaKeysKey)
        defaults.set(true, forKey: overlayMediaKeysRemovedKey)
    }
}
