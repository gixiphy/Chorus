import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockOverlaySettingsSection")
@MainActor
struct DockOverlaySettingsSectionTests {
    @Test("showsDefaultChordAndRestoreDefault")
    func showsDefaultChordAndRestoreDefault() {
        #expect(DockOverlayHotKeyPolicy.defaultChord.displayString == "⌃⌥⇧D")
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift])
        #expect(settings.overlayHotKey != DockOverlayHotKeyPolicy.defaultChord)
        settings.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        #expect(settings.overlayHotKey.displayString == "⌃⌥⇧D")
    }

    @Test("recorderRejectsFnChord")
    func recorderRejectsFnChord() {
        let chord = KeyChord(keyCode: 0, modifiers: [.control, .option])
        #expect(DockOverlayHotKeyPolicy.validate(chord, functionFlag: true) == .fnUnsupported)
    }

    @Test("recorderRejectsReservedChord")
    func recorderRejectsReservedChord() {
        let chord = KeyChord(keyCode: 2, modifiers: [.option, .command])
        let result = DockOverlayHotKeyPolicy.validate(chord)
        guard case .reservedBySystem = result else {
            Issue.record("expected reservedBySystem, got \(result)")
            return
        }
    }

    @Test("mediaRouteWithoutPermissionShowsAccessibilityGuidance")
    func mediaRouteWithoutPermissionShowsAccessibilityGuidance() {
        let decision = DockOverlayPermissionPolicy.decide(
            route: .carbonPlusMediaKeyTap,
            accessibilityTrusted: false
        )
        #expect(!decision.canOpen)
        #expect(decision.missing.contains(.accessibility))
    }

    @Test("registrationFailureShownAsUnavailable")
    func registrationFailureShownAsUnavailable() {
        let status = DockOverlayTriggerStatus.failed(
            DockOverlayHotKeyPolicy.defaultChord,
            OSStatus(paramErr)
        )
        guard case .failed(let chord, _) = status else {
            Issue.record("expected failed")
            return
        }
        #expect(chord.displayString == "⌃⌥⇧D")
    }
}
