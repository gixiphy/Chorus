// Portions derived from CapyBar (https://github.com/stepn1k/CapyBar), commit 40288d32ae5459e88ab4285bfaeff3be9cca8c5f, MIT License, Copyright (c) 2026 stepn1k
import Foundation

/// The single place that decides which apps may draw their menu bar icons.
///
/// MenuBarAgent draws only the bundle identifiers we list, so "hide X" means
/// "list every running app except X".
public enum Allowlist {

    /// The list is deliberately monotonic: it contains every app ever seen (`known`), not
    /// just the running ones, so apps quitting and relaunching never change it. Every
    /// change makes MenuBarAgent re-lay out the whole menu bar with an animation, so the
    /// list may only change when the user hides or shows something, or a never-seen app
    /// appears. The one exception is `roomFor`, which the user's own click asks for.
    ///
    /// - Parameters:
    ///   - running: bundle IDs of running apps that can own status items. An app missing
    ///     from both `running` and `known` disappears from the menu bar.
    ///   - known: every app seen before.
    ///   - hidden: apps the user put into the hidden list.
    ///   - revealed: hidden apps shown temporarily (while their menu is open).
    ///   - roomFor: a revealed app whose icon did not fit. While its menu is open, only it,
    ///     Chorus and Apple's own items keep their icons, so macOS has room to draw it.
    ///   - ownBundleID: Chorus's own bundle ID — always allowed, or the user loses the way back.
    public static func compute(
        running: Set<String>,
        known: Set<String> = [],
        hidden: Set<String>,
        revealed: Set<String> = [],
        roomFor: String? = nil,
        ownBundleID own: String
    ) -> Set<String> {
        if let roomFor {
            return running.union(known).filter(isAppleProcess).union([roomFor, own])
        }
        return running.union(known)
            .subtracting(hidden)
            .union(revealed)
            .union([own])
    }

    /// When nothing running is hidden we hold no assertion, which avoids its side effects
    /// (for example Notification Center not opening while a restriction is active).
    public static func needsRestriction(
        running: Set<String>,
        hidden: Set<String>,
        revealed: Set<String> = [],
        roomFor: String? = nil,
        ownBundleID own: String
    ) -> Bool {
        if let roomFor {
            // Making room hides apps that are not hidden, so any other third-party app counts.
            return running.contains { $0 != roomFor && $0 != own && !isAppleProcess($0) }
        }
        return !running.intersection(hidden).subtracting(revealed).subtracting([own]).isEmpty
    }

    /// Apps seen for the first time go into the hidden list when `hideNewApps` is on —
    /// except Apple's own agents (input sources, Siri and the like), which stay visible.
    public static func shouldAutoHide(
        bundleID: String, known: Set<String>, hideNewApps: Bool, ownBundleID own: String
    ) -> Bool {
        guard hideNewApps, bundleID != own, !known.contains(bundleID) else { return false }
        return !isAppleProcess(bundleID)
    }

    /// A hidden app that runs but whose icons the scan did not find still gets a place in
    /// the hidden list: after a restart, apps that open at login after Chorus create their
    /// status items while already hidden, and those publish no Accessibility element
    /// until they are drawn once. Apps that turned out to have no icon at all
    /// (`iconless`) are left out.
    public static func needsUnscannedEntry(
        bundleID: String,
        scanned: Set<String>,
        hidden: Set<String>,
        iconless: Set<String>,
        ownBundleID own: String
    ) -> Bool {
        hidden.contains(bundleID) && !scanned.contains(bundleID) && !iconless.contains(bundleID)
            && bundleID != own && !isAppleProcess(bundleID)
    }

    /// Why a revealed app showed no status item in Accessibility.
    public enum MissingIcon: Equatable, Sendable {
        /// MenuBarAgent has a place for it, but the bar is full and macOS folded it
        /// behind the overflow arrow. The app does have an icon.
        case folded
        /// A Dock app without any place in the bar: most likely it has no icon at all.
        case none
        /// A menu-bar-only app exists for its icon, so it was more likely slow.
        case notFound
    }

    /// Only `.none` takes the app out of the hidden list (marks it iconless); a folded icon
    /// is a matter of room, not a missing icon.
    public static func missingIcon(isDockApp: Bool, hasSlot: Bool) -> MissingIcon {
        if hasSlot { return .folded }
        return isDockApp ? .none : .notFound
    }

    /// Whether to try once more with every other icon hidden (`roomFor`) after a revealed
    /// app's icon was folded behind the overflow arrow. Only once per click.
    public static func makesRoom(for missing: MissingIcon, madeRoom: Bool) -> Bool {
        missing == .folded && !madeRoom
    }

    /// The same after a press found its item not drawn. An app outside /Applications is
    /// never drawn by MenuBarAgent, so making room would not help it.
    public static func makesRoom(
        after outcome: PressOutcome, isSameApp: Bool, isResolvedCopy: Bool, madeRoom: Bool
    ) -> Bool {
        outcome == .notDrawn && isSameApp && isResolvedCopy && !madeRoom
    }

    /// Apple's own processes (MenuBarAgent, the input menu and the like). Their menu bar
    /// items are managed by macOS itself, so Chorus neither lists nor hides them.
    public static func isAppleProcess(_ bundleID: String) -> Bool {
        bundleID.hasPrefix("com.apple.")
    }
}

/// System items are passed to MenuBarAgent as small integers
/// (battery 0, Bluetooth 1, clock 2, displays 3, keyboard 4, sound 5, Wi-Fi 6,
/// screen mirroring 7, Control Center 8 on macOS 27.2). Chorus never hides them, so it
/// allows the whole range; values the system does not know are ignored by it.
enum SystemItems {
    static let allowAll: [NSNumber] = (0...255).map { NSNumber(value: $0) }
}
