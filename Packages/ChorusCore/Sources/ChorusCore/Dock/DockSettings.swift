import Foundation

public struct DockSettings: Hashable, Codable, Sendable, Equatable {
    public static let keyPrefix = "chorus.dock."

    /// Allowed overlay auto-dismiss durations (seconds). Fi: dropdown 3 / 5 / 8 / 10.
    public static let allowedDismissSeconds: [Int] = [3, 5, 8, 10]
    public static let defaultDismissSeconds: Int = 3

    /// Hotkey Dock overlay. Default true when key missing (no TCC on carbon path).
    public var overlayEnabled: Bool
    public var overlayHotKey: KeyChord
    /// Menu-bar Dock icon that opens the same overlay as the hotkey. Default on when key missing.
    public var menuBarIconEnabled: Bool
    /// Seconds before the overlay auto-closes. Default 3; only values in `allowedDismissSeconds`.
    public var overlayDismissSeconds: Int

    public init(
        overlayEnabled: Bool = true,
        overlayHotKey: KeyChord = DockOverlayHotKeyPolicy.defaultChord,
        menuBarIconEnabled: Bool = true,
        overlayDismissSeconds: Int = DockSettings.defaultDismissSeconds
    ) {
        self.overlayEnabled = overlayEnabled
        self.overlayHotKey = overlayHotKey
        self.menuBarIconEnabled = menuBarIconEnabled
        self.overlayDismissSeconds = Self.sanitizeDismissSeconds(overlayDismissSeconds)
    }

    public static let `default` = DockSettings()

    public static func sanitizeDismissSeconds(_ value: Int) -> Int {
        allowedDismissSeconds.contains(value) ? value : defaultDismissSeconds
    }

    public var overlayDismissDuration: Duration {
        .seconds(overlayDismissSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case overlayEnabled, overlayHotKey, menuBarIconEnabled, overlayDismissSeconds
        // Legacy keys — ignored on decode (Touch Bar removed in b150).
        case touchBarEnabled, includeRunningApps, hardwareOverride, statusItemEnabled
        // Legacy keys — ignored on decode (media-key capture removed in b148).
        case overlayCapturesMediaKeys
        case shortcutsEnabled, shortcutModifiers, shortcutSnapshot, showHUD
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        overlayEnabled = try container.decodeIfPresent(Bool.self, forKey: .overlayEnabled) ?? true
        if let chord = try container.decodeIfPresent(KeyChord.self, forKey: .overlayHotKey),
           DockOverlayHotKeyPolicy.validate(chord) == .ok {
            overlayHotKey = chord
        } else {
            overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        }
        menuBarIconEnabled = try container.decodeIfPresent(Bool.self, forKey: .menuBarIconEnabled) ?? true
        overlayDismissSeconds = Self.sanitizeDismissSeconds(
            try container.decodeIfPresent(Int.self, forKey: .overlayDismissSeconds)
                ?? DockSettings.defaultDismissSeconds
        )
        // Intentionally ignore legacy Touch Bar keys (try? so wrong types don't fail decode).
        _ = try? container.decodeIfPresent(Bool.self, forKey: .touchBarEnabled)
        _ = try? container.decodeIfPresent(Bool.self, forKey: .includeRunningApps)
        _ = try? container.decodeIfPresent(String.self, forKey: .hardwareOverride)
        _ = try? container.decodeIfPresent(Bool.self, forKey: .statusItemEnabled)
        // Intentionally ignore legacy media-key and keyboard-fallback keys.
        _ = try container.decodeIfPresent(Bool.self, forKey: .overlayCapturesMediaKeys)
        _ = try container.decodeIfPresent(Bool.self, forKey: .shortcutsEnabled)
        _ = try container.decodeIfPresent(Bool.self, forKey: .showHUD)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(overlayEnabled, forKey: .overlayEnabled)
        try container.encode(overlayHotKey, forKey: .overlayHotKey)
        try container.encode(menuBarIconEnabled, forKey: .menuBarIconEnabled)
        try container.encode(overlayDismissSeconds, forKey: .overlayDismissSeconds)
    }
}

public enum DockSettingsCoding {
    /// Legacy Touch Bar keys removed in b150.
    public static let touchBarEnabledKey = DockSettings.keyPrefix + "touchBarEnabled"
    public static let includeRunningAppsKey = DockSettings.keyPrefix + "includeRunningApps"
    public static let hardwareOverrideKey = DockSettings.keyPrefix + "hardwareOverride"
    public static let statusItemEnabledKey = DockSettings.keyPrefix + "statusItemEnabled"
    public static let touchBarRemovedKey = DockSettings.keyPrefix + "touchBarRemoved"

    public static let overlayEnabledKey = DockSettings.keyPrefix + "overlayEnabled"
    public static let overlayHotKeyKey = DockSettings.keyPrefix + "overlayHotKey"
    /// Menu-bar Dock overlay icon (b152). Distinct from legacy Touch Bar statusItemEnabled.
    public static let menuBarIconEnabledKey = DockSettings.keyPrefix + "menuBarIconEnabled"
    public static let overlayDismissSecondsKey = DockSettings.keyPrefix + "overlayDismissSeconds"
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
            overlayEnabledKey,
            overlayHotKeyKey,
            menuBarIconEnabledKey,
            overlayDismissSecondsKey,
        ]
    }

    public static func load(from defaults: UserDefaults) -> DockSettings {
        let overlayEnabled = defaults.object(forKey: overlayEnabledKey) as? Bool ?? true
        let menuBarIconEnabled = defaults.object(forKey: menuBarIconEnabledKey) as? Bool ?? true
        let rawSeconds = defaults.object(forKey: overlayDismissSecondsKey) as? Int
            ?? DockSettings.defaultDismissSeconds

        let overlayHotKey: KeyChord
        if let data = defaults.data(forKey: overlayHotKeyKey),
           let decoded = try? JSONDecoder().decode(KeyChord.self, from: data),
           DockOverlayHotKeyPolicy.validate(decoded) == .ok {
            overlayHotKey = decoded
        } else {
            overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        }

        return DockSettings(
            overlayEnabled: overlayEnabled,
            overlayHotKey: overlayHotKey,
            menuBarIconEnabled: menuBarIconEnabled,
            overlayDismissSeconds: rawSeconds
        )
    }

    public static func save(_ settings: DockSettings, to defaults: UserDefaults) {
        defaults.set(settings.overlayEnabled, forKey: overlayEnabledKey)
        defaults.set(settings.menuBarIconEnabled, forKey: menuBarIconEnabledKey)
        defaults.set(settings.overlayDismissSeconds, forKey: overlayDismissSecondsKey)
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

    /// One-shot cleanup of legacy Touch Bar defaults (b150).
    public static func clearLegacyTouchBarKeys(from defaults: UserDefaults) {
        if defaults.object(forKey: touchBarRemovedKey) as? Bool == true { return }
        defaults.removeObject(forKey: touchBarEnabledKey)
        defaults.removeObject(forKey: includeRunningAppsKey)
        defaults.removeObject(forKey: hardwareOverrideKey)
        defaults.removeObject(forKey: statusItemEnabledKey)
        defaults.set(true, forKey: touchBarRemovedKey)
    }
}
