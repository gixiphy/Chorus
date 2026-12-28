import AppKit
import ChorusCore
import SwiftUI

/// 額度圖示點開的獨立詳情頁。
struct QuotaDetailView: View {
    nonisolated static let panelWidth: CGFloat = 360
    static let symbolName = "gauge.with.dots.needle.50percent"

    let store: QuotaStore
    var maxHeight: CGFloat = 900
    var onHeightChange: (CGFloat) -> Void = { _ in }

    var body: some View {
        QuotaPanelLayout(maxHeight: maxHeight) {
            ScrollView(.vertical) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    QuotaPanel(
                        readings: store.readings,
                        failures: store.failures,
                        isRefreshing: store.isRefreshing,
                        isSynced: store.isSynced,
                        now: max(context.date, Date()),
                        refresh: { Task { await store.refresh() } }
                    )
                }
                .padding(12)
                .frame(width: Self.panelWidth, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .chorusPanelSurface()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        .onAppear { Task { await store.reload() } }
    }
}

/// 高度跟著內容，超過螢幕可用高度才捲動。
private struct QuotaPanelLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = QuotaDetailView.panelWidth
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
        return CGSize(width: width, height: min(ceil(ideal), maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

struct QuotaPanel: View {
    let readings: [QuotaService: [QuotaReading]]
    let failures: [QuotaService: QuotaFailure]
    let isRefreshing: Bool
    let isSynced: Bool?
    let now: Date
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("AI 額度", systemImage: QuotaDetailView.symbolName)
                    .font(.headline)
                if isSynced == false {
                    Text("未同步")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button(isRefreshing ? String(localized: "更新中…") : String(localized: "更新額度"), action: refresh)
                    .controlSize(.small)
                    .disabled(isRefreshing)
                    .accessibilityIdentifier("quota-refresh")
            }
            ForEach(QuotaService.allCases, id: \.self) { service in
                Divider()
                QuotaServiceRow(
                    service: service,
                    readings: readings[service] ?? [],
                    failure: service == .heavy ? .unsupported : failures[service],
                    now: now
                )
            }
        }
    }
}

private struct QuotaServiceRow: View {
    let service: QuotaService
    let readings: [QuotaReading]
    let failure: QuotaFailure?
    let now: Date

    var body: some View {
        let accounts = QuotaText.accountCount(readings)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                QuotaServiceIcon(service: service)
                Text(verbatim: QuotaText.name(service))
                    .font(.callout)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if accounts > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "person")
                        Text(verbatim: "\(accounts)")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(ChorusPanelChrome.secondaryText)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(accounts) 個帳號"))
                    .accessibilityIdentifier("quota-accounts-\(service.rawValue)")
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if readings.isEmpty {
                    HStack(spacing: 6) {
                        Text(verbatim: QuotaText.missing(failure))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        usageLink
                    }
                } else {
                    ForEach(readings) { reading in
                        QuotaReadingView(reading: reading, now: now)
                    }
                    if let failure {
                        HStack(spacing: 6) {
                            Text("這次更新失敗：\(QuotaText.reason(failure))")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            usageLink
                        }
                    }
                }
            }
            .padding(.leading, QuotaServiceIcon.size + 6)
        }
    }

    @ViewBuilder
    private var usageLink: some View {
        if let page = QuotaText.usagePage(service, failure: failure) {
            Button("開啟用量頁") { NSWorkspace.shared.open(page) }
                .buttonStyle(.link)
                .font(.caption2)
        }
    }
}

/// 圖示取自 Orca（https://github.com/stablyai/orca，MIT），已內建在 QuotaIcons.xcassets；完整聲明見 ThirdPartyNotices.md。
struct QuotaServiceIcon: View {
    static let size: CGFloat = 16
    let service: QuotaService

    static func assetName(_ service: QuotaService) -> String {
        switch service {
        case .heavy: "QuotaIconGrok"
        case .cursor: "QuotaIconCursor"
        case .claude: "QuotaIconClaude"
        case .codex: "QuotaIconCodex"
        case .antigravity: "QuotaIconAntigravity"
        case .opencode: "QuotaIconOpenCode"
        }
    }

    var body: some View {
        Image(Self.assetName(service))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: Self.size, height: Self.size)
            // grok.png 是不透明白底，裁成圓角方塊。
            .clipShape(RoundedRectangle(cornerRadius: service == .heavy ? 3.5 : 0, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct QuotaReadingView: View {
    let reading: QuotaReading
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: QuotaText.account(reading))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            ForEach(reading.windows, id: \.kind) { window in
                HStack(spacing: 6) {
                    Text(verbatim: QuotaText.window(window.kind))
                        .lineLimit(1)
                        .frame(width: 44, alignment: .leading)
                    if window.isExpired(capturedAt: reading.capturedAt, now: now) {
                        Text("已過重置時間，待更新")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView(value: window.used, total: 100)
                            .controlSize(.small)
                        Text(verbatim: QuotaText.percent(window.used))
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)
                        Text(verbatim: QuotaText.reset(window.resets))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 108, alignment: .trailing)
                    }
                }
                .font(.caption2)
            }
            Text(verbatim: QuotaText.captured(reading))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

enum QuotaText {
    static func name(_ service: QuotaService) -> String {
        switch service {
        case .heavy: "SuperGrok Heavy"
        case .cursor: "Cursor Ultra"
        case .claude: "Claude"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .opencode: "OpenCode Go"
        }
    }

