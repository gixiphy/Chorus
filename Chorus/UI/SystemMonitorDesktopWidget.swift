import AppKit
import ChorusCore
import Observation
import SwiftUI

struct SystemMonitorDesktopWidgetView: View {
    var snapshot: SystemMonitorSnapshot?
    var metrics: [SystemMonitorMetric]
    var history: SystemMonitorHistory
    var onOpenSettings: (() -> Void)? = nil

    /// Visible row titles for the given metrics (M27 test seam).
    static func rowTitle(for metric: SystemMonitorMetric) -> String? {
        switch metric {
        case .cpu: return "CPU"
        case .memory: return "記憶體"
        case .network: return "網路"
        default: return nil
        }
    }

    static func rowTitles(for metrics: [SystemMonitorMetric]) -> [String] {
        metrics.compactMap(rowTitle(for:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                WidgetOpenSettingsButton {
                    onOpenSettings?()
                }
                .frame(width: 22, height: 18)
                .chorusRenderProbe("widget-open-settings")
            }
            ForEach(metrics, id: \.self) { metric in
                row(for: metric)
                    .accessibilityIdentifier("widget-row-\(metric.rawValue)")
                    .chorusRenderProbe("widget-row-\(metric.rawValue)")
            }
        }
        .padding(12)
        .frame(width: 240)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func row(for metric: SystemMonitorMetric) -> some View {
        switch metric {
        case .cpu:
            metricRow(
                symbol: "cpu",
                title: Self.rowTitle(for: .cpu) ?? "CPU",
                value: SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan),
                fraction: (snapshot?.cpu ?? 0) / 100,
                color: Color(nsColor: .systemBlue),
                caption: nil
            )
        case .memory:
            let used = snapshot?.memory?.usedBytes ?? 0
            let total = snapshot?.memory?.totalBytes ?? 0
            metricRow(
                symbol: "memorychip",
                title: Self.rowTitle(for: .memory) ?? "記憶體",
                value: total > 0
                    ? SystemMonitorFormatting.percent(100 * Double(used) / Double(total))
                    : "—",
                fraction: total > 0 ? Double(used) / Double(total) : 0,
                color: Color(nsColor: .systemGreen),
                caption: total > 0
                    ? "\(SystemMonitorFormatting.bytes(used)) of \(SystemMonitorFormatting.bytes(total))"
                    : nil
            )
        case .network:
            let down = snapshot?.network?.downBytesPerSecond ?? 0
            let up = snapshot?.network?.upBytesPerSecond ?? 0
            let peak = history.sparklineValues(for: .netDown).compactMap { $0 }.max() ?? max(down, 1)
            metricRow(
                symbol: "network",
                title: Self.rowTitle(for: .network) ?? "網路",
                value: "↓ \(SystemMonitorFormatting.rate(down))",
                fraction: peak > 0 ? min(1, down / peak) : 0,
                color: Color(nsColor: .systemIndigo),
                caption: "↑ \(SystemMonitorFormatting.rate(up))"
            )
        default:
            EmptyView()
        }
    }

    private func metricRow(
        symbol: String,
        title: String,
        value: String,
        fraction: Double,
        color: Color,
        caption: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(value)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(color)
                        .frame(width: geo.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 4)
            if let caption {
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}

/// Formal widget settings gear — tests performClick this NSButton.
private struct WidgetOpenSettingsButton: NSViewRepresentable {
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            title: "",
            target: context.coordinator,
            action: #selector(Coordinator.clicked)
        )
        button.bezelStyle = .inline
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "設定")
        button.contentTintColor = NSColor.white.withAlphaComponent(0.7)
        button.setAccessibilityIdentifier("widget-open-settings")
        button.setAccessibilityLabel("設定")
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }
}

@MainActor
final class SystemMonitorDesktopWidgetController {
    private(set) var panel: NSPanel?
    private var preferences: SystemMonitorPreferences?
    private var store: SystemMonitorStore?
    private var onOpenSettings: () -> Void = {}
    private var isObserving = false

    /// Metrics actually hosted in the panel's `SystemMonitorDesktopWidgetView` (M27).
    var hostedWidgetMetrics: [SystemMonitorMetric] {
        (panel?.contentView as? NSHostingView<SystemMonitorDesktopWidgetView>)?.rootView.metrics ?? []
    }

    /// True only when the panel was ordered front (M26; fails if `orderFrontRegardless` is removed).
    var isPanelVisibleForTesting: Bool {
        panel?.isVisible == true
    }

    /// Settings callback bound into the hosted widget (nil / empty must fail deep-link tests).
    var hostedOpenSettingsForTesting: (() -> Void)? {
        (panel?.contentView as? NSHostingView<SystemMonitorDesktopWidgetView>)?.rootView.onOpenSettings
    }

    func attach(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.store = store
        self.preferences = preferences
        self.onOpenSettings = onOpenSettings
        reevaluate()
        observe()
    }

    func preferencesChanged() {
        reevaluate()
    }

    private func observe() {
        guard let preferences else { return }
        isObserving = true
        withObservationTracking {
            _ = preferences.enabled
            _ = preferences.desktopWidget
            _ = store?.snapshot
            _ = store?.history
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.observe()
            }
        }
    }

    private func reevaluate() {
        guard let preferences, let store else { return }
        let shouldShow = preferences.enabled && preferences.desktopWidget.enabled
        store.desktopWidgetVisibilityChanged(shouldShow)
        if shouldShow {
            show(store: store, preferences: preferences)
        } else {
            hide()
        }
    }

    private func show(store: SystemMonitorStore, preferences: SystemMonitorPreferences) {
        let metrics = preferences.desktopWidget.metrics
        let root = SystemMonitorDesktopWidgetView(
            snapshot: store.snapshot,
            metrics: metrics,
            history: store.history,
            onOpenSettings: onOpenSettings
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame.size = hosting.fittingSize

        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.isMovableByWindowBackground = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            if let saved = preferences.widgetFrame {
                let rect = NSRectFromString(saved)
                if rect.width > 0 {
                    panel.setFrame(rect, display: false)
                }
            } else if let screen = NSScreen.main {
                let origin = CGPoint(
                    x: screen.visibleFrame.maxX - hosting.fittingSize.width - 24,
                    y: screen.visibleFrame.maxY - hosting.fittingSize.height - 24
                )
                panel.setFrameOrigin(origin)
            }
            self.panel = panel
        }
        panel?.contentView = hosting
        panel?.orderFrontRegardless()
        if let frame = panel?.frame {
            preferences.widgetFrame = NSStringFromRect(frame)
        }
    }

    private func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
