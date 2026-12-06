import AppKit
import ChorusCore
import Foundation
import MenuBarTidyKit

/// Routes Dock overlay activations for hidden menu-bar-only apps.
@MainActor
final class MenuBarTidyOverlayRouter {
    private weak var controller: MenuBarTidyController?
    private var busy = false

    init(controller: MenuBarTidyController) {
        self.controller = controller
    }

    /// Returns true when this router should handle the entry instead of DockActionExecutor.
    func shouldHandle(_ entry: DockAppEntry) -> Bool {
        guard entry.isMenuBarOnly,
              let controller,
              controller.shouldRouteHiddenMenuBarOnly(entry.identity.bundleIdentifier)
        else { return false }
        return true
    }

    /// Fire-and-forget throttled icon refresh (F3).
    func requestIconRefresh() {
        controller?.requestBackgroundIconRefresh()
    }

    /// Whether make-room may run for this entry (F6).
    func canMakeRoom(for entry: DockAppEntry) -> Bool {
        controller?.canMakeRoom(for: entry.identity.bundleIdentifier) ?? false
    }

    func perform(_ entry: DockAppEntry) async -> DockActionResult {
        guard let controller else { return .failed }
        let bundleID = entry.identity.bundleIdentifier
        if busy { return .menuBarBusy }
        busy = true
        defer { busy = false }

        let pid = entry.processIdentifier
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated }?.processIdentifier
        guard let pid else { return .unavailable }

        if !Self.shouldSkipPIDBundleCheck(controller) {
            guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleID else {
                return .menuBarNoResponse
            }
        }

        return await controller.revealAndPress(bundleID: bundleID, pid: pid)
    }

    /// Non-hidden path: temporarily make room and press (F6). Nil means "did not take this path".
    func makeRoomAndPress(_ entry: DockAppEntry) async -> DockActionResult? {
        guard let controller else { return nil }
        let bundleID = entry.identity.bundleIdentifier
        guard controller.canMakeRoom(for: bundleID) else { return nil }
        if busy { return .menuBarBusy }
        busy = true
        defer { busy = false }

        let pid = entry.processIdentifier
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated }?.processIdentifier
        guard let pid else { return .unavailable }

        if !Self.shouldSkipPIDBundleCheck(controller) {
            guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleID else {
                return .menuBarNoResponse
            }
        }

        return await controller.revealAndPress(bundleID: bundleID, pid: pid)
    }

    /// Test seams drive press/owner without a live NSRunningApplication for the fake pid.
    private static func shouldSkipPIDBundleCheck(_ controller: MenuBarTidyController) -> Bool {
        controller.pressHandlerForTesting != nil
            || controller.menuBarOwnerResolverForTesting != nil
            || controller.fallbackOpenForTesting != nil
    }
}
