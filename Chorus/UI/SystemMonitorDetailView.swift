import AppKit
import ChorusCore
import SwiftUI

/// System-monitor panel: AirStats-style module list with 24h sparklines (Chorus-owned SwiftUI).
struct SystemMonitorDetailView: View {
    var enabled: Bool
    var sectionExpanded: Bool
    var metrics: Set<SystemMonitorMetric>
    var snapshot: SystemMonitorSnapshot?
    var history: SystemMonitorHistory = SystemMonitorHistory()
    var panelExpanded: Binding<Set<SystemMonitorMetric>>?
    var updateIntervalSeconds: Int = 2
    var smcEnabled: Bool
    var smcUnavailable: Bool
    var smcUnavailableReason: SMCUnavailableReason?
    var showPeerSummaries: Bool
    var peers: [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]
    var onToggleExpanded: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    /// When true, show the settings footer (popover). Menu section hides it.
    var showsFooter: Bool = false

    @State private var localExpanded: Set<SystemMonitorMetric> = [.cpu, .memory]
    @State private var smcCollapsed = true
    @State private var peersCollapsed = true

    private var expandedBinding: Binding<Set<SystemMonitorMetric>> {
        panelExpanded ?? $localExpanded
    }

    private var modules: [SystemMonitorMetric] {
        Self.panelModules(metrics: metrics, smcEnabled: smcEnabled)
    }

    /// Visible primary panel rows for the given settings (test seam for M2–M8 / M9–M13).
    static func panelModules(
        metrics: Set<SystemMonitorMetric>,
        smcEnabled: Bool
    ) -> [SystemMonitorMetric] {
        // Advanced metrics fold into primary rows (b144).
        let order: [SystemMonitorMetric] = [
            .cpu, .memory, .gpu, .network, .disk, .battery, .thermal, .processes,
        ]
        var result = order.filter { metrics.contains($0) }
        // Temperature row uses thermal metric; SMC still optional below.
        if smcEnabled, !result.contains(.thermal) {
            result.append(.thermal)
        }
        return result
    }

    static func footerIntervalText(seconds: Int) -> String {
        "每 \(seconds) 秒更新"
    }

    var body: some View {
        if enabled {
            if let onToggleExpanded {
                legacyMenuChrome(onToggleExpanded: onToggleExpanded)
            } else {
                panelBody
            }
        }
    }

