import Foundation

/// Centralized plain-language copy for system-monitor read states.
/// UI must call this instead of hard-coding「此版無法讀取」or「—」.
public enum SystemMonitorPlainText {
    public static func text(for state: SystemMonitorReadState, metric: SystemMonitorMetric) -> String {
        switch state {
        case .warmingUp:
            return "取樣中…"
        case .unavailable(let reason):
            return unavailableText(reason, metric: metric)
        }
    }

    public static func unavailableText(
        _ reason: SystemMonitorUnavailable,
        metric: SystemMonitorMetric
    ) -> String {
        switch (reason, metric) {
        case (.readerFailed, .network):
            return "系統回傳的網路計數格式無法解析"
        case (.readerFailed, .memory):
            return "無法讀取記憶體統計"
        case (.readerFailed, .cpu), (.readerFailed, .processes):
            return "系統沒有回傳執行緒數"
        case (.readerFailed, _):
            return "無法讀取"
        case (.noPhysicalInterface, _):
            return "沒有偵測到有線或 Wi-Fi 網路介面"
        case (.noInternalBattery, _):
            return "這台 Mac 沒有內建電池"
        case (.gpuNotExposed, _):
            return "這台 Mac 的顯示卡沒有提供使用率"
        case (.metricOff, .diskIO):
            return "讀寫速率：在『系統狀態』設定開啟『磁碟 I/O』後顯示"
        case (.metricOff, _):
            return "此指標已關閉"
        }
    }

    public static func cachedUnavailable() -> String {
        "系統沒有回傳快取記憶體"
    }

    public static func pressureUnavailable() -> String {
        "系統沒有回傳記憶體壓力"
    }

    public static func threadCountUnavailable() -> String {
        "系統沒有回傳執行緒數"
    }

    public static func memoryUnavailable() -> String {
        "無法讀取記憶體統計"
    }

    public static func noInternalBatteryTitle() -> String {
        "無電池"
    }

    public static func wifiSSIDOmitted() -> String {
        "不顯示網路名稱（需要定位權限，Chorus 不讀）"
    }

    public static func batteryTimeCalculating() -> String {
        "剩餘時間計算中"
    }
}
