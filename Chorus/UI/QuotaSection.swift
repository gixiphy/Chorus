import AppKit
import ChorusCore
import SwiftUI

/// 額度圖示點開的獨立詳情頁。
struct QuotaDetailView: View {
    nonisolated static let panelWidth: CGFloat = 360
    static let symbolName = "gauge.with.dots.needle.50percent"

    let store: QuotaStore
    var maxHeight: CGFloat = 900
    var displayMode: QuotaDisplayMode = .rotate
    var onHeightChange: (CGFloat) -> Void = { _ in }

    var body: some View {
        QuotaPanelLayout(maxHeight: maxHeight) {
            ScrollView(.vertical) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    QuotaPanel(
                        readings: store.readings,
                        localAccounts: store.localAccounts,
                        failures: store.failures,
                        isRefreshing: store.isRefreshing,
                        isSynced: store.isSynced,
                        now: max(context.date, Date()),
                        displayMode: displayMode,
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
    let localAccounts: [QuotaService: String]
    let failures: [QuotaService: QuotaFailure]
    let isRefreshing: Bool
    let isSynced: Bool?
    let now: Date
    var displayMode: QuotaDisplayMode = .rotate
    let refresh: () -> Void

    /// 詳情頁標出的外圈視窗，與選單列用同一套選值。
    static func markedRing(service: QuotaService, readings: [QuotaReading], mode: QuotaDisplayMode, now: Date) -> QuotaRingValue? {
        guard mode.shows(service) else { return nil }
        return QuotaRingSelection.value(for: service, readings: readings, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let flat = QuotaService.allCases.flatMap { readings[$0] ?? [] }
            let captions = QuotaText.captureCaptions(flat)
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
            if let shared = captions.shared {
                Text(verbatim: shared)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityIdentifier("quota-capture-shared")
            }
            ForEach(QuotaService.allCases, id: \.self) { service in
                Divider()
                QuotaServiceRow(
                    service: service,
                    readings: readings[service] ?? [],
                    localID: localAccounts[service],
                    failure: failures[service],
                    now: now,
                    displayMode: displayMode,
                    captions: captions
                )
            }
        }
    }
}

private struct QuotaServiceRow: View {
    let service: QuotaService
    let readings: [QuotaReading]
    let localID: String?
    let failure: QuotaFailure?
    let now: Date
    let displayMode: QuotaDisplayMode
    let captions: QuotaText.CaptureCaptions

    var body: some View {
        let accounts = QuotaText.accountCount(readings)
        let ring = QuotaPanel.markedRing(service: service, readings: readings, mode: displayMode, now: now)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    if let page = QuotaText.usagePage(service, localID: localID) {
                        NSWorkspace.shared.open(page)
                    }
                } label: {
                    HStack(spacing: 6) {
                        QuotaServiceIcon(service: service)
                        Text(verbatim: QuotaText.name(service))
                            .font(.callout)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(Text("開啟用量頁"))
                .accessibilityHint(Text("開啟用量頁"))
                .accessibilityIdentifier("quota-usage-\(service.rawValue)")
                if let ring {
                    HStack(spacing: 2) {
                        Image(systemName: "circle.circle")
                        Text(verbatim: QuotaText.rowLabel(service: service, kind: ring.kind, lane: nil))
                            .lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(ChorusPanelChrome.secondaryText)
                    .help(Text("選單列外圈顯示這個視窗"))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: QuotaText.rowLabel(service: service, kind: ring.kind, lane: nil)))
                    .accessibilityHint(Text("選單列外圈顯示這個視窗"))
                    .accessibilityIdentifier("quota-ring-window-\(service.rawValue)")
                }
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
                    Text(verbatim: QuotaText.missing(failure))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                        QuotaReadingView(
                            reading: reading,
                            now: now,
                            ringWindow: ring?.rowIndex == index ? ring?.kind : nil,
                            caption: captions.rowCaption(for: reading)
                        )
                    }
                    if let failure, failure != .unsupported {
                        Text("這次更新失敗：\(QuotaText.reason(failure))")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(.leading, QuotaServiceIcon.size + 6)
        }
    }

}

/// 圖示取自 Orca（https://github.com/stablyai/orca，MIT），已內建在 QuotaIcons.xcassets；完整聲明見 ThirdPartyNotices.md。
struct QuotaServiceIcon: View {
    static let size: CGFloat = 16
    let service: QuotaService
    var side: CGFloat = QuotaServiceIcon.size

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
            .frame(width: side, height: side)
            // grok.png 是不透明白底，裁成圓角方塊。
            .clipShape(RoundedRectangle(cornerRadius: service == .heavy ? 3.5 * side / Self.size : 0, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 選單列的額度圖示，沿用系統監控的主弧加底弧。
/// 主弧是已用比例，底弧是同一視窗已過的時間比例，中間是服務圖示。
struct QuotaRingGlyph: View {
    struct Content: Hashable, Sendable {
        var service: QuotaService?
        /// nil 表示沒有有效讀數。
        var used: Double?
        /// 已過時間的整數百分比。
        var elapsed: Int?
        /// 選單列顯示的剩餘重置時間，例如「2天」。
        var remaining: String?

        init(service: QuotaService?, used: Double?, elapsed: Int? = nil, remaining: String? = nil) {
            self.service = service
            self.used = used
            self.elapsed = elapsed
            self.remaining = remaining
        }

        init(_ ring: QuotaRing, now: Date = Date()) {
            self.init(
                service: ring.service,
                used: ring.value?.used,
                elapsed: ring.value?.elapsed.map { Int($0.rounded()) },
                remaining: ring.value.flatMap { QuotaText.remaining($0.expiresAt, now: now) }
            )
        }
    }

    nonisolated static let side: CGFloat = 22
    private nonisolated static let unit = side / CGFloat(StatusIconGeometry.canvas)
    nonisolated static let center = CGPoint(
        x: CGFloat(StatusIconGeometry.ringCenterX) * unit,
        y: CGFloat(StatusIconGeometry.ringCenterY) * unit
    )
    nonisolated static let radius = CGFloat(StatusIconGeometry.ringRadius) * unit
    nonisolated static let lineWidth = CGFloat(StatusIconGeometry.ringLineWidth) * unit
    nonisolated static let iconSide: CGFloat = 10

    /// 額度是消耗型容量，沿用系統監控磁碟用量的門檻。
    nonisolated static func tint(for used: Double) -> SystemMonitorStatusItemTint {
        SystemMonitorStatusThresholdSet.default.disk.classify(used)?.tint ?? .unavailable
    }

    private nonisolated static func mainAngle(_ progress: Double) -> Double {
        StatusIconGeometry.mainArcStart + StatusIconGeometry.mainArcSweep * min(max(progress, 0), 1)
    }

    private nonisolated static func bottomAngle(_ progress: Double) -> Double {
        let start = StatusIconGeometry.bottomArcStart
        return start - (start - StatusIconGeometry.bottomArcEnd) * min(max(progress, 0), 1)
    }

    private nonisolated static func point(_ angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    /// 主弧與底弧上的點，`progress` 為 0…1。
    nonisolated static func mainPoint(_ progress: Double) -> CGPoint { point(mainAngle(progress)) }
    nonisolated static func bottomPoint(_ progress: Double) -> CGPoint { point(bottomAngle(progress)) }

    private static func path(from start: Double, to end: Double) -> Path {
        let steps = max(2, Int(abs(end - start) * 24))
        var path = Path()
        path.move(to: point(start))
        for step in 1...steps {
            path.addLine(to: point(start + (end - start) * Double(step) / Double(steps)))
        }
        return path
    }

    static func resolved(_ color: NSColor, dark: Bool) -> Color {
        var result = color
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB) ?? color
        }
        return Color(nsColor: result)
    }

    static func ink(dark: Bool) -> Color {
        dark ? .white : resolved(.labelColor, dark: false)
    }

    let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let ink = Self.ink(dark: dark)
        ZStack {
            Canvas { context, _ in
                let solid = StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round)
                let main = Self.path(from: Self.mainAngle(0), to: Self.mainAngle(1))
                let bottom = Self.path(from: Self.bottomAngle(0), to: Self.bottomAngle(1))
                guard let used = content.used else {
                    let dashed = StrokeStyle(lineWidth: Self.lineWidth, dash: [2, 2])
                    context.stroke(main, with: .color(ink.opacity(0.45)), style: dashed)
                    context.stroke(bottom, with: .color(ink.opacity(0.45)), style: dashed)
                    return
                }
                let track = GraphicsContext.Shading.color(ink.opacity(StatusIcon.inactiveTrackAlpha))
                context.stroke(main, with: track, style: solid)
                context.stroke(bottom, with: track, style: solid)
                if used > 0 {
                    let tint = SystemMonitorStatusPalette.menuBar(Self.tint(for: used), colorMode: .status, isText: false)
                    context.stroke(Self.path(from: Self.mainAngle(0), to: Self.mainAngle(used / 100)),
                                   with: .color(Self.resolved(tint, dark: dark)), style: solid)
                }
                if let elapsed = content.elapsed, elapsed > 0 {
                    context.stroke(Self.path(from: Self.bottomAngle(0), to: Self.bottomAngle(Double(elapsed) / 100)),
                                   with: .color(ink), style: solid)
                }
            }
            Group {
                if let service = content.service {
                    QuotaServiceIcon(service: service, side: Self.iconSide)
                } else {
                    Image(systemName: QuotaDetailView.symbolName)
                        .resizable()
                        .scaledToFit()
                        .frame(width: Self.iconSide, height: Self.iconSide)
                }
            }
            .foregroundStyle(ink)
            .position(Self.center)
        }
        .frame(width: Self.side, height: Self.side)
    }
}

/// 一組或並列多組額度，版面與系統監控的雙行欄位一致。
struct QuotaRingStrip: View {
    static let spacing: CGFloat = 6
    static let padding: CGFloat = 4
    static let valueSpacing: CGFloat = 3
    static let valueFontSize = NetPairMetrics.fontSize
    /// 固定寬度，輪顯換服務時選單列不會跳動。
    static let valueWidth = max(
        StatusValueMetrics.percentWidth,
        StatusValueMetrics.width(samples: ["100天", "23時", "59分"], fontSize: valueFontSize)
    )
    static let itemWidth = QuotaRingGlyph.side + valueSpacing + valueWidth

    let rings: [QuotaRingGlyph.Content]
    @Environment(\.colorScheme) private var colorScheme

    static func width(count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * itemWidth + CGFloat(count - 1) * spacing + padding * 2
    }

    var body: some View {
        let text = QuotaRingGlyph.resolved(.labelColor, dark: colorScheme == .dark)
        HStack(spacing: Self.spacing) {
            ForEach(rings.indices, id: \.self) { index in
                let ring = rings[index]
                HStack(spacing: Self.valueSpacing) {
                    QuotaRingGlyph(content: ring)
                    VStack(alignment: .leading, spacing: 0) {
                        value(ring.used.map(QuotaText.percent), text)
                        value(ring.remaining, text)
                    }
                }
            }
        }
        .padding(.horizontal, Self.padding)
        .frame(width: Self.width(count: rings.count), height: QuotaRingGlyph.side)
    }

    private func value(_ text: String?, _ color: Color) -> some View {
        let height = QuotaRingGlyph.side / 2
        return Text(verbatim: text ?? "—")
            .font(.system(size: Self.valueFontSize, weight: .medium).monospacedDigit())
            .foregroundStyle(color)
            .frame(width: Self.valueWidth, alignment: .trailing)
            .lineLimit(1)
            .statusTextCentred(fontSize: Self.valueFontSize, weight: .medium, height: height)
            .frame(height: height)
    }
}

private struct QuotaReadingView: View {
    let reading: QuotaReading
    let now: Date
    let ringWindow: QuotaWindowKind?
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let account = QuotaText.account(reading) {
                Text(verbatim: account)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(QuotaText.rows(reading).enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    if row.window.kind == ringWindow, row.lane == nil {
                        Text(verbatim: row.label)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(width: reading.service == .antigravity ? 78 : 60, alignment: .leading)
                            .help(Text("選單列外圈顯示這個視窗"))
                            .accessibilityHint(Text("選單列外圈顯示這個視窗"))
                    } else {
                        Text(verbatim: row.label)
                            .lineLimit(1)
                            .frame(width: reading.service == .antigravity ? 78 : 60, alignment: .leading)
                    }
                    if row.window.isExpired(capturedAt: reading.capturedAt, now: now) {
                        Text("已過重置時間，待更新")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView(value: row.window.used, total: 100)
                            .controlSize(.small)
                        Text(verbatim: QuotaText.percent(row.window.used))
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)
                        Text(verbatim: QuotaText.reset(row.window.resets))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 108, alignment: .trailing)
                    }
                }
                .font(.caption2)
            }
            if let caption {
                Text(verbatim: caption)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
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

    static func usagePage(_ service: QuotaService, localID: String?) -> URL? {
        switch service {
        case .heavy: URL(string: "https://grok.com/?_s=usage")
        case .cursor: URL(string: "https://cursor.com/dashboard/billing")
        case .claude: URL(string: "https://claude.ai/settings/usage")
        case .codex: URL(string: "https://chatgpt.com/settings/usage?tab=overview")
        case .antigravity: URL(string: "https://antigravity.google.com/remote?settingsOpen=true&settingsScreen=Usage")
        case .opencode:
            if let localID, Self.isOpenCodeWorkspaceID(localID) {
                URL(string: "https://opencode.ai/console/\(localID)/usage/me")
            } else {
                URL(string: "https://opencode.ai/console/go")
            }
        }
    }

    /// 只接受 ASCII 英數字、`-`、`_`，避免把不合格字串組進網址。
    static func isOpenCodeWorkspaceID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
                || byte == 45 || byte == 95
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
        case .geminiUnreadable: "Gemini · " + reason(.unreadable)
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

    struct Row: Equatable {
        var label: String
        var window: QuotaWindow
        var lane: QuotaExtraLane?
    }

    /// 畫面與測試共用。先列 windows，再依序 Cursor、第三方、Grok Bot。沒有值的列不出現。
    static func rows(_ reading: QuotaReading) -> [Row] {
        var rows = reading.windows.map { window in
            Row(
                label: rowLabel(service: reading.service, kind: window.kind, lane: nil, claude: reading.isAntigravityClaude),
                window: window, lane: nil
            )
        }
        let order: [QuotaExtraLane] = [.cursor, .thirdParty, .grokBot]
        for lane in order {
            guard let extra = reading.extras?.first(where: { $0.lane == lane }) else { continue }
            rows.append(Row(label: rowLabel(service: reading.service, kind: extra.kind, lane: lane), window: extra.window, lane: lane))
        }
        return rows
    }

    /// Antigravity 的兩組共用視窗長度，要帶組名才分得出來。
    static func window(_ kind: QuotaWindowKind, service: QuotaService, claude: Bool = false) -> String {
        rowLabel(service: service, kind: kind, lane: nil, claude: claude)
    }

    static func rowLabel(service: QuotaService?, kind: QuotaWindowKind, lane: QuotaExtraLane?, claude: Bool = false) -> String {
        if let lane {
            switch lane {
            case .cursor: return "Cursor"
            case .thirdParty: return String(localized: "第三方")
            case .grokBot: return "Grok Bot"
            }
        }
        if service == .cursor, kind == .month { return String(localized: "總計") }
        if service == .antigravity { return (claude ? "Claude " : "Gemini ") + window(kind) }
        return window(kind)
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

    /// 選單列用的剩餘重置時間。大於一天用天，小於一天用時，小於一小時用分。
    static func remaining(_ expiresAt: Date, now: Date) -> String? {
        let seconds = Int(expiresAt.timeIntervalSince(now))
        guard seconds > 0 else { return nil }
        if seconds >= 86_400 { return "\(seconds / 86_400)天" }
        if seconds >= 3_600 { return "\(seconds / 3_600)時" }
        return "\(max(1, seconds / 60))分"
    }

    /// 提示用的剩餘時間。超過一天為天加時，不到一天為時加分。
    static func remainingSpan(_ expiresAt: Date, now: Date) -> String? {
        let seconds = Int(expiresAt.timeIntervalSince(now))
        guard seconds > 0 else { return nil }
        if seconds >= 86_400 {
            let days = seconds / 86_400
            let hours = (seconds % 86_400) / 3_600
            return hours == 0 ? "\(days)天" : "\(days)天\(hours)時"
        }
        let hours = seconds / 3_600
        let minutes = max(hours == 0 ? 1 : 0, (seconds % 3_600) / 60)
        if hours == 0 { return "\(minutes)分" }
        return minutes == 0 ? "\(hours)時" : "\(hours)時\(minutes)分"
    }

    /// 倒數顯示下一次要改數字的時間。天加時每小時改，時加分每分鐘改。
    static func nextRemainingChange(_ expiresAt: Date, now: Date) -> Date? {
        let seconds = expiresAt.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let unit: TimeInterval = seconds >= 86_400 ? 3_600 : 60
        let into = seconds.truncatingRemainder(dividingBy: unit)
        return now.addingTimeInterval(into == 0 ? unit : into)
    }

    static func account(_ reading: QuotaReading) -> String? {
        reading.account?.id
    }

    static func captured(_ reading: QuotaReading) -> String {
        captureCaptions([reading]).shared ?? ""
    }

    /// 面板的擷取說明。比較來源與實際擷取秒數，不比較格式化後的分鐘文字。
    struct CaptureCaptions: Equatable {
        var shared: String?
        var rows: [String: String]

        func rowCaption(for reading: QuotaReading) -> String? {
            rows[QuotaText.captureKey(reading)]
        }
    }

    static func captureKey(_ reading: QuotaReading) -> String {
        "\(reading.service.rawValue)|\(reading.deviceID)|\(reading.capturedAt)|\(reading.account?.id ?? "")|\(reading.isLocal)"
    }

    static func captureCaptions(_ readings: [QuotaReading]) -> CaptureCaptions {
        guard !readings.isEmpty else { return CaptureCaptions(shared: nil, rows: [:]) }

        struct Identity: Hashable {
            var isLocal: Bool
            var deviceID: String
            var capturedAt: Int64
        }

        let remoteIDs = Array(Set(readings.filter { !$0.isLocal }.map(\.deviceID))).sorted()
        func source(_ reading: QuotaReading) -> String {
            if reading.isLocal { return String(localized: "這台") }
            if remoteIDs.count >= 2, let index = remoteIDs.firstIndex(of: reading.deviceID) {
                return String(localized: "其他 Mac \(index + 1)")
            }
            return String(localized: "其他 Mac")
        }
        func identity(_ reading: QuotaReading) -> Identity {
            Identity(isLocal: reading.isLocal, deviceID: reading.isLocal ? "" : reading.deviceID, capturedAt: reading.capturedAt)
        }
        func caption(_ reading: QuotaReading, seconds: Bool) -> String {
            let stamp = seconds ? timeWithSeconds(reading.capturedAt) : time(reading.capturedAt)
            return String(localized: "\(source(reading)) · \(stamp) 擷取")
        }

        var counts: [Identity: Int] = [:]
        var representatives: [Identity: QuotaReading] = [:]
        for reading in readings {
            let key = identity(reading)
            counts[key, default: 0] += 1
            if representatives[key] == nil { representatives[key] = reading }
        }
        let sharedIdentity = counts.max { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            if lhs.key.capturedAt != rhs.key.capturedAt { return lhs.key.capturedAt < rhs.key.capturedAt }
            return !lhs.key.isLocal && rhs.key.isLocal
        }!.key

        let minuteTexts = representatives.values.map { caption($0, seconds: false) }
        let showSeconds = Set(minuteTexts).count < representatives.count
        var rows: [String: String] = [:]
        for reading in readings where identity(reading) != sharedIdentity {
            rows[captureKey(reading)] = caption(reading, seconds: showSeconds)
        }
        let sharedReading = representatives[sharedIdentity]!
        return CaptureCaptions(shared: caption(sharedReading, seconds: showSeconds), rows: rows)
    }

    static func timeWithSeconds(_ seconds: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M/d HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
    }

    /// 選單列提示與 VoiceOver 共用，不含帳號資訊。
    static func ringLabel(_ rings: [QuotaRing], now: Date = Date()) -> String {
        let lines = rings.map { ring -> String in
            var parts = ring.service.map { [name($0)] } ?? []
            if let value = ring.value {
                parts.append(rowLabel(service: ring.service, kind: value.kind, lane: nil))
                parts.append(String(localized: "已用 \(percent(value.used))"))
                if let span = remainingSpan(value.expiresAt, now: now) {
                    parts.append(String(localized: "還有 \(span)"))
                }
                if let failure = value.failure {
                    parts.append(String(localized: "這次更新失敗：\(reason(failure))"))
                }
            } else {
                parts.append(String(localized: "沒有可用讀數"))
            }
            return parts.joined(separator: " · ")
        }
        return ([String(localized: "AI 額度")] + lines).joined(separator: "\n")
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
            Picker("圖示顯示方式", selection: Binding(
                get: { settings.quotaDisplayMode },
                set: { mode in
                    settings.quotaDisplayMode = mode
                    onChange()
                }
            )) {
                Text("輪顯（多模型）").tag(QuotaDisplayMode.rotate)
                Text("並列（多模型）").tag(QuotaDisplayMode.sideBySide)
                Divider()
                ForEach(QuotaService.allCases, id: \.self) { service in
                    Text(verbatim: QuotaText.name(service)).tag(QuotaDisplayMode.service(service))
                }
            }
            .pickerStyle(.menu)
            .disabled(!settings.quotaEnabled)
            .accessibilityIdentifier("quota-display-mode-picker")
            VStack(alignment: .leading, spacing: 6) {
                Text("按「更新額度」時，以及偵測到 CLI 工作結束後，會用這台已登入的官方 CLI 查詢。已用百分比與擷取時間會透過 iCloud Drive 同步給其他 Mac；查詢結果附帶的帳號資訊會先加密。")
                Text("Antigravity 不提供帳號資訊，其他服務也可能查不到；查不到時無法分辨各台登入的不同帳號。沒有帳號資訊且較舊的讀數不會顯示，即使它可能屬於另一個帳號。")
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
            .antigravity: [
                QuotaReading(service: .antigravity, capturedAt: at, windows: [
                    QuotaWindow(kind: .fiveHours, used: 11, resets: at + 9_000),
                    QuotaWindow(kind: .week, used: 22, resets: at + 300_000),
                ], isLocal: true),
                QuotaReading(service: .antigravity, capturedAt: at, windows: [
                    QuotaWindow(kind: .fiveHours, used: 33),
                    QuotaWindow(kind: .week, used: 44, resets: at + 400_000),
                ], isLocal: true, isAntigravityClaude: true),
            ],
        ],
        localAccounts: [.codex: "sample-1234"],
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