    static func accountCount(_ readings: [QuotaReading]) -> Int {
        Set(readings.compactMap { $0.account?.id }).count
    }

    static func usagePage(_ service: QuotaService, failure: QuotaFailure?) -> URL? {
        switch service {
        case .heavy: URL(string: "https://grok.com/?_s=usage")
        case .cursor where failure == .unrecognizedPlan: URL(string: "https://cursor.com/dashboard/usage")
        default: nil
        }
    }

    static func reason(_ failure: QuotaFailure) -> String {
        switch failure {
        case .notInstalled: String(localized: "找不到 CLI")
        case .disabled: String(localized: "CLI 已停用")
        case .timedOut: String(localized: "逾時")
        case .notLoggedIn: String(localized: "未登入")
        case .commandFailed: String(localized: "CLI 執行失敗")
        case .unreadable: String(localized: "沒有可讀的額度")
        case .unrecognizedPlan: String(localized: "方案無法辨識")
        case .unsupported: String(localized: "沒有可用的 CLI")
        }
    }

    static func missing(_ failure: QuotaFailure?) -> String {
        let reason = failure.map(reason) ?? String(localized: "尚未更新")
        return String(localized: "沒取到：\(reason)")
    }

    static func window(_ kind: QuotaWindowKind) -> String {
        switch kind {
        case .fiveHours: String(localized: "5 小時")
        case .day: String(localized: "每日")
        case .week: String(localized: "每週")
        case .month: String(localized: "每月")
        }
    }

    static func percent(_ used: Double) -> String { "\(Int(used.rounded()))%" }

    static func time(_ seconds: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
    }

    static func reset(_ resets: Int64?) -> String {
        guard let resets else { return String(localized: "重置時間未知") }
        return String(localized: "\(time(resets)) 重置")
    }

    static func account(_ reading: QuotaReading) -> String {
        guard let account = reading.account else { return String(localized: "帳號未確認") }
        if reading.service == .opencode, let name = account.name { return name }
        return String(localized: "帳號 …\(String(account.id.suffix(4)))")
    }

    static func captured(_ reading: QuotaReading) -> String {
        let source = reading.isLocal ? String(localized: "這台") : String(localized: "其他 Mac")
        return String(localized: "\(source) · \(time(reading.capturedAt)) 擷取")
    }
}

struct QuotaSettingsSection: View {
    let store: QuotaStore
    let settings: SettingsStore
    let onChange: () -> Void

    var body: some View {
        Section("AI 額度") {
            Toggle("在選單列顯示 AI 額度圖示", isOn: Binding(
                get: { settings.quotaEnabled },
                set: { enabled in
                    settings.quotaEnabled = enabled
                    store.updateActivation()
                    onChange()
                }
            ))
            .accessibilityIdentifier("quota-status-item-toggle")
            VStack(alignment: .leading, spacing: 6) {
                Text("只有按「更新額度」時才會用這台已登入的官方 CLI 查詢。已用百分比與擷取時間會透過 iCloud Drive 同步給其他 Mac；查詢結果附帶的帳號資訊會先加密。")
                Text("Claude、Antigravity 與 Cursor Ultra 不提供帳號資訊，各台登入不同帳號時無法分辨。帳號未確認且較舊的讀數不會顯示，即使它可能屬於另一個帳號。")
                Text("關閉後不再讀取、寫入或查詢，已放在 iCloud Drive 的額度檔不會刪除。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    let now = Date()
    let at = Int64(now.timeIntervalSince1970) - 600
    QuotaPanel(
        readings: [
            .codex: [QuotaReading(service: .codex, capturedAt: at, windows: [
                QuotaWindow(kind: .fiveHours, used: 40, resets: at + 7_200),
                QuotaWindow(kind: .week, used: 15, resets: at + 300_000),
            ], account: QuotaAccount(id: "sample-1234"), isLocal: true)],
            .claude: [QuotaReading(service: .claude, capturedAt: at, windows: [
                QuotaWindow(kind: .fiveHours, used: 80, resets: at + 60),
            ], isLocal: false)],
        ],
        failures: [.cursor: .unrecognizedPlan, .claude: .timedOut],
        isRefreshing: false,
        isSynced: true,
        now: now,
        refresh: {}
    )
    .padding(12)
    .frame(width: QuotaDetailView.panelWidth)
    .chorusPanelSurface()
}
