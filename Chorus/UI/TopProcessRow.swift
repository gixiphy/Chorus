import AppKit
import ChorusCore
import SwiftUI

/// App identity for a Top-processes pid (name + icon), from `NSRunningApplication`.
struct TopProcessApp {
    var name: String
    var icon: NSImage?

    @MainActor
    static func running(_ pid: Int32) -> TopProcessApp? {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let name = app.localizedName, !name.isEmpty
        else { return nil }
        return TopProcessApp(name: name, icon: app.icon)
    }
}

/// Display name and formatted values for one high-usage process.
struct TopProcessRowModel {
    var pid: Int32
    var label: ProcessDisplayName
    var icon: NSImage?
    var memoryText: String
    var memoryLevel: ProcessUsageLevel
    var cpuText: String
    var cpuLevel: ProcessUsageLevel
    var diskText: String
    var energyText: String

    @MainActor
    init(_ process: ProcessUsage, appLookup: @MainActor (Int32) -> TopProcessApp?) {
        let app = appLookup(process.pid)
        pid = process.pid
        label = ProcessDisplayName.resolve(appName: app?.name, processName: process.name, pid: process.pid)
        icon = label.isApp ? app?.icon : nil
        memoryText = process.memoryBytes.map(SystemMonitorFormatting.memory) ?? "—"
        memoryLevel = ProcessUsageLevel.memory(process.memoryBytes)
        if let percent = process.cpuPercent, percent.isFinite {
            cpuText = percent.formatted(.number.precision(.fractionLength(1)))
        } else {
            cpuText = "—"
        }
        cpuLevel = process.cpuPercent.map(ProcessUsageLevel.cpu) ?? .normal
        diskText = process.diskBytesPerSecond.map(SystemMonitorFormatting.menuBarRate) ?? "—"
        energyText = process.powerWatts.map {
            let milliwatts = $0 * 1000
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
            return milliwatts > 0 && milliwatts < 0.01
                ? "<" + 0.01.formatted(format) + " mW"
                : milliwatts.formatted(format) + " mW"
        } ?? "—"
    }

    func value(for mode: SystemMonitorPreferences.ProcessSortMode) -> (String, ProcessUsageLevel) {
        switch mode {
        case .cpu: return (cpuText == "—" ? cpuText : "\(cpuText)%", cpuLevel)
        case .memory: return (memoryText, memoryLevel)
        case .disk: return (diskText, .normal)
        case .energy: return (energyText, .normal)
        }
    }

    func accessibilityLabel(for mode: SystemMonitorPreferences.ProcessSortMode) -> String {
        var parts = [label.text]
        if case .process = label { parts.append(SystemMonitorDetailStrings.processTag) }
        parts.append("\(SystemMonitorDetailStrings.processTab(mode)) \(value(for: mode).0)")
        return parts.joined(separator: ", ")
    }
}

extension ProcessDisplayName {
    var isApp: Bool {
        if case .app = self { return true }
        return false
    }
}

struct TopProcessRow: View {
    let model: TopProcessRowModel
    let mode: SystemMonitorPreferences.ProcessSortMode

    var body: some View {
        let (text, level) = model.value(for: mode)
        HStack(spacing: SystemMonitorPanelDesign.Space.s) {
            icon
                .frame(width: 16, height: 16)
            Text(verbatim: model.label.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                .layoutPriority(1)
            if case .process = model.label {
                Text(verbatim: SystemMonitorDetailStrings.processTag)
                    .font(SystemMonitorPanelDesign.Text.caption)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            value(text, level: level)
                .fixedSize()
        }
        .frame(minHeight: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: model.accessibilityLabel(for: mode)))
        .accessibilityIdentifier("monitor-process-row-\(model.pid)")
    }

    @ViewBuilder
    private var icon: some View {
        switch model.label {
        case .app:
            if let image = model.icon {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "app")
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            }
        case .process:
            Image(systemName: "apple.terminal")
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
        case .pid:
            Image(systemName: "number.square")
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
        }
    }

    private func value(_ text: String, level: ProcessUsageLevel) -> some View {
        Text(verbatim: text)
            .monospacedDigit()
            .fontWeight(level == .normal ? .regular : .bold)
            .foregroundStyle(color(for: level))
            .lineLimit(1)
    }

    private func color(for level: ProcessUsageLevel) -> Color {
        switch level {
        case .normal: return SystemMonitorPanelDesign.Palette.primaryText
        case .warn: return SystemMonitorPanelDesign.Palette.warn
        case .hot: return SystemMonitorPanelDesign.Palette.hot
        }
    }
}