    @ViewBuilder
    private func legacyMenuChrome(onToggleExpanded: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
            Button(action: onToggleExpanded) {
                HStack {
                    Text("系統狀態")
                        .font(SystemMonitorPanelDesign.Text.caption)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    Spacer()
                    Image(systemName: sectionExpanded ? "chevron.down" : "chevron.right")
                        .font(SystemMonitorPanelDesign.Text.micro)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                }
            }
            .buttonStyle(.plain)
            if sectionExpanded {
                panelBody
            }
        }
    }

    private var panelBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(modules.enumerated()), id: \.element) { index, module in
                        if index > 0 {
                            separator(before: index)
                        }
                        moduleRow(module)
                    }
                    if smcEnabled {
                        if let last = modules.last {
                            panelSeparator(visible: !smcCollapsed || expandedBinding.wrappedValue.contains(last))
                        }
                        smcModule
                    }
                    if showPeerSummaries {
                        panelSeparator(visible: true)
                        peersModule
                    }
                }
                .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(maxHeight: 420)

            if showsFooter {
                panelSeparator(visible: true)
                footer
            }
        }
        .frame(width: SystemMonitorPanelDesign.panelWidth)
    }

    private func separator(before index: Int) -> some View {
        let previous = modules[index - 1]
        let current = modules[index]
        let visible = expandedBinding.wrappedValue.contains(previous)
            || expandedBinding.wrappedValue.contains(current)
        return panelSeparator(visible: visible)
    }

    private func panelSeparator(visible: Bool) -> some View {
        Rectangle()
            .fill(visible ? SystemMonitorPanelDesign.Palette.separator : .clear)
            .frame(height: SystemMonitorPanelDesign.Space.hairline)
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .accessibilityHidden(true)
    }

    private func moduleRow(_ module: SystemMonitorMetric) -> some View {
        let expanded = expandedBinding.wrappedValue.contains(module)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(SystemMonitorPanelDesign.Motion.respectingAccessibility(
                    SystemMonitorPanelDesign.Motion.disclosure
                )) {
                    var next = expandedBinding.wrappedValue
                    if expanded {
                        next.remove(module)
                    } else {
                        next.insert(module)
                    }
                    expandedBinding.wrappedValue = next
                }
            } label: {
                HStack(spacing: SystemMonitorPanelDesign.Space.m) {
                    Image(systemName: "chevron.right")
                        .font(SystemMonitorPanelDesign.Text.micro.weight(.semibold))
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: SystemMonitorPanelDesign.Space.m)
                    Image(systemName: symbolName(for: module))
                        .font(SystemMonitorPanelDesign.Text.sectionHeader)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                        .frame(width: SystemMonitorPanelDesign.Space.xl)
                    Text(label(for: module))
                        .font(SystemMonitorPanelDesign.Text.sectionHeader)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                        .lineLimit(1)
                    sparkline(for: module)
                    Spacer(minLength: SystemMonitorPanelDesign.Space.s)
                    Text(headline(for: module))
                        .font(SystemMonitorPanelDesign.Text.headline)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
                .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("monitor-module-\(module.rawValue)")
            .chorusRenderProbe("monitor-module-\(module.rawValue)")

            if expanded {
                VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
                    detail(for: module)
                }
                .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
                .padding(.top, SystemMonitorPanelDesign.Space.xxs)
                .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
            }
        }
        .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
    }

    @ViewBuilder
    private func sparkline(for module: SystemMonitorMetric) -> some View {
        let series: SystemMonitorHistory.Series? = {
            switch module {
            case .cpu: return .cpu
            case .gpu: return .gpu
            case .memory: return .memoryUsed
            case .network: return .netDown
            case .disk: return .diskFree
            case .battery: return .battery
            case .thermal: return smcEnabled ? .tempC : .thermal
            case .processes: return .processCount
            default: return nil
            }
        }()
        if let series {
            let values = history.sparklineValues(for: series)
            let lo = values.compactMap { $0 }.min() ?? 0
            let hi = max(values.compactMap { $0 }.max() ?? 1, lo + 0.01)
            SystemMonitorSparkline(
                values: values,
                range: lo...hi,
                secondaryValues: module == .network ? history.sparklineValues(for: .netUp) : []
            )
        }
    }

    @ViewBuilder
    private var smcModule: some View {
        disclosureHeader(
            title: "SMC",
            symbol: "thermometer.medium",
            value: smcHeadline,
            expanded: !smcCollapsed
        ) {
            smcCollapsed.toggle()
        }
        if !smcCollapsed {
            SystemMonitorSMCRows(
                smcEnabled: smcEnabled,
                reading: snapshot?.smc,
                unavailable: smcUnavailable
                    ? (smcUnavailableReason ?? .openFailed)
                    : snapshot?.smcUnavailable
            )
            .font(SystemMonitorPanelDesign.Text.label)
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
        }
    }

    @ViewBuilder
    private var peersModule: some View {
        disclosureHeader(
            title: "其他裝置",
            symbol: "laptopcomputer.and.iphone",
            value: peers.isEmpty ? "—" : "\(peers.count)",
            expanded: !peersCollapsed
        ) {
            peersCollapsed.toggle()
        }
        if !peersCollapsed {
            SystemMonitorPeerRows(show: true, peers: peers)
                .font(SystemMonitorPanelDesign.Text.label)
                .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
                .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
        }
    }

    private func disclosureHeader(
        title: String,
        symbol: String,
        value: String,
        expanded: Bool,
        toggle: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(SystemMonitorPanelDesign.Motion.respectingAccessibility(
                SystemMonitorPanelDesign.Motion.disclosure
            )) {
                toggle()
            }
        } label: {
            HStack(spacing: SystemMonitorPanelDesign.Space.m) {
                Image(systemName: "chevron.right")
                    .font(SystemMonitorPanelDesign.Text.micro.weight(.semibold))
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: SystemMonitorPanelDesign.Space.m)
                Image(systemName: symbol)
                    .font(SystemMonitorPanelDesign.Text.sectionHeader)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .frame(width: SystemMonitorPanelDesign.Space.xl)
                Text(title)
                    .font(SystemMonitorPanelDesign.Text.sectionHeader)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                Spacer()
                Text(value)
                    .font(SystemMonitorPanelDesign.Text.headline)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                    .monospacedDigit()
            }
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack {
            Button {
                onOpenSettings?()
            } label: {
                HStack(spacing: SystemMonitorPanelDesign.Space.s) {
                    Image(systemName: "gearshape")
                        .font(SystemMonitorPanelDesign.Text.caption)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    Text("設定…")
                        .font(SystemMonitorPanelDesign.Text.label)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                }
                .padding(.horizontal, SystemMonitorPanelDesign.Space.m)
                .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            footerIntervalLabel
        }
        .padding(.horizontal, SystemMonitorPanelDesign.Space.s)
        .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
        .chorusRenderProbe("monitor-footer-present")
    }

    /// Formal footer interval as `NSTextField` so tests read `stringValue` (drawn
    /// text) without a parallel preference / accessibilityLabel / probe token.
    @ViewBuilder
    private var footerIntervalLabel: some View {
        FooterIntervalTextField(seconds: updateIntervalSeconds)
    }
}

