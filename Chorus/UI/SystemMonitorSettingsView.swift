import ChorusCore
import SwiftUI

struct SystemMonitorSettingsTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Form {
            Section {
                Toggle(
                    "啟用系統監控",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.enabled },
                        set: { newValue in
                            appState.systemMonitorPreferences.enabled = newValue
                            appState.systemMonitor.preferencesChanged()
                            appState.systemMonitorStatusItem.preferencesChanged()
                        }
                    )
                )
                Text("面板以模組列呈現：點模組展開細節。沒人看時不做完整取樣。不需新權限，也不會寫入 iCloud 備份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("面板模組") {
                Text("決定選單與狀態項目面板要顯示哪些模組；點擊模組可展開細節。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                metricToggle("CPU", .cpu)
                metricToggle("GPU", .gpu)
                metricToggle("記憶體", .memory)
                metricToggle("磁碟可用空間", .disk)
                metricToggle("網路速率", .network)
                metricToggle("電池", .battery)
                metricToggle("熱狀態", .thermal)
            }
            .disabled(!appState.systemMonitorPreferences.enabled)

            Section("進階指標") {
                metricToggle("分核心 CPU", .cpuCores)
                metricToggle("磁碟 I/O", .diskIO)
                metricToggle("電池健康度與循環次數", .batteryHealth)
                metricToggle("本使用者行程 Top", .processes)
                VStack(alignment: .leading, spacing: 4) {
                    metricToggle("Wi-Fi 訊號與頻道", .wifiSignal)
                    Text("不讀取網路名稱，不需要定位權限")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!appState.systemMonitorPreferences.enabled)

            Section("更新頻率") {
                Picker(
                    "間隔",
                    selection: Binding(
                        get: { appState.systemMonitorPreferences.configuration.interval },
                        set: { newValue in
                            var configuration = appState.systemMonitorPreferences.configuration
                            configuration.interval = newValue
                            appState.systemMonitorPreferences.configuration = configuration
                            appState.systemMonitor.preferencesChanged()
                        }
                    )
                ) {
                    Text("1 秒").tag(SystemMonitorInterval.one)
                    Text("2 秒").tag(SystemMonitorInterval.two)
                    Text("5 秒").tag(SystemMonitorInterval.five)
                }
                .pickerStyle(.segmented)
            }
            .disabled(!appState.systemMonitorPreferences.enabled)

            Section("實驗性") {
                Toggle(
                    "實驗性：讀取 SMC 溫度與風扇（只讀）",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.smcEnabled },
                        set: { newValue in
                            appState.systemMonitorPreferences.smcEnabled = newValue
                            appState.systemMonitor.preferencesChanged()
                        }
                    )
                )
                Text("使用未公開的 SMC 介面；此 Mac 讀不到時會自動停用；不會控制風扇。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!appState.systemMonitorPreferences.enabled)

            Section("區網摘要") {
                Toggle(
                    "分享本機摘要給已配對裝置",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.sharePeerSummary },
                        set: { newValue in
                            appState.systemMonitorPreferences.sharePeerSummary = newValue
                            appState.systemMonitor.preferencesChanged()
                        }
                    )
                )
                Toggle(
                    "在選單顯示其他裝置的摘要",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.showPeerSummaries },
                        set: { newValue in
                            appState.systemMonitorPreferences.showPeerSummaries = newValue
                            appState.systemMonitor.preferencesChanged()
                        }
                    )
                )
                Text("只傳數字（使用率、電量、熱狀態），不傳 App 名稱或網路名稱；舊版 Chorus 不支援時不顯示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!appState.systemMonitorPreferences.enabled)

            Section("選單列第二項目") {
                Toggle(
                    "在選單列顯示系統狀態項目",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.statusItem.enabled },
                        set: { newValue in
                            var statusItem = appState.systemMonitorPreferences.statusItem
                            statusItem.enabled = newValue
                            appState.systemMonitorPreferences.statusItem = statusItem
                            appState.systemMonitor.preferencesChanged()
                            appState.systemMonitorStatusItem.preferencesChanged()
                        }
                    )
                )
                Text("選單列以小字堆疊顯示已勾選欄位；點一下打開模組面板。拖曳可調整順序。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                List {
                    ForEach(
                        appState.systemMonitorPreferences.statusItem.order,
                        id: \.self
                    ) { metric in
                        statusItemOrderRow(metric)
                    }
                    // Formal List reorder + probe anchor on the same ForEach chain.
                    // `#if os(iOS)` around only `.onMove` leaves no macOS-active onMove
                    // (SourceText.activeOnMacOS) and no List row-move hook at runtime.
                    .onMove(perform: formalStatusItemMove)
                    .background(alignment: .topLeading) {
                        ChorusListMoveAnchor(action: formalStatusItemMove)
                            .frame(width: 4, height: 4)
                    }
                }
                .frame(height: 7 * 28)
                Button("恢復預設順序") {
                    var statusItem = appState.systemMonitorPreferences.statusItem
                    statusItem.restoreDefaultOrder()
                    appState.systemMonitorPreferences.statusItem = statusItem
                    appState.systemMonitor.preferencesChanged()
                    appState.systemMonitorStatusItem.preferencesChanged()
                }
                Text("至少保留一項")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .disabled(!appState.systemMonitorPreferences.enabled)

            Section("桌面小工具") {
                Toggle(
                    "顯示桌面小工具",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.desktopWidget.enabled },
                        set: { newValue in
                            var widget = appState.systemMonitorPreferences.desktopWidget
                            widget.enabled = newValue
                            appState.systemMonitorPreferences.desktopWidget = widget
                            appState.systemMonitor.preferencesChanged()
                            appState.systemMonitorDesktopWidget.preferencesChanged()
                        }
                    )
                )
                Text("預設關閉。以 App 內桌面層視窗顯示彩色長條，不做 WidgetKit。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                desktopWidgetMetricToggle("CPU", .cpu)
                desktopWidgetMetricToggle("記憶體", .memory)
                desktopWidgetMetricToggle("網路", .network)
            }
            .disabled(!appState.systemMonitorPreferences.enabled)
        }
        .formStyle(.grouped)
    }

    /// Single reorder entry used by `.onMove(perform:)` and the testing publish site.
    private func formalStatusItemMove(fromOffsets: IndexSet, toOffset: Int) {
        applyStatusItemMove(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    private func applyStatusItemMove(fromOffsets: IndexSet, toOffset: Int) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        statusItem.move(fromOffsets: fromOffsets, toOffset: toOffset)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
    }

    private func desktopWidgetMetricToggle(_ title: String, _ metric: SystemMonitorMetric) -> some View {
        Toggle(
            title,
            isOn: Binding(
                get: {
                    appState.systemMonitorPreferences.desktopWidget.metrics.contains(metric)
                },
                set: { enabled in
                    var widget = appState.systemMonitorPreferences.desktopWidget
                    var metrics = widget.metrics
                    if enabled {
                        if !metrics.contains(metric) { metrics.append(metric) }
                    } else {
                        metrics.removeAll { $0 == metric }
                    }
                    widget.metrics = SystemMonitorDesktopWidgetConfiguration.sanitize(metrics)
                    appState.systemMonitorPreferences.desktopWidget = widget
                    appState.systemMonitor.preferencesChanged()
                    appState.systemMonitorDesktopWidget.preferencesChanged()
                }
            )
        )
        .disabled(!appState.systemMonitorPreferences.desktopWidget.enabled)
    }

    private func statusItemEnabledBinding(_ metric: SystemMonitorMetric) -> Binding<Bool> {
        Binding(
            get: {
                appState.systemMonitorPreferences.statusItem.enabledMetrics.contains(metric)
            },
            set: { enabled in
                applyStatusItemToggle(metric, enabled: enabled)
            }
        )
    }

    private func statusItemOrderRow(_ metric: SystemMonitorMetric) -> some View {
        let title = statusItemTitle(metric)
        let canDisable = appState.systemMonitorPreferences.statusItem.canDisable(metric)
        return HStack {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
            // Formal checkbox — effect tests press this NSButton, not a parallel setter.
            StatusItemMetricToggle(
                title: title,
                isOn: statusItemEnabledBinding(metric),
                identifier: "status-item-order-\(metric.rawValue)"
            )
            .disabled(!canDisable || !appState.systemMonitorPreferences.statusItem.enabled)
        }
        .accessibilityIdentifier("status-item-order-row-\(metric.rawValue)")
    }

    private func applyStatusItemToggle(_ metric: SystemMonitorMetric, enabled: Bool) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        _ = statusItem.setEnabled(metric, enabled)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
    }

    private func statusItemTitle(_ metric: SystemMonitorMetric) -> String {
        switch metric {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "記憶體"
        case .disk: return "磁碟"
        case .network: return "網路"
        case .battery: return "電池"
        case .thermal: return "熱狀態"
        default: return metric.rawValue
        }
    }

    private func metricToggle(_ title: String, _ metric: SystemMonitorMetric) -> some View {
        Toggle(
            title,
            isOn: Binding(
                get: {
                    appState.systemMonitorPreferences.configuration.enabledMetrics.contains(metric)
                },
                set: { enabled in
                    var configuration = appState.systemMonitorPreferences.configuration
                    if enabled {
                        configuration.enabledMetrics.insert(metric)
                    } else {
                        configuration.enabledMetrics.remove(metric)
                    }
                    appState.systemMonitorPreferences.configuration = configuration
                    appState.systemMonitor.preferencesChanged()
                }
            )
        )
    }
}

