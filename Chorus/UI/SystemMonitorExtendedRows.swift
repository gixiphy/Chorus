import AppKit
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

    private func processesBlock(_ snapshot: SystemMonitorSnapshot?) -> some View {
        let mode = processSortMode?.wrappedValue ?? .cpu
        let rankings = snapshot?.processRankings ?? ProcessRankings()
        let ranking: ProcessRanking = switch mode {
        case .cpu: rankings.cpu
        case .memory: rankings.memory
        case .disk: rankings.disk
        case .energy: rankings.energy
        }
        return VStack(alignment: .leading, spacing: 4) {
            ProcessTableHeader(selection: processSortMode)
            switch ranking {
            case .ranked(let rows):
                ForEach(rows, id: \.pid) { process in
                    TopProcessRow(model: TopProcessRowModel(process, appLookup: appLookup), mode: mode)
                }
            case .warmingUp:
                processState(SystemMonitorDetailStrings.warmingUp)
            case .noActivity:
                processState(SystemMonitorDetailStrings.processNoActivity)
            case .unavailable:
                processState(SystemMonitorDetailStrings.unavailable)
            }
        }
    }

    private func processState(_ title: String) -> some View {
        Text(verbatim: title)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("monitor-processes-state")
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
struct ProcessTableHeader: View {
    var selection: Binding<SystemMonitorPreferences.ProcessSortMode>?
    var english = SystemMonitorDetailStrings.usesEnglish

    var body: some View {
        HStack(spacing: SystemMonitorPanelDesign.Space.s) {
            Text(verbatim: SystemMonitorDetailStrings.processAppHeader(english: english))
                .font(SystemMonitorPanelDesign.Text.caption)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                .fixedSize()
            Spacer(minLength: 0)
            if let selection {
                ProcessSortControl(selection: selection, english: english)
                    .controlSize(.mini)
                    .fixedSize()
            }
        }
    }
}

private struct ProcessSortControl: NSViewRepresentable {
    @Binding var selection: SystemMonitorPreferences.ProcessSortMode
    var english: Bool

    private static let modes = SystemMonitorPreferences.ProcessSortMode.allCases

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: Self.modes.map { SystemMonitorDetailStrings.processTab($0, english: english) },
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.select(_:))
        )
        control.segmentDistribution = .fit
        control.setAccessibilityIdentifier("monitor-processes-sort")
        control.setAccessibilityLabel(SystemMonitorDetailStrings.processSortLabel(english: english))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        control.selectedSegment = Self.modes.firstIndex(of: selection) ?? 0
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context
    ) -> CGSize? {
        nsView.fittingSize
    }

    @MainActor
    final class Coordinator {
        var selection: Binding<SystemMonitorPreferences.ProcessSortMode>

        init(selection: Binding<SystemMonitorPreferences.ProcessSortMode>) {
            self.selection = selection
        }

        @objc func select(_ control: NSSegmentedControl) {
            guard ProcessSortControl.modes.indices.contains(control.selectedSegment) else { return }
            selection.wrappedValue = ProcessSortControl.modes[control.selectedSegment]
        }
    }
}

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