/// Drawn footer interval. `stringValue` is what the user sees.
private struct FooterIntervalTextField: NSViewRepresentable {
    var seconds: Int

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        field.textColor = .secondaryLabelColor
        field.setAccessibilityIdentifier("monitor-footer-interval")
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let text = SystemMonitorDetailView.footerIntervalText(seconds: seconds)
        if field.stringValue != text {
            field.stringValue = text
        }
    }
}

extension SystemMonitorDetailView {

    private var smcHeadline: String {
        if smcUnavailable { return "不可用" }
        if let temps = snapshot?.smc?.temperatures, let first = temps.first {
            return String(format: "%.0f°", first.celsius)
        }
        return "—"
    }

    private func symbolName(for module: SystemMonitorMetric) -> String {
        switch module {
        case .cpu: return "cpu"
        case .gpu: return "cube"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .network: return "network"
        case .battery: return "battery.100"
        case .thermal: return "thermometer.medium"
        case .cpuCores: return "square.grid.3x3"
        case .diskIO: return "externaldrive"
        case .batteryHealth: return "heart.text.square"
        case .processes: return "list.bullet.rectangle"
        case .wifiSignal: return "wifi"
        default: return "gauge.with.dots.needle.33percent"
        }
    }

    private func label(for module: SystemMonitorMetric) -> String {
        switch module {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "記憶體"
        case .disk: return "磁碟"
        case .network: return "網路"
        case .battery: return "電池"
        case .thermal: return smcEnabled ? "溫度" : "熱狀態"
        case .cpuCores: return "分核心"
        case .diskIO: return "磁碟 I/O"
        case .batteryHealth: return "電池健康"
        case .processes: return "Top processes"
        case .wifiSignal: return "Wi-Fi"
        default: return module.rawValue
        }
    }

