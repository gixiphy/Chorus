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
                Text("決定選單與狀態項目面板要顯示哪些模組；點擊模組可展開細節。拖曳可調整順序，重開後仍保留。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                List {
                    ForEach(settingsVisiblePanelModules, id: \.self) { metric in
                        panelModuleOrderRow(metric)
                    }
                    .onMove(perform: formalPanelModuleMove)
                    .background(alignment: .topLeading) {
                        ChorusListMoveAnchor(
                            identifier: "panel-module-list-onMove",
                            action: formalPanelModuleMove
                        )
                        .frame(width: 4, height: 4)
                    }
                }
                // Pin row height to visible modules (`.cpuCores` is hidden; expand-to-sample).
                .environment(\.defaultMinListRowHeight, statusItemRowHeight)
                .frame(height: CGFloat(settingsVisiblePanelModules.count) * statusItemRowHeight)
                Button("恢復預設排序") {
                    var configuration = appState.systemMonitorPreferences.configuration
                    configuration.restoreDefaultPanelModuleOrder()
                    appState.systemMonitorPreferences.configuration = configuration
                    appState.systemMonitor.preferencesChanged()
                    appState.systemMonitorStatusItem.preferencesChanged()
                }
                .accessibilityIdentifier("panel-module-restore-default-order")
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

            FanTakeoverSettingsSection()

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

            Section("選單列系統狀態") {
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
                Text("選單列以小字堆疊顯示已勾選欄位；點一下打開模組面板。拖曳可調整順序。可選個別模組或合併圖示樣式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                SystemMonitorStatusItemPreview(
                    snapshot: appState.systemMonitor.snapshot,
                    configuration: appState.systemMonitorPreferences.statusItem,
                    smcCelsius: appState.systemMonitorPreferences.smcEnabled
                        ? appState.systemMonitor.snapshot?.smc?.temperatures.first?.celsius
                        : nil
                )
                Picker(
                    "樣式",
                    selection: statusItemPresentationBinding
                ) {
                    Text("個別模組").tag(SystemMonitorStatusPresentation.modules)
                    Text("合併圖示").tag(SystemMonitorStatusPresentation.combined)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("status-item-presentation")
                Picker(
                    "版面",
                    selection: statusItemLayoutBinding
                ) {
                    Text("單行").tag(SystemMonitorStatusLayout.singleLine)
                    Text("雙行（標籤在上）").tag(SystemMonitorStatusLayout.twoLine)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("status-item-layout")
                if appState.systemMonitorPreferences.statusItem.presentation == .modules {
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
                    .frame(height: CGFloat(SystemMonitorStatusItemConfiguration.allowedMetrics.count) * statusItemRowHeight)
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
                } else {
                    List {
                        ForEach(
                            appState.systemMonitorPreferences.statusItem.groupOrder,
                            id: \.self
                        ) { group in
                            statusItemGroupRow(group)
                        }
                        .onMove(perform: formalGroupMove)
                        .background(alignment: .topLeading) {
                            ChorusListMoveAnchor(
                                identifier: "status-item-group-list-onMove",
                                action: formalGroupMove
                            )
                            .frame(width: 4, height: 4)
                        }
                    }
                    .frame(height: CGFloat(SystemMonitorStatusGroup.allCases.count) * statusItemRowHeight)
                    Button("恢復預設順序") {
                        var statusItem = appState.systemMonitorPreferences.statusItem
                        statusItem.restoreDefaultGroupOrder()
                        appState.systemMonitorPreferences.statusItem = statusItem
                        appState.systemMonitor.preferencesChanged()
                        appState.systemMonitorStatusItem.preferencesChanged()
                    }
                    Text("至少保留一組")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ringAppearanceControls
                }
            }
            .disabled(!appState.systemMonitorPreferences.enabled)
        }
        .formStyle(.grouped)
    }

    private var statusItemRowHeight: CGFloat { 36 }

    private var statusItemPresentationBinding: Binding<SystemMonitorStatusPresentation> {
        Binding(
            get: { appState.systemMonitorPreferences.statusItem.presentation },
            set: { newValue in
                var statusItem = appState.systemMonitorPreferences.statusItem
                statusItem.presentation = newValue
                appState.systemMonitorPreferences.statusItem = statusItem
                appState.systemMonitor.preferencesChanged()
                appState.systemMonitorStatusItem.preferencesChanged()
            }
        )
    }

    private var statusItemLayoutBinding: Binding<SystemMonitorStatusLayout> {
        Binding(
            get: { appState.systemMonitorPreferences.statusItem.layout },
            set: { newValue in
                var statusItem = appState.systemMonitorPreferences.statusItem
                statusItem.layout = newValue
                appState.systemMonitorPreferences.statusItem = statusItem
                appState.systemMonitor.preferencesChanged()
                appState.systemMonitorStatusItem.preferencesChanged()
            }
        )
    }

    @ViewBuilder
    private var ringAppearanceControls: some View {
        Picker(
            "大小",
            selection: Binding(
                get: { appState.systemMonitorPreferences.statusItem.ring.size },
                set: { newValue in updateRing { $0.size = newValue } }
            )
        ) {
            Text("小").tag(SystemMonitorRingSize.small)
            Text("中").tag(SystemMonitorRingSize.medium)
            Text("大").tag(SystemMonitorRingSize.large)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("status-item-ring-size")
        Picker(
            "粗細",
            selection: Binding(
                get: { appState.systemMonitorPreferences.statusItem.ring.thickness },
                set: { newValue in updateRing { $0.thickness = newValue } }
            )
        ) {
            Text("細").tag(SystemMonitorRingThickness.thin)
            Text("標準").tag(SystemMonitorRingThickness.regular)
            Text("粗").tag(SystemMonitorRingThickness.bold)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("status-item-ring-thickness")
        Picker(
            "顏色",
            selection: Binding(
                get: { appState.systemMonitorPreferences.statusItem.ring.colorMode },
                set: { newValue in updateRing { $0.colorMode = newValue } }
            )
        ) {
            Text("單色").tag(SystemMonitorRingColorMode.monochrome)
            Text("狀態色").tag(SystemMonitorRingColorMode.status)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("status-item-ring-color")
    }

    private func updateRing(_ body: (inout SystemMonitorRingStyle) -> Void) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        body(&statusItem.ring)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
    }

    /// Single reorder entry used by `.onMove(perform:)` and the testing publish site.
    private func formalStatusItemMove(fromOffsets: IndexSet, toOffset: Int) {
        applyStatusItemMove(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    /// Settings list omits `.cpuCores`; prefs still encode/decode the raw key.
    private var settingsVisiblePanelModules: [SystemMonitorMetric] {
        SystemMonitorPanelLayout.settingsVisibleModules(
            appState.systemMonitorPreferences.configuration.panelModuleOrder
        )
    }

    private func formalPanelModuleMove(fromOffsets: IndexSet, toOffset: Int) {
        var configuration = appState.systemMonitorPreferences.configuration
        var visible = SystemMonitorPanelLayout.settingsVisibleModules(configuration.panelModuleOrder)
        let moving = fromOffsets.sorted().map { visible[$0] }
        for index in fromOffsets.sorted(by: >) {
            visible.remove(at: index)
        }
        var insertion = toOffset
        for index in fromOffsets where index < toOffset {
            insertion -= 1
        }
        insertion = max(0, min(insertion, visible.count))
        visible.insert(contentsOf: moving, at: insertion)
        // Re-insert hidden `.cpuCores` after `.cpu` when present; else keep sanitize fill-in.
        if let cpuIndex = visible.firstIndex(of: .cpu) {
            visible.insert(.cpuCores, at: cpuIndex + 1)
        }
        configuration.panelModuleOrder = SystemMonitorConfiguration.sanitizePanelModuleOrder(visible)
        appState.systemMonitorPreferences.configuration = configuration
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
    }

    private func panelModuleOrderRow(_ metric: SystemMonitorMetric) -> some View {
        HStack {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Toggle(
                panelModuleTitle(metric),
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
            .accessibilityIdentifier("panel-module-order-\(metric.rawValue)")
        }
    }

    /// Shared with the panel (`SystemMonitorPanelLayout`): each title starts with the
    /// panel row label, e.g.「高佔用程序（本使用者行程 Top）」↔ 高佔用程序.
    private func panelModuleTitle(_ metric: SystemMonitorMetric) -> String {
        SystemMonitorPanelLayout.settingsTitle(for: metric)
    }

    private func formalGroupMove(fromOffsets: IndexSet, toOffset: Int) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        statusItem.moveGroup(fromOffsets: fromOffsets, toOffset: toOffset)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
    }

    private func applyStatusItemMove(fromOffsets: IndexSet, toOffset: Int) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        statusItem.move(fromOffsets: fromOffsets, toOffset: toOffset)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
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
        let order = appState.systemMonitorPreferences.statusItem.order
        let index = order.firstIndex(of: metric) ?? 0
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
            Picker(
                "顯示方式",
                selection: metricDisplayModeBinding(metric)
            ) {
                Text("只有數字").tag(SystemMonitorStatusDisplayMode.valueOnly)
                Text("只有圖示").tag(SystemMonitorStatusDisplayMode.iconOnly)
                Text("圖示加數字").tag(SystemMonitorStatusDisplayMode.iconAndValue)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("status-item-metric-mode-\(metric.rawValue)")
            Button {
                moveMetric(metric, by: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .accessibilityLabel("上移 \(title)")
            Button {
                moveMetric(metric, by: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index >= order.count - 1)
            .accessibilityLabel("下移 \(title)")
        }
        .accessibilityIdentifier("status-item-order-row-\(metric.rawValue)")
    }

    private func statusItemGroupRow(_ group: SystemMonitorStatusGroup) -> some View {
        let title = groupTitle(group)
        let canDisable = appState.systemMonitorPreferences.statusItem.canDisableGroup(group)
        let order = appState.systemMonitorPreferences.statusItem.groupOrder
        let index = order.firstIndex(of: group) ?? 0
        return HStack {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
            StatusItemMetricToggle(
                title: title,
                isOn: groupEnabledBinding(group),
                identifier: "status-item-group-\(group.rawValue)"
            )
            .disabled(!canDisable || !appState.systemMonitorPreferences.statusItem.enabled)
            Picker(
                "顯示方式",
                selection: groupDisplayModeBinding(group)
            ) {
                Text("只有數字").tag(SystemMonitorStatusDisplayMode.valueOnly)
                Text("只有圖示").tag(SystemMonitorStatusDisplayMode.iconOnly)
                Text("圖示加數字").tag(SystemMonitorStatusDisplayMode.iconAndValue)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("status-item-group-mode-\(group.rawValue)")
            Button {
                moveGroup(group, by: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .accessibilityLabel("上移 \(title)")
            Button {
                moveGroup(group, by: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index >= order.count - 1)
            .accessibilityLabel("下移 \(title)")
        }
        .accessibilityIdentifier("status-item-group-row-\(group.rawValue)")
    }

    private func metricDisplayModeBinding(
        _ metric: SystemMonitorMetric
    ) -> Binding<SystemMonitorStatusDisplayMode> {
        Binding(
            get: { appState.systemMonitorPreferences.statusItem.displayMode(for: metric) },
            set: { newValue in
                var statusItem = appState.systemMonitorPreferences.statusItem
                statusItem.setDisplayMode(newValue, for: metric)
                appState.systemMonitorPreferences.statusItem = statusItem
                appState.systemMonitor.preferencesChanged()
                appState.systemMonitorStatusItem.preferencesChanged()
            }
        )
    }

    private func groupDisplayModeBinding(
        _ group: SystemMonitorStatusGroup
    ) -> Binding<SystemMonitorStatusDisplayMode> {
        Binding(
            get: { appState.systemMonitorPreferences.statusItem.displayMode(for: group) },
            set: { newValue in
                var statusItem = appState.systemMonitorPreferences.statusItem
                statusItem.setDisplayMode(newValue, for: group)
                appState.systemMonitorPreferences.statusItem = statusItem
                appState.systemMonitor.preferencesChanged()
                appState.systemMonitorStatusItem.preferencesChanged()
            }
        )
    }

    private func groupEnabledBinding(_ group: SystemMonitorStatusGroup) -> Binding<Bool> {
        Binding(
            get: {
                appState.systemMonitorPreferences.statusItem.enabledGroups.contains(group)
            },
            set: { enabled in
                var statusItem = appState.systemMonitorPreferences.statusItem
                _ = statusItem.setGroupEnabled(group, enabled)
                appState.systemMonitorPreferences.statusItem = statusItem
                appState.systemMonitor.preferencesChanged()
                appState.systemMonitorStatusItem.preferencesChanged()
            }
        )
    }

    private func moveMetric(_ metric: SystemMonitorMetric, by delta: Int) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        _ = statusItem.moveMetric(metric, by: delta)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
    }

    private func moveGroup(_ group: SystemMonitorStatusGroup, by delta: Int) {
        var statusItem = appState.systemMonitorPreferences.statusItem
        _ = statusItem.moveGroup(group, by: delta)
        appState.systemMonitorPreferences.statusItem = statusItem
        appState.systemMonitor.preferencesChanged()
        appState.systemMonitorStatusItem.preferencesChanged()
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
        case .wifiSignal: return "Wi-Fi 訊號"
        default: return metric.rawValue
        }
    }

    private func groupTitle(_ group: SystemMonitorStatusGroup) -> String {
        switch group {
        case .cpuGPU: return "CPU + GPU"
        case .memoryDisk: return "記憶體 + 磁碟"
        case .networkWiFi: return "網路 + Wi-Fi"
        case .batteryThermal: return "電池 + 熱狀態"
        }
    }
}

/// Holds the formal onMove action for effect tests.
/// Must sit on the same ForEach chain as `.onMove(perform:)`; a free-standing
/// sibling outside List cannot satisfy the macOS List row-move runtime lock.
struct ChorusListMoveAnchor: NSViewRepresentable {
    var identifier: String = "status-item-list-onMove"
    var action: (IndexSet, Int) -> Void

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.action = action
        view.setAccessibilityIdentifier(identifier)
        view.setFrameSize(NSSize(width: 1, height: 1))
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.action = action
        nsView.setAccessibilityIdentifier(identifier)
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

/// 「自動加強散熱」。開關獨立於系統狀態總開關。只有輔助程序確認接管時才顯示正在加強散熱。
struct FanTakeoverSettingsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let preferences = appState.systemMonitorPreferences
        let capability = preferences.fanTakeoverCapability
        let canTurnOn = FanTakeoverStatusText.canTurnOn(capability)
        Section("自動加強散熱") {
            Toggle(
                "自動加強散熱",
                isOn: Binding(
                    get: { appState.systemMonitorPreferences.fanTakeoverEnabled },
                    set: { newValue in
                        let current = appState.systemMonitorPreferences
                        guard !newValue || FanTakeoverStatusText.canTurnOn(current.fanTakeoverCapability) else { return }
                        current.fanTakeoverEnabled = newValue
                    }
                )
            )
            .disabled(!canTurnOn && !preferences.fanTakeoverEnabled)
            .accessibilityIdentifier("fan-takeover-toggle")
            Text(verbatim: appState.fanTakeover.statusLine)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("fan-takeover-status")
            if appState.fanTakeover.showsAllowButton {
                Button("允許輔助程序…") {
                    appState.fanTakeover.allowHelper()
                }
                .accessibilityIdentifier("fan-takeover-allow-helper")
            }
            if appState.fanTakeover.showsHandBackButton {
                Button("立即交還系統") {
                    appState.fanTakeover.userHandBack()
                }
                .accessibilityIdentifier("fan-takeover-hand-back")
            }
            if appState.fanTakeover.showsRecheckButton {
                Button("重新檢查") {
                    appState.fanTakeover.recheck()
                }
                .accessibilityIdentifier("fan-takeover-recheck")
            }
            if FanTakeoverStatusText.showsFields(capability) {
                thresholdFields
            }
            if case .readFailed = capability {
                Button("重試") {
                    Task { await appState.systemMonitorPreferences.retryFanTakeoverCapability() }
                }
                .accessibilityIdentifier("fan-takeover-retry")
            }
        }
        .task {
            await appState.systemMonitorPreferences.refreshFanTakeoverCapabilityIfNeeded()
            appState.fanTakeover.settingsAppeared()
        }
    }

    private var thresholdFields: some View {
        let preferences = appState.systemMonitorPreferences
        let release = preferences.fanTakeoverSettings
        return Group {
            Stepper(value: intBinding(\.fanHotCelsius), in: 70...95, step: 1) {
                Text("高溫度數 \(preferences.fanHotCelsius)°C")
            }
            .accessibilityIdentifier("fan-takeover-hot-celsius")
            Stepper(value: intBinding(\.fanHotSeconds), in: 10...120, step: 5) {
                Text("高溫秒數 \(preferences.fanHotSeconds) 秒")
            }
            .accessibilityIdentifier("fan-takeover-hot-seconds")
            Stepper(value: intBinding(\.fanLoadPercent), in: 50...95, step: 1) {
                Text("負載百分比 \(preferences.fanLoadPercent)%")
            }
            .accessibilityIdentifier("fan-takeover-load-percent")
            Stepper(value: intBinding(\.fanLoadSeconds), in: 10...120, step: 5) {
                Text("負載秒數 \(preferences.fanLoadSeconds) 秒")
            }
            .accessibilityIdentifier("fan-takeover-load-seconds")
            Text("降到 \(Int(release.hotReleaseCelsius))°C 解除，負載降到 \(Int(release.loadReleasePercent))% 以下解除。這兩項不能調。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("先拉到可用範圍 60%，過 60 秒仍高溫再升到 85%。沒有 100%。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func intBinding(_ keyPath: ReferenceWritableKeyPath<SystemMonitorPreferences, Int>) -> Binding<Int> {
        Binding(
            get: { appState.systemMonitorPreferences[keyPath: keyPath] },
            set: { appState.systemMonitorPreferences[keyPath: keyPath] = $0 }
        )
    }
}

#if DEBUG
#Preview("系統狀態設定") {
    SystemMonitorSettingsTab()
        .environment(AppState())
        .frame(width: 480, height: 420)
}
#endif
