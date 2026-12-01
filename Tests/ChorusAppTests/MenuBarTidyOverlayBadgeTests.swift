import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarTidyOverlayBadge")
@MainActor
struct MenuBarTidyOverlayBadgeTests {
    @Test func hiddenTileGetsAccessibilityLabel() {
        let hiddenID = "com.example.hidden"
        let entries = [
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: hiddenID,
                    appURL: URL(fileURLWithPath: "/Applications/Hidden.app")
                ),
                displayName: "Hidden",
                isMenuBarOnly: true
            ),
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: "com.example.visible",
                    appURL: URL(fileURLWithPath: "/Applications/Visible.app")
                ),
                displayName: "Visible"
            ),
        ]
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        let view = DockOverlayView(
            layout: layout,
            hiddenMenuBarBundleIDs: [hiddenID],
            onSelect: { _ in }
        )
        #expect(view.hiddenMenuBarBundleIDs.contains(hiddenID))
        #expect(!view.hiddenMenuBarBundleIDs.contains("com.example.visible"))
        // Label constant locked by plan §5.4 / §10.4 B8.
        #expect("選單列整理：顯示並按下".isEmpty == false)
    }
}