    private func headline(for module: SystemMonitorMetric) -> String {
        switch module {
        case .cpu:
            return SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan)
        case .gpu:
            switch snapshot?.gpu {
            case .percent(let value): return SystemMonitorFormatting.percent(value)
            case .unsupported: return "不支援"
            case nil: return "—"
            }
        case .memory:
            guard let memory = snapshot?.memory, memory.totalBytes > 0 else { return "—" }
            return SystemMonitorFormatting.bytes(memory.usedBytes)
        case .disk:
            guard let disk = snapshot?.disk else { return "—" }
            return SystemMonitorFormatting.bytes(disk.availableBytes)
        case .network:
            guard let network = snapshot?.network else { return "—" }
            return SystemMonitorFormatting.rate(network.downBytesPerSecond)
        case .battery:
            if let percent = snapshot?.power?.battery?.percent {
                return "\(percent)%"
            }
            return "—"
        case .thermal:
            switch snapshot?.power?.thermal {
            case .nominal: return "正常"
            case .fair: return "偏高"
            case .serious: return "高"
            case .critical: return "過熱"
            case .unknown, nil: return "—"
            }
        case .processes:
            return snapshot?.processes.map { "\($0.count)" } ?? "—"
        default:
            return "—"
        }
    }

    @ViewBuilder
    private func detail(for module: SystemMonitorMetric) -> some View {
        switch module {
        case .cpu:
            usageBar(fraction: (snapshot?.cpu ?? 0) / 100)
            detailRow("使用率", SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan))
            if metrics.contains(.cpuCores) {
                SystemMonitorExtendedRows(metrics: [.cpuCores], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-cpuCores")
                    .chorusRenderProbe("monitor-nested-cpuCores")
            }
            detailRow("執行緒數", "此版無法讀取")
        case .gpu:
            if case .percent(let value) = snapshot?.gpu {
                usageBar(fraction: value / 100)
            }
            detailRow("使用率", headline(for: .gpu))
        case .memory:
            if let memory = snapshot?.memory, memory.totalBytes > 0 {
                usageBar(fraction: Double(memory.usedBytes) / Double(memory.totalBytes))
                if let app = memory.appBytes {
                    detailRow("App", SystemMonitorFormatting.bytes(app))
                }
                if let wired = memory.wiredBytes {
                    detailRow("Wired", SystemMonitorFormatting.bytes(wired))
                }
                detailRow("Compressed", SystemMonitorFormatting.bytes(memory.compressedBytes))
                if let cached = memory.cachedBytes {
                    detailRow("Cached", SystemMonitorFormatting.bytes(cached))
                } else {
                    detailRow("Cached", "此版無法讀取")
                }
                if let pressure = memory.pressure {
                    detailRow(
                        "記憶體壓力",
                        "\(pressureLabel(pressure))（約 \(Int(pressure.percentEstimate))%）"
                    )
                    usageBar(fraction: pressure.percentEstimate / 100)
                } else {
                    detailRow("記憶體壓力", "此版無法讀取")
                }
                detailRow("Swap", SystemMonitorFormatting.bytes(memory.swapUsedBytes))
                detailRow("Total", SystemMonitorFormatting.bytes(memory.totalBytes))
            } else {
                detailRow("記憶體", "—")
            }
        case .disk:
            if let disk = snapshot?.disk, disk.totalBytes > 0 {
                let used = disk.totalBytes - disk.availableBytes
                usageBar(fraction: Double(used) / Double(disk.totalBytes))
                detailRow("可用", SystemMonitorFormatting.bytes(disk.availableBytes))
                detailRow("總容量", SystemMonitorFormatting.bytes(disk.totalBytes))
            } else {
                detailRow("磁碟", "—")
            }
            if metrics.contains(.diskIO) {
                SystemMonitorExtendedRows(metrics: [.diskIO], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-diskIO")
                    .chorusRenderProbe("monitor-nested-diskIO")
            }
        case .network:
            if let network = snapshot?.network {
                detailRow("下載", SystemMonitorFormatting.rate(network.downBytesPerSecond))
                detailRow("上傳", SystemMonitorFormatting.rate(network.upBytesPerSecond))
            } else {
                detailRow("網路", "—")
            }
            if metrics.contains(.wifiSignal) {
                SystemMonitorExtendedRows(metrics: [.wifiSignal], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-wifiSignal")
                    .chorusRenderProbe("monitor-nested-wifiSignal")
            }
        case .battery:
            batteryDetail
            if metrics.contains(.batteryHealth) {
                SystemMonitorExtendedRows(metrics: [.batteryHealth], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-batteryHealth")
                    .chorusRenderProbe("monitor-nested-batteryHealth")
            }
        case .thermal:
            if smcEnabled, let temp = snapshot?.smc?.temperatures.first?.celsius {
                detailRow("溫度", String(format: "%.0f°C", temp))
            } else {
                detailRow("熱狀態", headline(for: .thermal))
            }
        case .processes:
            detailRow("行程數", snapshot?.processes.map { "\($0.count)" } ?? "—")
            SystemMonitorExtendedRows(metrics: [.processes], snapshot: snapshot)
                .font(SystemMonitorPanelDesign.Text.label)
                .accessibilityIdentifier("monitor-nested-processes")
                .chorusRenderProbe("monitor-nested-processes")
        default:
            EmptyView()
        }
    }

    private func pressureLabel(_ level: MemoryPressureLevel) -> String {
        switch level {
        case .normal: return "正常"
        case .warning: return "警告"
        case .critical: return "嚴重"
        }
    }

    @ViewBuilder
    private var batteryDetail: some View {
        if let battery = snapshot?.power?.battery {
            if let percent = battery.percent {
                usageBar(fraction: Double(percent) / 100)
            }
            detailRow("電量", battery.percent.map { "\($0)%" } ?? "—")
            if battery.isCharging == true {
                detailRow("狀態", "充電中")
            }
        } else {
            detailRow("電池", "—")
        }
    }

    private func usageBar(fraction: Double) -> some View {
        let clamped = min(1, max(0, fraction.isFinite ? fraction : 0))
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: SystemMonitorPanelDesign.Radius.bar, style: .continuous)
                    .fill(SystemMonitorPanelDesign.Palette.track)
                RoundedRectangle(cornerRadius: SystemMonitorPanelDesign.Radius.bar, style: .continuous)
                    .fill(SystemMonitorPanelDesign.Palette.primaryText.opacity(0.85))
                    .frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(SystemMonitorPanelDesign.Text.label)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            Spacer(minLength: SystemMonitorPanelDesign.Space.rowGap)
            Text(value)
                .font(SystemMonitorPanelDesign.Text.value)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
        }
    }
}

#if DEBUG
#Preview("系統狀態面板") {
    SystemMonitorDetailView(
        enabled: true,
        sectionExpanded: true,
        metrics: [.cpu, .memory, .disk, .network, .battery, .thermal],
        snapshot: SystemMonitorSnapshot(cpu: 12.5),
        smcEnabled: false,
        smcUnavailable: false,
        smcUnavailableReason: nil,
        showPeerSummaries: false,
        peers: [],
        showsFooter: true
    )
    .padding()
}
#endif
