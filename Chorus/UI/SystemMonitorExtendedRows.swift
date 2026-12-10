import ChorusCore
import SwiftUI

struct SystemMonitorExtendedRows: View {
    let metrics: Set<SystemMonitorMetric>
    let snapshot: SystemMonitorSnapshot?
    /// Resolves a Top-processes pid to its app name and icon; injectable for tests.
    var appLookup: @MainActor (Int32) -> TopProcessApp? = TopProcessApp.running
    var processSortMode: Binding<SystemMonitorPreferences.ProcessSortMode>? = nil

    var body: some View {
        Group {
            if metrics.contains(.cpuCores) {
                coreLoadsRow(snapshot)
            }
            if metrics.contains(.diskIO) {
                diskIOBlock(snapshot?.diskIO)
            }
            if metrics.contains(.batteryHealth) {
                HStack {
                    Text(verbatim: SystemMonitorDetailStrings.batteryHealth)
                    Spacer()
                    Text(verbatim: batteryHealthText(snapshot?.batteryHealth))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if metrics.contains(.processes) {
                processesBlock(snapshot)
            }
            if metrics.contains(.memoryTop) {
                memoryTopBlock(snapshot)
            }
            if metrics.contains(.wifiSignal) {
                wifiBlock(snapshot?.wifi)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func coreLoadsRow(_ snapshot: SystemMonitorSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
            // warmingUp first: never paint retained loads as live while re-arming.
            if case .warmingUp = snapshot?.states[.cpuCores] {
                MonitorDetailValueTextField(
                    value: SystemMonitorDetailStrings.warmingUp,
                    identifier: "monitor-cpuCores-state"
                )
            } else if let loads = snapshot?.cpuCores, !loads.values.isEmpty {
                HStack {
                    Spacer(minLength: 0)
                    MonitorDetailValueTextField(
                        value: "\(loads.values.count)",
                        identifier: "monitor-cpuCores-count"
                    )
                }
                .accessibilityHidden(true)
                ForEach(coreGroups(from: loads), id: \.kind) { group in
                    coreGroupRow(group)
                }
            } else if case .unavailable(let reason) = snapshot?.states[.cpuCores] {
                let text = SystemMonitorPlainText.text(
                    for: .unavailable(reason),
                    metric: .cpuCores
                )
                MonitorDetailValueTextField(
                    value: text,
                    identifier: "monitor-cpuCores-state"
                )
            } else {
                MonitorDetailValueTextField(
                    value: SystemMonitorDetailStrings.warmingUp,
                    identifier: "monitor-cpuCores-state"
                )
            }
        }
        .accessibilityIdentifier("monitor-nested-cpuCores-row")
    }

    private struct CoreGroup: Sendable {
        var kind: CoreKind
        var indices: [Int]
        var values: [Double?]
        var average: Double?
    }

    private func coreGroups(from loads: CoreLoads) -> [CoreGroup] {
        let order: [CoreKind] = [.efficiency, .performance, .super, .unknown]
        return order.compactMap { kind in
            let indices = loads.indices(for: kind)
            guard !indices.isEmpty else { return nil }
            return CoreGroup(
                kind: kind,
                indices: indices,
                values: indices.map { loads.values[$0] },
                average: loads.average(for: kind)
            )
        }
    }

    @ViewBuilder
    private func coreGroupRow(_ group: CoreGroup) -> some View {
        HStack(alignment: .center, spacing: SystemMonitorPanelDesign.Space.s) {
            Text(verbatim: SystemMonitorDetailStrings.coreKindLabel(group.kind))
                .font(SystemMonitorPanelDesign.Text.caption)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                .frame(width: 72, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(Array(group.indices.enumerated()), id: \.element) { offset, coreIndex in
                    let value = group.values[offset]
                    RoundedRectangle(cornerRadius: 1)
                        .fill(ChorusPanelChrome.barFill)
                        .frame(width: 6, height: max(2, CGFloat(value ?? 0) / 100.0 * 16), alignment: .bottom)
                        .frame(height: 16, alignment: .bottom)
                        .background(ChorusPanelChrome.barTrack)
                        .accessibilityLabel(SystemMonitorDetailStrings.coreAccessibility(
                            kind: group.kind,
                            number: coreIndex,
                            usage: SystemMonitorDetailStrings.percentOrDash(value)
                        ))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .accessibilityIdentifier("monitor-cpuCores-bars-\(group.kind.rawValue)")
            Text(verbatim: SystemMonitorDetailStrings.percentOrDash(group.average))
                .font(SystemMonitorPanelDesign.Text.value)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                .monospacedDigit()
                .frame(minWidth: 40, alignment: .trailing)
        }
        .accessibilityIdentifier("monitor-cpuCores-group-\(group.kind.rawValue)")
    }

    @ViewBuilder
    private func processesBlock(_ snapshot: SystemMonitorSnapshot?) -> some View {
        let mode = processSortMode?.wrappedValue ?? .cpu
        VStack(alignment: .leading, spacing: 4) {
            if let processSortMode {
                Picker(selection: processSortMode) {
                    Text(verbatim: SystemMonitorDetailStrings.processCPU)
                        .tag(SystemMonitorPreferences.ProcessSortMode.cpu)
                    Text(verbatim: SystemMonitorDetailStrings.processMemory)
                        .tag(SystemMonitorPreferences.ProcessSortMode.memory)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 160)
                .accessibilityIdentifier("monitor-processes-sort")
            }
            let processes: [ProcessUsage]? = {
                switch mode {
                case .cpu:
                    return snapshot?.processes
                case .memory:
                    return snapshot?.memoryTopProcesses
                }
            }()
            if let processes, !processes.isEmpty {
                HStack(spacing: SystemMonitorPanelDesign.Space.s) {
                    Text("App／行程")
                    Spacer(minLength: 0)
                    Text(verbatim: SystemMonitorDetailStrings.processMemory)
                        .frame(width: TopProcessRowModel.memoryColumnWidth, alignment: .trailing)
                    Text("% CPU")
                        .frame(width: TopProcessRowModel.cpuColumnWidth, alignment: .trailing)
                }
                .font(SystemMonitorPanelDesign.Text.caption)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                .accessibilityElement(children: .combine)
                ForEach(processes, id: \.pid) { process in
                    TopProcessRow(model: TopProcessRowModel(process, appLookup: appLookup))
                }
            } else {
                Text(SystemMonitorPlainText.text(for: .warmingUp, metric: .processes))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func memoryTopBlock(_ snapshot: SystemMonitorSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: SystemMonitorDetailStrings.memoryTop)
                .font(SystemMonitorPanelDesign.Text.caption)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                .accessibilityIdentifier("monitor-memoryTop-caption")
            if case .warmingUp = snapshot?.states[.memoryTop] {
                Text(verbatim: SystemMonitorDetailStrings.warmingUp)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("monitor-memoryTop-state")
            } else if case .unavailable = snapshot?.states[.memoryTop] {
                Text(verbatim: SystemMonitorDetailStrings.unavailable)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("monitor-memoryTop-state")
            } else if let processes = snapshot?.memoryTopProcesses, !processes.isEmpty {
                ForEach(processes, id: \.pid) { process in
                    memoryTopRow(process)
                }
            } else {
                Text(verbatim: SystemMonitorDetailStrings.warmingUp)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("monitor-memoryTop-state")
            }
        }
        .accessibilityIdentifier("monitor-nested-memoryTop-row")
    }

    @ViewBuilder
    private func memoryTopRow(_ process: ProcessUsage) -> some View {
        let model = TopProcessRowModel(process, appLookup: appLookup)
        HStack(spacing: SystemMonitorPanelDesign.Space.s) {
            Text(model.label.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Text(model.memoryText)
                .font(SystemMonitorPanelDesign.Text.value)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                .monospacedDigit()
                .frame(width: TopProcessRowModel.memoryColumnWidth, alignment: .trailing)
        }
        .frame(minHeight: 18)
        .accessibilityIdentifier("monitor-memoryTop-row-\(process.pid)")
    }

    @ViewBuilder
    private func diskIOBlock(_ rate: DiskIORate?) -> some View {
        if let rate {
            VStack(alignment: .leading, spacing: 2) {
                row(
                    SystemMonitorDetailStrings.diskRead,
                    SystemMonitorFormatting.rate(rate.readBytesPerSecond)
                )
                row(
                    SystemMonitorDetailStrings.diskWrite,
                    SystemMonitorFormatting.rate(rate.writeBytesPerSecond)
                )
            }
        } else {
            row("磁碟 I/O", SystemMonitorPlainText.text(for: .warmingUp, metric: .diskIO))
        }
    }

    private func batteryHealthText(_ health: BatteryHealth?) -> String {
        guard let health else {
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .batteryHealth)
        }
        var parts: [String] = []
        if let percent = health.healthPercent {
            parts.append("\(percent)%")
        }
        if let cycles = health.cycleCount {
            parts.append("\(SystemMonitorDetailStrings.batteryCycles) \(cycles.formatted(.number))")
        }
        if let watts = health.watts {
            parts.append(String(format: "%.0f W", watts))
        }
        return parts.isEmpty
            ? SystemMonitorPlainText.text(for: .warmingUp, metric: .batteryHealth)
            : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func wifiBlock(_ signal: WiFiSignal?) -> some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
            if let fraction = signal?.signalBarFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(SystemMonitorPanelDesign.Palette.track)
                        Capsule()
                            .fill(ChorusPanelChrome.barFill)
                            .frame(width: max(2, geo.size.width * fraction))
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
            row(SystemMonitorDetailStrings.networkSignal, wifiText(signal))
        }
    }

    private func wifiText(_ signal: WiFiSignal?) -> String {
        guard let signal else {
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .wifiSignal)
        }
        var parts: [String] = []
        if let rssi = signal.rssi {
            parts.append("\(rssi) dBm")
        }
        if let channel = signal.channel {
            var channelText = "ch \(channel)"
            if let band = signal.band {
                channelText += " \(band)"
            }
            parts.append(channelText)
        }
        if let tx = signal.txRateMbps {
            parts.append(String(format: "%.0f Mbps", tx))
        }
        return parts.isEmpty
            ? SystemMonitorPlainText.text(for: .warmingUp, metric: .wifiSignal)
            : parts.joined(separator: " · ")
    }
}

#if DEBUG
#Preview("細項列") {
    SystemMonitorExtendedRows(
        metrics: [.cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal],
        snapshot: SystemMonitorSnapshot(
            cpuCores: CoreLoads(
                values: [12, 40, 8, 70, 22, 35],
                kinds: [
                    .efficiency, .efficiency, .efficiency, .efficiency,
                    .performance, .performance,
                ]
            ),
            diskIO: DiskIORate(readBytesPerSecond: 1_500_000, writeBytesPerSecond: 200_000),
            batteryHealth: BatteryHealth(
                cycleCount: 120,
                designCapacity: 5000,
                maxCapacity: 4500,
                healthPercent: 90,
                watts: 12
            ),
            processes: [
                ProcessUsage(pid: 1, name: "Xcode", cpuPercent: 128.4, memoryBytes: 3_400_000_000),
                ProcessUsage(pid: 2, name: "Discord", cpuPercent: 64.9, memoryBytes: 1_080_000_000),
                ProcessUsage(pid: 3, name: "node", cpuPercent: 22.5, memoryBytes: 432_000_000),
                ProcessUsage(pid: 4, name: nil, cpuPercent: 3.1, memoryBytes: nil),
            ],
            wifi: WiFiSignal(rssi: -55, noise: -90, channel: 36, band: "5 GHz", txRateMbps: 600)
        ),
        appLookup: { pid in pid <= 2 ? TopProcessApp(name: pid == 1 ? "Xcode" : "Discord", icon: nil) : nil }
    )
    .font(.caption)
    .frame(width: 280)
    .padding()
}
#endif
