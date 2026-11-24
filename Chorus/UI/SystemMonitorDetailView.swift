import ChorusCore
import SwiftUI

/// System-monitor panel: module list with disclosure (AirStats Panel layout/interaction,
/// Chorus-owned SwiftUI rewrite; charts stay off).
struct SystemMonitorDetailView: View {
    var enabled: Bool
    var sectionExpanded: Bool
    var metrics: Set<SystemMonitorMetric>
    var snapshot: SystemMonitorSnapshot?
    var smcEnabled: Bool
    var smcUnavailable: Bool
    var smcUnavailableReason: SMCUnavailableReason?
    var showPeerSummaries: Bool
    var peers: [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]
    var onToggleExpanded: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    /// When true, show the settings footer (popover). Menu section hides it.
    var showsFooter: Bool = false

    @State private var collapsed: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
        .cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal,
    ]
    @State private var smcCollapsed = true
    @State private var peersCollapsed = true

    private var modules: [SystemMonitorMetric] {
        let order: [SystemMonitorMetric] = [
            .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
            .cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal,
        ]
        return order.filter { metrics.contains($0) }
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
                            panelSeparator(visible: !smcCollapsed || !collapsed.contains(last))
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
        let visible = !collapsed.contains(previous) || !collapsed.contains(current)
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
        let expanded = !collapsed.contains(module)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(SystemMonitorPanelDesign.Motion.respectingAccessibility(
                    SystemMonitorPanelDesign.Motion.disclosure
                )) {
                    if expanded {
                        collapsed.insert(module)
                    } else {
                        collapsed.remove(module)
                    }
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
                    Text("系統狀態設定…")
                        .font(SystemMonitorPanelDesign.Text.label)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                }
                .padding(.horizontal, SystemMonitorPanelDesign.Space.m)
                .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, SystemMonitorPanelDesign.Space.s)
        .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
    }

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
        case .thermal: return "熱狀態"
        case .cpuCores: return "分核心"
        case .diskIO: return "磁碟 I/O"
        case .batteryHealth: return "電池健康"
        case .processes: return "行程"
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
        case .gpu:
            if case .percent(let value) = snapshot?.gpu {
                usageBar(fraction: value / 100)
            }
            detailRow("使用率", headline(for: .gpu))
        case .memory:
            if let memory = snapshot?.memory, memory.totalBytes > 0 {
                usageBar(fraction: Double(memory.usedBytes) / Double(memory.totalBytes))
                detailRow(
                    "已用／總計",
                    "\(SystemMonitorFormatting.bytes(memory.usedBytes)) / \(SystemMonitorFormatting.bytes(memory.totalBytes))"
                )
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
        case .network:
            if let network = snapshot?.network {
                detailRow("下載", SystemMonitorFormatting.rate(network.downBytesPerSecond))
                detailRow("上傳", SystemMonitorFormatting.rate(network.upBytesPerSecond))
            } else {
                detailRow("網路", "—")
            }
        case .battery:
            batteryDetail
        case .thermal:
            detailRow("熱狀態", headline(for: .thermal))
        case .cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal:
            SystemMonitorExtendedRows(metrics: [module], snapshot: snapshot)
                .font(SystemMonitorPanelDesign.Text.label)
        default:
            EmptyView()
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
