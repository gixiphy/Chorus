import AppKit
import ChorusCore
import SwiftUI

/// Side-by-side light/dark preview of the formal status-item view.
struct SystemMonitorStatusItemPreview: View {
    var snapshot: SystemMonitorSnapshot?
    var configuration: SystemMonitorStatusItemConfiguration
    var smcCelsius: Double? = nil

    private var effectiveSnapshot: SystemMonitorSnapshot {
        snapshot ?? SystemMonitorStatusPreviewSample.snapshot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                previewPane(appearance: .light, colorScheme: .light)
                previewPane(appearance: .dark, colorScheme: .dark)
            }
            Text("上弧＝外環量、下弧＝內環量、中間＝狀態圖示；網路下行藍、上行橙，無箭頭")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func previewPane(
        appearance: SystemMonitorStatusAppearance,
        colorScheme: ColorScheme
    ) -> some View {
        let render = SystemMonitorStatusItemFormatting.statusRender(
            snapshot: effectiveSnapshot,
            configuration: configuration,
            smcCelsius: smcCelsius,
            appearance: appearance
        )
        return SystemMonitorStatusItemView(
            columns: render.columns,
            layout: render.layout,
            ring: render.ring,
            appearance: render.appearance,
            barHeight: NSStatusBar.system.thickness
        )
        .environment(\.colorScheme, colorScheme)
        .padding(.horizontal, 6)
        .frame(height: NSStatusBar.system.thickness)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(colorScheme == .dark
                      ? Color(nsColor: NSColor(calibratedWhite: 0.12, alpha: 1))
                      : Color(nsColor: NSColor(calibratedWhite: 0.965, alpha: 1)))
        )
        .accessibilityIdentifier("status-item-preview-\(appearance.rawValue)")
    }
}

#if DEBUG
#Preview("modules 雙行") {
    SystemMonitorStatusItemPreview(
        configuration: {
            var config = SystemMonitorStatusItemConfiguration.legacyDefault
            config.presentation = .modules
            config.layout = .twoLine
            return config
        }()
    )
    .padding()
}

#Preview("modules 單行只有圖示") {
    SystemMonitorStatusItemPreview(
        configuration: {
            var config = SystemMonitorStatusItemConfiguration.legacyDefault
            config.presentation = .modules
            config.layout = .singleLine
            for metric in SystemMonitorStatusItemConfiguration.allowedMetrics {
                config.setDisplayMode(.iconOnly, for: metric)
            }
            return config
        }()
    )
    .padding()
}

#Preview("combined 新安裝預設") {
    SystemMonitorStatusItemPreview(configuration: .newInstall)
        .padding()
}

#Preview("combined 只有圖示") {
    SystemMonitorStatusItemPreview(
        configuration: {
            var config = SystemMonitorStatusItemConfiguration.newInstall
            for group in SystemMonitorStatusGroup.allCases {
                config.setDisplayMode(.iconOnly, for: group)
            }
            return config
        }()
    )
    .padding()
}

#Preview("combined 混合 mode") {
    SystemMonitorStatusItemPreview(
        configuration: {
            var config = SystemMonitorStatusItemConfiguration.newInstall
            config.setDisplayMode(.valueOnly, for: .cpuGPU)
            config.setDisplayMode(.iconOnly, for: .memoryDisk)
            config.setDisplayMode(.iconAndValue, for: .networkWiFi)
            config.setDisplayMode(.iconAndValue, for: .batteryThermal)
            return config
        }()
    )
    .padding()
}
#endif
