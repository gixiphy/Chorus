import AppKit
import ApplicationServices
import ChorusCore
import MenuBarTidyKit
import SwiftUI

struct MenuBarTidySettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var zoned: [MenuBarTidyZone: [MenuBarTidyAppEntry]] = [:]

    private struct ZonedKey: Equatable {
        var enabled: Bool
        var hidden: [String]
        var known: [String]
        var scanned: [String]
        var menuBarIcons: [String]
    }

    private var zonedKey: ZonedKey {
        ZonedKey(
            enabled: appState.settings.menuBarTidyEnabled,
            hidden: appState.settings.menuBarTidyHiddenBundleIDs,
            known: appState.settings.menuBarTidyKnownBundleIDs,
            scanned: appState.menuBarTidy.scannedBundleIDs,
            menuBarIcons: appState.settings.menuBarTidyMenuBarIconBundleIDs
        )
    }

    var body: some View {
        @Bindable var settings = appState.settings
        let controller = appState.menuBarTidy
        let osOK = osSupports

        Group {
            Section("選單列整理") {
                Toggle(
                    "啟用選單列整理",
                    isOn: Binding(
                        get: { settings.menuBarTidyEnabled },
                        set: { enabled in
                            settings.menuBarTidyEnabled = enabled
                            controller.preferencesChanged()
                            appState.menuBarTidyStatusItem.preferencesChanged()
                        }
                    )
                )
                .disabled(!osOK)

                if !osOK {
                    Text("這個 macOS 版本不支援選單列整理")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let status = controller.pauseReason.statusText {
                    Label(status, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if settings.menuBarTidyEnabled {
                    if accessibilityTrusted {
                        Label("輔助使用權限已授予", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        HStack {
                            Label("等待輔助使用權限…", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("打開輔助使用設定") {
                                MenuBarScanner.openAccessibilitySettings()
                            }
                            .controlSize(.small)
                        }
                    }

                    Button(controller.isTemporarilyRevealed ? "恢復隱藏" : "暫時顯示全部圖示") {
                        controller.setTemporarilyRevealed(!controller.isTemporarilyRevealed)
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("menubar-tidy-temporary-reveal")

                    if zoned.values.allSatisfy(\.isEmpty) {
                        Text("目前沒有可整理的選單列 App")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(
                    "只要有 App 被藏，macOS 也會一併藏起專注模式、正在播放等系統圖示；通知中心打開時，被藏的圖示會暫時出現；macOS 更新後若不相容，會自動停止隱藏。選單列整理不能藏 Chorus 自己的圖示，要藏 Chorus 的某個圖示，請用該功能的『在選單列顯示…』開關。"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if settings.menuBarTidyEnabled {
                if let regular = zoned[.regular], !regular.isEmpty {
                    Section("一般 App") {
                        ForEach(regular) { entry in
                            hideToggle(for: entry, controller: controller, settings: settings)
                        }
                    }
                    .accessibilityIdentifier("menubar-tidy-zone-regular")
                }
                if let menuBarOnly = zoned[.menuBarOnly], !menuBarOnly.isEmpty {
                    Section("僅選單列") {
                        ForEach(menuBarOnly) { entry in
                            hideToggle(for: entry, controller: controller, settings: settings)
                        }
                    }
                    .accessibilityIdentifier("menubar-tidy-zone-menubar-only")
                }
            }
        }
        .task(id: settings.menuBarTidyEnabled) {
            await controller.refreshMenuBarIcons()
        }
        .task(id: zonedKey) {
            recomputeZoned()
        }
    }

    @ViewBuilder
    private func hideToggle(
        for entry: MenuBarTidyAppEntry,
        controller: MenuBarTidyController,
        settings: SettingsStore
    ) -> some View {
        Toggle(isOn: Binding(
            get: { controller.isFamilyHidden(entry.bundleID) },
            set: { hidden in
                controller.setHidden(entry.bundleID, hidden: hidden)
            }
        )) {
            HStack(spacing: 8) {
                Image(nsImage: entry.icon)
                    .resizable()
                    .frame(width: 18, height: 18)
                Text(entry.name)
                    .lineLimit(1)
            }
        }
        .accessibilityIdentifier("menubar-tidy-app-\(entry.bundleID)")
        .help(entry.bundleID)
    }

    private var osSupports: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    private var accessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    private func recomputeZoned() {
        let hidden = Set(appState.settings.menuBarTidyHiddenBundleIDs)
        let icons = Set(appState.settings.menuBarTidyMenuBarIconBundleIDs)
        let poolEntries = buildEntries()
        var entriesByID: [String: MenuBarTidyAppEntry] = [:]
        for entry in poolEntries where entriesByID[entry.bundleID] == nil {
            entriesByID[entry.bundleID] = entry
        }
        // Shared classifier (§3): structural exclusion, then evidence.
        // No subtitle on parent rows (§3.5); a row is just name + icon.
        let verdicts = MenuBarAppClassifier.classify(
            pool: poolEntries.map(\.candidate),
            evidence: MenuBarEvidence(iconIDs: icons, hiddenIDs: hidden)
        )
        var listedEntries: [MenuBarTidyAppEntry] = []
        var zoneByID: [String: MenuBarTidyZone] = [:]
        for (bundleID, verdict) in verdicts {
            guard case .listed(let zone, _) = verdict else { continue }
            let entry: MenuBarTidyAppEntry
            if let existing = entriesByID[bundleID] {
                entry = existing
            } else if let enclosing = poolEntries
                .compactMap(\.enclosingApp)
                .first(where: { $0.bundleID == bundleID })
            {
                // P1 synthesized parent (e.g. Hazel), not itself in the pool.
                entry = MenuBarTidyAppEntry(synthesizedFrom: enclosing)
            } else {
                continue
            }
            listedEntries.append(entry)
            zoneByID[bundleID] = zone
        }
        // Final family collapse for structurally unrelated namesakes (§3.4).
        let asDock = listedEntries.map {
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: $0.bundleID,
                    appURL: URL(fileURLWithPath: $0.bundlePath ?? "/Applications/\($0.name).app")
                ),
                displayName: $0.name
            )
        }
        let keptIDs = Set(
            DockAppDedupePolicy.collapsing(asDock, omitStandalone: false)
                .map(\.identity.bundleIdentifier)
        )
        var grouped: [MenuBarTidyZone: [MenuBarTidyAppEntry]] = [:]
        for entry in listedEntries where keptIDs.contains(entry.bundleID) {
            guard let zone = zoneByID[entry.bundleID] else { continue }
            grouped[zone, default: []].append(entry)
        }
        for key in Array(grouped.keys) {
            grouped[key]?.sort {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        zoned = grouped
    }

    private func buildEntries() -> [MenuBarTidyAppEntry] {
        let own = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus"
        let hidden = Set(appState.settings.menuBarTidyHiddenBundleIDs)
        let known = Set(appState.settings.menuBarTidyKnownBundleIDs)
        let scanned = Set(appState.menuBarTidy.scannedBundleIDs)
        return Array(hidden.union(known).union(scanned))
            .filter { $0 != own && !Allowlist.isAppleProcess($0) }
            .map(MenuBarTidyAppEntry.init(bundleID:))
    }
}

/// One hideable menu-bar app row: prefer localized name + icon over raw bundle id.
struct MenuBarTidyAppEntry: Identifiable {
    var bundleID: String
    var name: String
    var icon: NSImage
    var isHelper: Bool
    var activationKind: MenuBarTidyActivationKind
    /// Resolved bundle path when known (for Dock-style family collapse).
    var bundlePath: String?
    /// Outermost enclosing `.app` when this app is nested inside one.
    var enclosingApp: EnclosingApp?

    var id: String { bundleID }

    /// Classifier input for this entry (paths/plist already resolved).
    var candidate: MenuBarAppCandidate {
        MenuBarAppCandidate(
            bundleID: bundleID,
            kind: activationKind,
            bundlePath: bundlePath,
            displayName: name,
            enclosingApp: enclosingApp
        )
    }

    init(bundleID: String) {
        self.bundleID = bundleID
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        let appURL = running?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        self.bundlePath = appURL?.path
        if let running, let localized = running.localizedName, !localized.isEmpty {
            self.name = localized
        } else if let url = appURL {
            self.name = FileManager.default.displayName(atPath: url.path)
        } else if let tail = bundleID.split(separator: ".").last {
            self.name = String(tail)
        } else {
            self.name = bundleID
        }

        if let running, let icon = running.icon {
            self.icon = icon
        } else if let url = appURL {
            self.icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            self.icon = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
                ?? NSImage(size: NSSize(width: 18, height: 18))
        }

        self.activationKind = Self.activationKind(
            activationPolicy: running?.activationPolicy,
            bundlePath: appURL?.path
        )
        self.enclosingApp = Self.enclosingApp(for: appURL?.path)
        self.isHelper = MenuBarTidyZonePolicy.isHelper(
            kind: self.activationKind,
            bundlePath: appURL?.path,
            displayName: self.name
        )
    }

    /// Row for a P1 parent synthesized by the classifier (not in the pool):
    /// shown with the parent app's own name and icon, no subtitle.
    init(synthesizedFrom enclosing: EnclosingApp) {
        self.bundleID = enclosing.bundleID
        self.name = enclosing.displayName
        self.bundlePath = enclosing.bundlePath
        self.activationKind = enclosing.kind
        self.enclosingApp = nil
        self.icon = NSWorkspace.shared.icon(forFile: enclosing.bundlePath)
        self.isHelper = false
    }

    /// Outermost `.app` enclosing `bundlePath` (not the bundle itself),
    /// resolved through `Bundle(path:)`; nil when standalone/unresolved.
    static func enclosingApp(for bundlePath: String?) -> EnclosingApp? {
        guard let bundlePath else { return nil }
        var trimmed = bundlePath
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else {
            return nil
        }
        let enclosingPath = "/" + components[...index].joined(separator: "/")
        guard enclosingPath != trimmed else { return nil }
        guard let bundle = Bundle(path: enclosingPath),
              let enclosingID = bundle.bundleIdentifier, !enclosingID.isEmpty
        else { return nil }
        let running = NSRunningApplication
            .runningApplications(withBundleIdentifier: enclosingID).first
        let name: String
        if let running, let localized = running.localizedName, !localized.isEmpty {
            name = localized
        } else if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                  !display.isEmpty
        {
            name = display
        } else if let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
                  !bundleName.isEmpty
        {
            name = bundleName
        } else {
            name = ((enclosingPath as NSString).lastPathComponent as NSString)
                .deletingPathExtension
        }
        return EnclosingApp(
            bundleID: enclosingID,
            kind: activationKind(
                activationPolicy: running?.activationPolicy, bundlePath: enclosingPath),
            bundlePath: enclosingPath,
            displayName: name
        )
    }

    func zone(hasMenuBarIcon: Bool, isHidden: Bool) -> MenuBarTidyZone? {
        MenuBarTidyZonePolicy.zone(
            kind: activationKind,
            bundlePath: bundlePath,
            displayName: name,
            hasMenuBarIcon: hasMenuBarIcon,
            isHidden: isHidden
        )
    }

    /// Running policy wins; otherwise read the bundle's Info.plist flags.
    static func activationKind(
        activationPolicy: NSApplication.ActivationPolicy?,
        bundlePath: String?
    ) -> MenuBarTidyActivationKind {
        if let activationPolicy {
            switch activationPolicy {
            case .regular: return .regular
            case .accessory: return .accessory
            case .prohibited: return .prohibited
            @unknown default: return .unknown
            }
        }
        guard let bundlePath, let info = Bundle(path: bundlePath)?.infoDictionary else {
            return .unknown
        }
        if MenuBarTidyZonePolicy.plistFlag(info["LSBackgroundOnly"]) { return .prohibited }
        if MenuBarTidyZonePolicy.plistFlag(info["LSUIElement"]) { return .accessory }
        return .regular
    }

    /// Pure classifier for primary vs secondary (helpers) rows.
    static func isBackgroundHelper(
        activationPolicy: NSApplication.ActivationPolicy?,
        bundlePath: String?,
        displayName: String
    ) -> Bool {
        MenuBarTidyZonePolicy.isHelper(
            kind: activationKind(activationPolicy: activationPolicy, bundlePath: bundlePath),
            bundlePath: bundlePath,
            displayName: displayName
        )
    }

    /// Display name is clearly a helper (e.g. "Helper", "Foo Helper", "Foo Helper (GPU)").
    static func nameLooksLikeHelper(_ name: String) -> Bool {
        MenuBarTidyZonePolicy.nameLooksLikeHelper(name)
    }
}
