import Foundation

/// Maps NX_SYSDEFINED subtype-8 media / brightness key types to overlay F-key slots.
public enum DockOverlayMediaKeyMap {
    // NX_KEYTYPE_* (IOKit/hidsystem/ev_keymap.h)
    public static let brightnessDown: Int32 = 3
    public static let brightnessUp: Int32 = 2
    public static let previous: Int32 = 18
    public static let play: Int32 = 16
    public static let next: Int32 = 17
    public static let mute: Int32 = 7
    public static let volumeDown: Int32 = 1
    public static let volumeUp: Int32 = 0

    /// Returns 1...12 for a mapped NX key type, otherwise nil.
    public static func functionKeyNumber(forNXKeyType keyType: Int32) -> Int? {
        switch keyType {
        case brightnessDown: return 1
        case brightnessUp: return 2
        case previous: return 7
        case play: return 8
        case next: return 9
        case mute: return 10
        case volumeDown: return 11
        case volumeUp: return 12
        default: return nil
        }
    }
}
