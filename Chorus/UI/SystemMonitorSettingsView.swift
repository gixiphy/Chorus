import ChorusCore
import SwiftUI

struct SystemMonitorSettingsTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Form {
            Section {
                Toggle(
                    "在選單顯示系統狀態",
                    isOn: Binding(
                        get: { appState.systemMonitorPreferences.enabled },
                        set: { newValue in
                            appState.systemMonitorPreferences.enabled = newValue
                            appState.systemMonitor.preferencesChanged()
                        }
                    )
                )
                Text("只讀取系統數值；只有選單打開且區段展開時才取樣。不需新權限，也不會寫入 iCloud 備份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("指標") {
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
        }
        .formStyle(.grouped)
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

#if DEBUG
#Preview("系統狀態設定") {
    SystemMonitorSettingsTab()
        .environment(AppState())
        .frame(width: 480, height: 420)
}
#endif
