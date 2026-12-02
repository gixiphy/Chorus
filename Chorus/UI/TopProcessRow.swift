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

/// Display values for one「高佔用程序」row: label (app → process → pid), memory, CPU, tiers.
struct TopProcessRowModel {
    static let scopeCaption = "依 %CPU 由高到低 · 前 5 名 · 只列你的帳號"
    static let processTag = "行程"
    static let memoryColumnWidth: CGFloat = 64
    static let cpuColumnWidth: CGFloat = 44

    var pid: Int32
    var label: ProcessDisplayName
    var icon: NSImage?
    var memoryText: String
    var memoryLevel: ProcessUsageLevel
    var cpuText: String
    var cpuLevel: ProcessUsageLevel

    @MainActor
    init(_ process: ProcessUsage, appLookup: @MainActor (Int32) -> TopProcessApp?) {
        let app = appLookup(process.pid)
        pid = process.pid
        label = ProcessDisplayName.resolve(appName: app?.name, processName: process.name, pid: process.pid)
        icon = label.isApp ? app?.icon : nil
        memoryText = process.memoryBytes.map(SystemMonitorFormatting.memory) ?? "—"
        memoryLevel = ProcessUsageLevel.memory(process.memoryBytes)
        cpuText = process.cpuPercent.isFinite ? String(format: "%.1f", process.cpuPercent) : "—"
        cpuLevel = ProcessUsageLevel.cpu(process.cpuPercent)
    }

    var accessibilityLabel: String {
        var parts = [label.text]
        if case .process = label { parts.append(Self.processTag) }
        parts.append("記憶體 \(memoryText)")
        parts.append("CPU \(cpuText)%")
        return parts.joined(separator: "，")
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

    var body: some View {
        HStack(spacing: SystemMonitorPanelDesign.Space.s) {
            icon
                .frame(width: 16, height: 16)
            Text(model.label.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                .layoutPriority(1)
            if case .process = model.label {
                Text(TopProcessRowModel.processTag)
                    .font(SystemMonitorPanelDesign.Text.caption)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            value(model.memoryText, level: model.memoryLevel)
                .frame(width: TopProcessRowModel.memoryColumnWidth, alignment: .trailing)
            value(model.cpuText, level: model.cpuLevel)
                .frame(width: TopProcessRowModel.cpuColumnWidth, alignment: .trailing)
        }
        .frame(minHeight: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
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
        Text(text)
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