/// Holds the formal onMove action for effect tests.
/// Must sit on the same ForEach chain as `.onMove(perform:)`; a free-standing
/// sibling outside List cannot satisfy the macOS List row-move runtime lock.
struct ChorusListMoveAnchor: NSViewRepresentable {
    var action: (IndexSet, Int) -> Void

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.action = action
        view.setAccessibilityIdentifier("status-item-list-onMove")
        view.setFrameSize(NSSize(width: 1, height: 1))
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.action = action
        nsView.setAccessibilityIdentifier("status-item-list-onMove")
    }

    final class AnchorView: NSView {
        var action: ((IndexSet, Int) -> Void)?
    }
}

/// Live formal checkbox buttons — effect tests `performClick` these instances
/// (not a parallel Binding setter published from `.onAppear`).
@MainActor
enum StatusItemMetricToggleButtons {
    static var buttons: [String: NSButton] = [:]
}

/// Formal status-item metric checkbox — clicks write through the Binding setter.
struct StatusItemMetricToggle: NSViewRepresentable {
    var title: String
    @Binding var isOn: Bool
    var identifier: String

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: context.coordinator, action: #selector(Coordinator.toggled(_:)))
        button.setAccessibilityIdentifier(identifier)
        button.state = isOn ? .on : .off
        StatusItemMetricToggleButtons.buttons[identifier] = button
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.isOn = $isOn
        nsView.title = title
        let desired: NSControl.StateValue = isOn ? .on : .off
        if nsView.state != desired {
            nsView.state = desired
        }
        nsView.setAccessibilityIdentifier(identifier)
        StatusItemMetricToggleButtons.buttons[identifier] = nsView
    }

    static func dismantleNSView(_ nsView: NSButton, coordinator: Coordinator) {
        if StatusItemMetricToggleButtons.buttons[nsView.accessibilityIdentifier()] === nsView {
            StatusItemMetricToggleButtons.buttons.removeValue(forKey: nsView.accessibilityIdentifier())
        }
    }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }
        @objc func toggled(_ sender: NSButton) {
            isOn.wrappedValue = sender.state == .on
        }
    }
}

#if DEBUG
#Preview("系統狀態設定") {
    SystemMonitorSettingsTab()
        .environment(AppState())
        .frame(width: 480, height: 420)
}
#endif
