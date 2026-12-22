import AppKit
import ChorusCore
import SwiftUI

/// System-monitor panel: AirStats-style module list with 24h sparklines (Chorus-owned SwiftUI).
struct SystemMonitorDetailView: View {
    var enabled: Bool
    var sectionExpanded: Bool
    var metrics: Set<SystemMonitorMetric>
    /// Settings panel module order (including user drags); rows follow it.
    var panelModuleOrder: [SystemMonitorMetric] = SystemMonitorConfiguration.defaultPanelModuleOrder
    var snapshot: SystemMonitorSnapshot?
    /// Hysteresis-resolved tints for CPU / GPU / memory / disk headers.
    var statusLevels: SystemMonitorStatusLevels = .init()
    var history: SystemMonitorHistory = SystemMonitorHistory()
    var panelExpanded: Binding<Set<SystemMonitorMetric>>?
    var panelSystemExpanded: Binding<Bool>? = nil
    var processSortMode: Binding<SystemMonitorPreferences.ProcessSortMode>? = nil
    var updateIntervalSeconds: Int = 2
    var smcEnabled: Bool
    var smcUnavailable: Bool
    var smcUnavailableReason: SMCUnavailableReason?
    /// One takeover-status line in the temperature module. Nil keeps existing panels unchanged.
    var fanTakeoverStatus: String? = nil
    var fanTakeoverShowsHandBack = false
    var onFanTakeoverHandBack: (() -> Void)? = nil
    var showPeerSummaries: Bool
    var peers: [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]
    var onToggleExpanded: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    /// When true, show the settings footer (popover). Menu section hides it.
    var showsFooter: Bool = false
    /// Max ScrollView height before scrolling. Legacy menu chrome keeps 420.
    var maxScrollHeight: CGFloat = 420
    /// Popover host syncs `NSPopover.contentSize` from the measured ideal height.
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var localExpanded: Set<SystemMonitorMetric> = [.cpu, .memory]
    @State private var contentHeight: CGFloat = 0

    private var expandedBinding: Binding<Set<SystemMonitorMetric>> {
        panelExpanded ?? $localExpanded
    }

    private var rows: [SystemMonitorPanelRow] {
        var result = Self.panelRows(
            metrics: metrics,
            smcEnabled: smcEnabled,
            order: panelModuleOrder
        )
        if shouldHideBatteryModule {
            result.removeAll { $0 == .module(.battery) }
        }
        return result
    }

    /// Hide battery row when power has been sampled and there is neither internal battery nor UPS.
    private var shouldHideBatteryModule: Bool {
        guard let power = snapshot?.power else { return false }
        return !power.hasInternalBattery && power.battery == nil
    }

    private var showsUPSBattery: Bool {
        guard let power = snapshot?.power else { return false }
        return !power.hasInternalBattery && power.battery != nil
    }

    /// Visible header rows (modules) in settings order.
    /// Nested modules (分核心 CPU／磁碟 I/O／電池健康／Wi-Fi) stay inside their parent rows.
    static func panelRows(
        metrics: Set<SystemMonitorMetric>,
        smcEnabled: Bool,
        order: [SystemMonitorMetric] = SystemMonitorConfiguration.defaultPanelModuleOrder
    ) -> [SystemMonitorPanelRow] {
        SystemMonitorPanelLayout.rows(order: order, enabledMetrics: metrics, smcEnabled: smcEnabled)
    }

    /// Visible module rows for the given settings (test seam for M2–M8 / M9–M13).
    static func panelModules(
        metrics: Set<SystemMonitorMetric>,
        smcEnabled: Bool,
        order: [SystemMonitorMetric] = SystemMonitorConfiguration.defaultPanelModuleOrder
    ) -> [SystemMonitorMetric] {
        panelRows(metrics: metrics, smcEnabled: smcEnabled, order: order).compactMap(\.metric)
    }

    static func footerIntervalText(seconds: Int) -> String {
        String(localized: "每 \(seconds) 秒更新")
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
                    ForEach(Array(rows.enumerated()), id: \.element) { index, row in
                        if index > 0 {
                            separator(before: index)
                        }
                        switch row {
                        case .module(let module):
                            moduleRow(module)
                        }
                    }
                    if let panelSystemExpanded {
                        if !rows.isEmpty { panelSeparator(visible: true) }
                        systemModule(expanded: panelSystemExpanded)
                    }
                    if showPeerSummaries {
                        panelSeparator(visible: true)
                        peersModule
                    }
                }
                .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            // Concrete height so NSHostingController.preferredContentSize is not 1pt.
            .frame(height: scrollHeight)

            if showsFooter {
                panelSeparator(visible: true)
                footer
            }
        }
        .frame(width: SystemMonitorPanelDesign.panelWidth)
        .fixedSize(horizontal: true, vertical: true)
        .clipped()
        .background {
            // Report after layout without feeding contentSize changes back into
            // the same SwiftUI pass (that thrashed AX and hid module rows).
            GeometryReader { proxy in
                Color.clear
                    .preference(key: MonitorIdealHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(MonitorIdealHeightKey.self) { height in
            guard height > 1 else { return }
            onIdealHeightChange?(height)
        }
        .onDisappear {
            // Drop measured geometry so a closed panel does not keep the last
            // scroll extent alive across the next popover / Settings presentation.
            contentHeight = 0
            if panelExpanded == nil {
                localExpanded = [.cpu, .memory]
            }
        }
    }

    /// Scroll area height tracks content, capped by `maxScrollHeight`.
    /// Provisional 80pt until the first geometry pass so the popover can show.
    private var scrollHeight: CGFloat {
        let measured = contentHeight > 0 ? contentHeight : 80
        return min(measured, maxScrollHeight)
    }

    private func separator(before index: Int) -> some View {
        let visible = isExpanded(rows[index - 1]) || isExpanded(rows[index])
        return panelSeparator(visible: visible)
    }

    private func isExpanded(_ row: SystemMonitorPanelRow) -> Bool {
        switch row {
        case .module(let module): return expandedBinding.wrappedValue.contains(module)
        }
    }

    private func panelSeparator(visible: Bool) -> some View {
        Rectangle()
            .fill(visible ? SystemMonitorPanelDesign.Palette.separator : .clear)
            .frame(height: SystemMonitorPanelDesign.Space.hairline)
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .accessibilityHidden(true)
    }

    private func moduleRow(_ module: SystemMonitorMetric) -> some View {
        let expanded = expandedBinding.wrappedValue.contains(module)
        return VStack(alignment: .leading, spacing: 0) {
            rowHeader(
                identifier: module.rawValue,
                label: label(for: module),
                symbol: symbolName(for: module),
                expanded: expanded,
                value: headline(for: module),
                statusTint: statusTint(for: module),
                showsSummaryWhenExpanded: module == .processes,
                action: {
                    withAnimation(SystemMonitorPanelDesign.Motion.respectingAccessibility(
                        SystemMonitorPanelDesign.Motion.disclosure
                    )) {
                        var next = expandedBinding.wrappedValue
                        if expanded {
                            next.remove(module)
                        } else {
                            next.insert(module)
                        }
                        expandedBinding.wrappedValue = next
                    }
                }
            ) {
                trendColumn(for: module)
            }
            .contentShape(Rectangle())
            .chorusRenderProbe("monitor-module-\(module.rawValue)")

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
    private func trendColumn(for module: SystemMonitorMetric) -> some View {
        if module == .processes {
            Color.clear.frame(height: 1).accessibilityHidden(true)
        } else {
            sparkline(for: module)
                .frame(width: SystemMonitorPanelDesign.Row.trendWidth)
                .clipped()
                .background {
                    MonitorSparklineFrameAnchor(
                        identifier: "monitor-sparkline-\(module.rawValue)",
                        label: String(localized: "\(label(for: module)) 趨勢")
                    )
                }
        }
    }

    /// Whether the header's right-hand summary value is drawn.
    /// Expanded rows already show the same numbers in their detail, so the
    /// summary is hidden while expanded; collapsed rows (and fixed-open rows
    /// with `expanded == nil`, which have no collapsed state) keep it.
    static func showsHeadline(expanded: Bool?) -> Bool {
        expanded != true
    }

    private func statusTint(for module: SystemMonitorMetric) -> SystemMonitorStatusItemTint? {
        switch module {
        case .cpu: return statusLevels.cpu
        case .gpu: return statusLevels.gpu
        case .memory: return statusLevels.memory
        case .disk: return statusLevels.disk
        default: return nil
        }
    }

    /// Shared header for every panel row: fixed label, trend and value columns
    /// (`SystemMonitorPanelDesign.Row`). `expanded == nil` draws no chevron.
    private func rowHeader<Trend: View>(
        identifier: String,
        label: String,
        symbol: String,
        expanded: Bool?,
        value: String,
        statusTint: SystemMonitorStatusItemTint? = nil,
        showsSummaryWhenExpanded: Bool = false,
        wideSummary: Bool = false,
        action: (() -> Void)?,
        @ViewBuilder trend: () -> Trend
    ) -> some View {
        let iconColor = statusTint.flatMap(SystemMonitorStatusPalette.panel)
            ?? SystemMonitorPanelDesign.Palette.secondaryText
        let headlineColor = statusTint.flatMap(SystemMonitorStatusPalette.panelNSColor)
            ?? NSColor.labelColor
        // Formal NSView hosts the AX id so height / geometry tests can pressControl + frame.
        return ZStack(alignment: .leading) {
            if let action {
                MonitorModuleDisclosureButton(
                    identifier: "monitor-module-\(identifier)",
                    accessibilityLabel: label,
                    action: action
                )
            }
            HStack(spacing: SystemMonitorPanelDesign.Row.columnGap) {
                Group {
                    if let expanded {
                        Image(systemName: "chevron.right")
                            .font(SystemMonitorPanelDesign.Text.micro.weight(.semibold))
                            .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    } else {
                        Color.clear
                    }
                }
                .frame(width: SystemMonitorPanelDesign.Row.chevronWidth)
                Image(systemName: symbol)
                    .font(SystemMonitorPanelDesign.Text.sectionHeader)
                    .foregroundStyle(iconColor)
                    .frame(width: SystemMonitorPanelDesign.Row.iconWidth)
                MonitorModuleLabelTextField(
                    value: label,
                    identifier: "monitor-label-\(identifier)"
                )
                .frame(width: SystemMonitorPanelDesign.Row.labelWidth, alignment: .leading)
                if !wideSummary {
                    trend()
                        .frame(width: SystemMonitorPanelDesign.Row.trendWidth, alignment: .trailing)
                }
                Group {
                    if showsSummaryWhenExpanded || Self.showsHeadline(expanded: expanded) {
                        MonitorHeadlineTextField(
                            value: value,
                            identifier: "monitor-headline-\(identifier)",
                            textColor: headlineColor
                        )
                    } else {
                        // Keep the value column width so label/trend alignment
                        // does not shift when a row expands or collapses.
                        Color.clear
                    }
                }
                .frame(
                    width: SystemMonitorPanelDesign.Row.valueWidth + (wideSummary
                        ? SystemMonitorPanelDesign.Row.trendWidth + SystemMonitorPanelDesign.Row.columnGap : 0),
                    alignment: .trailing
                )
            }
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func sparkline(for module: SystemMonitorMetric) -> some View {
        let series: SystemMonitorHistory.Series? = {
            switch module {
            case .cpu: return .cpu
            case .gpu: return .gpu
            case .memory: return .memoryUsed
            case .network: return .netDown
            case .disk: return .diskFree
            case .battery: return .battery
            case .thermal: return hasThermalTemperature ? .tempC : .thermal
            // Top-list length is not a trend; the headline already shows the task total.
            case .processes: return nil
            default: return nil
            }
        }()
        if let series {
            let values = history.sparklineValues(for: series)
            let lo = values.compactMap { $0 }.min() ?? 0
            let hi = max(values.compactMap { $0 }.max() ?? 1, lo + 0.01)
            SystemMonitorSparkline(
                values: values,
                range: lo...hi,
                secondaryValues: module == .network ? history.sparklineValues(for: .netUp) : []
            )
        }
    }

    private func systemModule(expanded: Binding<Bool>) -> some View {
        TimelineView(.everyMinute) { _ in
            let uptime = Self.uptimeText(ProcessInfo.processInfo.systemUptime)
            VStack(alignment: .leading, spacing: 0) {
                rowHeader(
                    identifier: "system",
                    label: SystemMonitorDetailStrings.systemTitle,
                    symbol: "desktopcomputer",
                    expanded: expanded.wrappedValue,
                    value: uptime,
                    showsSummaryWhenExpanded: true,
                    wideSummary: true,
                    action: {
                        withAnimation(SystemMonitorPanelDesign.Motion.respectingAccessibility(
                            SystemMonitorPanelDesign.Motion.disclosure
                        )) {
                            expanded.wrappedValue.toggle()
                        }
                    }
                ) {
                    EmptyView()
                }
                .chorusRenderProbe("monitor-module-system")
                if expanded.wrappedValue {
                    let machine = SystemMonitorMachineInfoReader.local
                    let unknown = SystemMonitorDetailStrings.unknown
                    VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
                        detailRow(SystemMonitorDetailStrings.systemModel, machine.model ?? unknown,
                                  verbatim: true, field: "system-model")
                        detailRow(SystemMonitorDetailStrings.systemChip, machine.chip ?? unknown,
                                  verbatim: true, field: "system-chip")
                        detailRow("macOS", machine.macOSVersion ?? unknown,
                                  verbatim: true, field: "system-macos")
                        detailRow(SystemMonitorDetailStrings.systemUptime, uptime,
                                  verbatim: true, field: "system-uptime")
                    }
                    .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
                    .padding(.top, SystemMonitorPanelDesign.Space.xxs)
                    .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
                }
            }
            .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
        }
    }

    static func uptimeText(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return SystemMonitorDetailStrings.unknown }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        let language = Bundle.main.preferredLocalizations.first
            ?? Locale.preferredLanguages.first
            ?? "zh-Hant"
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: language)
        formatter.calendar = calendar
        return formatter.string(from: seconds) ?? SystemMonitorDetailStrings.unknown
    }

    @ViewBuilder
    private var peersModule: some View {
        // Fixed open: no disclosure chevron / collapse (b153 peers).
        rowHeader(
            identifier: "peers",
            label: String(localized: "其他裝置"),
            symbol: "laptopcomputer.and.iphone",
            expanded: nil,
            value: peers.isEmpty ? "—" : "\(peers.count)",
            action: nil
        ) {
            Color.clear
        }
        SystemMonitorPeerRows(show: true, peers: peers)
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
    }

    private var footer: some View {
        HStack {
            MonitorOpenSettingsButton {
                onOpenSettings?()
            }
            .frame(height: 22)
            .chorusRenderProbe("monitor-open-settings")
            Spacer()
            footerIntervalLabel
        }
        .padding(.horizontal, SystemMonitorPanelDesign.Space.s)
        .padding(.vertical, SystemMonitorPanelDesign.Space.xs)
        .chorusRenderProbe("monitor-footer-present")
    }

    /// Formal footer interval as `NSTextField` so tests read `stringValue` (drawn
    /// text) without a parallel preference / accessibilityLabel / probe token.
    @ViewBuilder
    private var footerIntervalLabel: some View {
        FooterIntervalTextField(seconds: updateIntervalSeconds)
    }
}

private struct MonitorIdealHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Formal module disclosure control — clear NSView so pressControl/frame work without painting strokes.
private struct MonitorModuleDisclosureButton: NSViewRepresentable {
    var identifier: String
    var accessibilityLabel: String
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> MonitorModuleAXView {
        let view = MonitorModuleAXView()
        view.onActivate = { [coordinator = context.coordinator] in coordinator.action() }
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(accessibilityLabel)
        return view
    }

    func updateNSView(_ view: MonitorModuleAXView, context: Context) {
        context.coordinator.action = action
        view.onActivate = { [coordinator = context.coordinator] in coordinator.action() }
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(accessibilityLabel)
    }

    final class Coordinator {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
    }
}

/// Non-drawing AX + hit target for module rows (NSButton fills painted into stray-stroke probes).
final class MonitorModuleAXView: NSView {
    var onActivate: (() -> Void)?

    override init(frame frameRect: NSRect = .zero) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
    }

    override func accessibilityPerformPress() -> Bool {
        onActivate?()
        return true
    }
}

/// Formal panel footer settings control — tests performClick this NSButton.
private struct MonitorOpenSettingsButton: NSViewRepresentable {
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let title = String(localized: "設定…")
        let button = NSButton(
            title: title,
            target: context.coordinator,
            action: #selector(Coordinator.clicked)
        )
        button.bezelStyle = .inline
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.font = NSFont.systemFont(ofSize: 11)
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityIdentifier("monitor-open-settings")
        button.setAccessibilityLabel(title)
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }
}

/// Drawn footer interval. `stringValue` is what the user sees.
private struct FooterIntervalTextField: NSViewRepresentable {
    var seconds: Int

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        field.textColor = .secondaryLabelColor
        field.setAccessibilityIdentifier("monitor-footer-interval")
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let text = SystemMonitorDetailView.footerIntervalText(seconds: seconds)
        if field.stringValue != text {
            field.stringValue = text
        }
    }
}

/// Module row label as `NSTextField` so 320pt geometry tests can measure frames.
private struct MonitorModuleLabelTextField: NSViewRepresentable {
    var value: String
    var identifier: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.setAccessibilityIdentifier(identifier)
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != value {
            field.stringValue = value
        }
        field.setAccessibilityIdentifier(identifier)
    }

    /// Never wider than the label column; long text truncates inside it.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTextField, context: Context) -> CGSize? {
        MonitorColumnTextSizing.size(for: field, proposal: proposal)
    }
}

/// Column-bounded sizing for row text fields: intrinsic width capped by the proposed
/// column width, so a long string truncates instead of pushing past its column.
enum MonitorColumnTextSizing {
    @MainActor
    static func size(for field: NSTextField, proposal: ProposedViewSize) -> CGSize {
        let intrinsic = field.intrinsicContentSize
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = min(ceil(intrinsic.width), max(0, proposed))
        } else {
            width = ceil(intrinsic.width)
        }
        return CGSize(width: width, height: ceil(intrinsic.height))
    }
}

/// Headline label whose VoiceOver value can differ from the drawn text
/// (stacked network rate reads as one phrase).
final class MonitorHeadlineNSTextField: NSTextField {
    var spokenValue: String?

    override func accessibilityValue() -> String? {
        spokenValue ?? super.accessibilityValue()
    }
}

/// Module headline as `NSTextField` so formal AX / stringValue reads lock plain text.
private struct MonitorHeadlineTextField: NSViewRepresentable {
    var value: String
    var identifier: String
    var textColor: NSColor = .labelColor

    func makeNSView(context: Context) -> MonitorHeadlineNSTextField {
        let field = MonitorHeadlineNSTextField(labelWithString: value)
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.textColor = textColor
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = Self.lineCount(value)
        field.cell?.truncatesLastVisibleLine = true
        field.toolTip = value
        field.setAccessibilityIdentifier(identifier)
        field.spokenValue = Self.spokenValue(value)
        field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        return field
    }

    func updateNSView(_ field: MonitorHeadlineNSTextField, context: Context) {
        if field.stringValue != value {
            field.stringValue = value
            field.maximumNumberOfLines = Self.lineCount(value)
            field.invalidateIntrinsicContentSize()
        }
        field.textColor = textColor
        field.toolTip = value
        field.setAccessibilityIdentifier(identifier)
        field.spokenValue = Self.spokenValue(value)
    }

    /// One line per `\n`-separated part (the network row stacks ↓ above ↑).
    static func lineCount(_ value: String) -> Int {
        max(1, value.split(separator: "\n", omittingEmptySubsequences: false).count)
    }

    /// VoiceOver reads the stacked network rate as one phrase, not two arrow glyphs.
    /// nil keeps AppKit's default (the drawn text) for single-line values.
    static func spokenValue(_ value: String) -> String? {
        let lines = value.split(separator: "\n").map(String.init)
        guard lines.count == 2, lines[0].hasPrefix("↓"), lines[1].hasPrefix("↑") else {
            return nil
        }
        let down = String(lines[0].dropFirst())
        let up = String(lines[1].dropFirst())
        return String(localized: "下行 \(down)，上行 \(up)")
    }

    /// Stays inside the value column; long values truncate (full text in the tooltip).
    /// Multi-line values (network ↓/↑) get one line of height per part.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: MonitorHeadlineNSTextField, context: Context) -> CGSize? {
        MonitorColumnTextSizing.size(for: field, proposal: proposal)
    }
}

/// Detail-row value as `NSTextField` so probes can lock Cached / threads / plain text.
struct MonitorDetailValueTextField: NSViewRepresentable {
    var value: String
    var identifier: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.textColor = .labelColor
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.cell?.truncatesLastVisibleLine = true
        field.toolTip = value
        field.setAccessibilityIdentifier(identifier)
        field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != value {
            field.stringValue = value
        }
        field.toolTip = value
        field.setAccessibilityIdentifier(identifier)
    }
}

extension SystemMonitorDetailView {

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
        SystemMonitorPanelLayout.panelLabel(
            for: module,
            smcEnabled: smcEnabled,
            upsOnly: showsUPSBattery
        )
    }

    /// Network headline on two lines (↓ above ↑) so the longest rates
    /// (「↓1000 MB/s」) show in full inside the value column instead of truncating.
    static func networkHeadline(_ network: NetworkRate) -> String {
        let down = SystemMonitorFormatting.rate(network.downBytesPerSecond)
        let up = SystemMonitorFormatting.rate(network.upBytesPerSecond)
        return "↓\(down)\n↑\(up)"
    }

    private var thermalStateText: String {
        switch snapshot?.power?.thermal {
        case .nominal: return String(localized: "正常")
        case .fair: return String(localized: "偏高")
        case .serious: return String(localized: "高")
        case .critical: return String(localized: "過熱")
        case .unknown, nil:
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .thermal)
        }
    }

    private var smcIsUnavailable: Bool {
        smcUnavailable || snapshot?.smcUnavailable != nil
    }

    private var hasThermalTemperature: Bool {
        smcEnabled && !smcIsUnavailable && SystemMonitorThermalPanel.hottestCelsius(snapshot?.smc) != nil
    }

    private func headline(for module: SystemMonitorMetric) -> String {
        if let state = snapshot?.states[module] {
            switch module {
            case .network:
                // Retained rate wins over warmingUp; only never-sampled shows「取樣中…」.
                if case .warmingUp = state, let network = snapshot?.network {
                    return Self.networkHeadline(network)
                }
                return SystemMonitorPlainText.text(for: state, metric: module)
            case .gpu:
                // Prefer a concrete GPU sample over a sticky unavailable left in
                // `states` by a later sampler partial that did not clear `gpu`.
                if case .percent(let value) = snapshot?.gpu {
                    return SystemMonitorFormatting.percent(value)
                }
                // Unreadable / unsupported GPU displays as 0%, not an error string.
                if case .unavailable = state {
                    return SystemMonitorFormatting.percent(0)
                }
                return SystemMonitorPlainText.text(for: state, metric: module)
            case .battery, .memory:
                return SystemMonitorPlainText.text(for: state, metric: module)
            default:
                break
            }
        }
        switch module {
        case .cpu:
            return SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan)
        case .gpu:
            switch snapshot?.gpu {
            case .percent(let value): return SystemMonitorFormatting.percent(value)
            case .unsupported:
                return SystemMonitorFormatting.percent(0)
            case nil:
                return SystemMonitorPlainText.text(for: .warmingUp, metric: .gpu)
            }
        case .memory:
            guard let memory = snapshot?.memory, memory.totalBytes > 0 else {
                return SystemMonitorPlainText.memoryUnavailable()
            }
            return SystemMonitorFormatting.bytes(memory.usedBytes)
        case .disk:
            guard let disk = snapshot?.disk else {
                return SystemMonitorPlainText.text(for: .warmingUp, metric: .disk)
            }
            return SystemMonitorFormatting.bytes(disk.availableBytes)
        case .network:
            guard let network = snapshot?.network else {
                return SystemMonitorPlainText.text(for: .warmingUp, metric: .network)
            }
            return Self.networkHeadline(network)
        case .battery:
            if let percent = snapshot?.power?.battery?.percent {
                return "\(percent)%"
            }
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .battery)
        case .thermal:
            return SystemMonitorThermalPanel.headline(
                thermalText: thermalStateText,
                smcEnabled: smcEnabled,
                smcUnavailable: smcIsUnavailable,
                reading: snapshot?.smc
            )
        case .processes:
            if let tasks = snapshot?.taskCounts?.tasks, tasks >= 0 {
                return SystemMonitorDetailStrings.processRunning(tasks)
            }
            return SystemMonitorDetailStrings.warmingUp
        default:
            return SystemMonitorPlainText.text(for: .warmingUp, metric: module)
        }
    }

    private static func integerString(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private static func batteryTimeText(minutes: Int?) -> String {
        guard let minutes, minutes > 0 else {
            return SystemMonitorPlainText.batteryTimeCalculating()
        }
        let hours = minutes / 60
        let mins = minutes % 60
        if hours > 0 {
            return String(localized: "約 \(hours) 小時 \(mins) 分")
        }
        return String(localized: "約 \(mins) 分")
    }

    @ViewBuilder
    private func detail(for module: SystemMonitorMetric) -> some View {
        switch module {
        case .cpu:
            usageBar(fraction: (snapshot?.cpu ?? 0) / 100)
            detailRow("使用率", SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan))
            // Expand-to-sample: cores render whenever this disclosure is open (cadence
            // only requests `.cpuCores` while expanded; legacy prefs toggle is ignored).
            SystemMonitorExtendedRows(metrics: [.cpuCores], snapshot: snapshot)
                .font(SystemMonitorPanelDesign.Text.label)
                .accessibilityIdentifier("monitor-nested-cpuCores")
                .chorusRenderProbe("monitor-nested-cpuCores")
            detailRow(
                SystemMonitorDetailStrings.loadAverage,
                SystemMonitorDetailStrings.loadAverageText(snapshot?.cpuLoadAverage),
                verbatim: true
            )
            if let threads = snapshot?.taskCounts?.threads {
                detailRow(
                    SystemMonitorDetailStrings.threads,
                    Self.integerString(threads),
                    verbatim: true
                )
            } else {
                detailRow(
                    SystemMonitorDetailStrings.threads,
                    SystemMonitorDetailStrings.unavailable,
                    verbatim: true
                )
            }
            SystemMonitorDetailHistory(
                series: .cpu,
                history: history,
                range: 0...100,
                accessibilityIdentifier: "monitor-cpu-history"
            )
            .padding(.top, SystemMonitorPanelDesign.Space.xxs)
        case .gpu:
            if case .percent(let value) = snapshot?.gpu {
                usageBar(fraction: value / 100)
                detailRow("使用率", SystemMonitorFormatting.percent(value))
            } else if case .unsupported = snapshot?.gpu {
                usageBar(fraction: 0)
                detailRow("使用率", SystemMonitorFormatting.percent(0))
            } else if case .unavailable(.gpuNotExposed) = snapshot?.states[.gpu] {
                usageBar(fraction: 0)
                detailRow("使用率", SystemMonitorFormatting.percent(0))
            } else {
                detailRow("使用率", headline(for: .gpu))
            }
            if let detail = snapshot?.gpuDetail {
                if let renderer = detail.rendererPercent {
                    detailRow(
                        SystemMonitorDetailStrings.gpuRenderer,
                        SystemMonitorFormatting.percent(renderer),
                        verbatim: true
                    )
                }
                if let tiler = detail.tilerPercent {
                    detailRow(
                        SystemMonitorDetailStrings.gpuTiler,
                        SystemMonitorFormatting.percent(tiler),
                        verbatim: true
                    )
                }
                if let memoryText = SystemMonitorDetailStrings.gpuMemoryValue(
                    inUse: detail.inUseSystemMemoryBytes,
                    allocated: detail.allocSystemMemoryBytes
                ) {
                    if let inUse = detail.inUseSystemMemoryBytes,
                       let allocated = detail.allocSystemMemoryBytes,
                       allocated > 0 {
                        usageBar(fraction: Double(inUse) / Double(allocated))
                    }
                    detailRow(
                        SystemMonitorDetailStrings.gpuMemory,
                        memoryText,
                        verbatim: true
                    )
                } else if let inUse = detail.inUseSystemMemoryBytes {
                    // Denominator missing: show the valued reading only.
                    detailRow(
                        SystemMonitorDetailStrings.gpuMemory,
                        SystemMonitorFormatting.bytes(inUse),
                        verbatim: true
                    )
                }
            }
            SystemMonitorDetailHistory(
                series: .gpu,
                history: history,
                range: 0...100,
                accessibilityIdentifier: "monitor-gpu-history"
            )
            .padding(.top, SystemMonitorPanelDesign.Space.xxs)
        case .memory:
            if let memory = snapshot?.memory, memory.totalBytes > 0 {
                memoryCompositionBar(memory.compositionFractions())
                memoryCompositionLegend(memory)
                if let pressure = memory.pressure {
                    detailRow(
                        SystemMonitorDetailStrings.memoryPressure,
                        SystemMonitorDetailStrings.memoryPressureValue(
                            level: pressure,
                            availablePercent: memory.availablePercent
                        ),
                        verbatim: true
                    )
                    let barFraction = (memory.availablePercent.map { Double(100 - $0) }
                        ?? pressure.percentEstimate) / 100
                    usageBar(fraction: barFraction)
                }
                detailRow(
                    SystemMonitorDetailStrings.memorySwap,
                    SystemMonitorFormatting.bytes(memory.swapUsedBytes),
                    verbatim: true
                )
                detailRow(
                    SystemMonitorDetailStrings.memoryTotal,
                    SystemMonitorFormatting.bytes(memory.totalBytes),
                    verbatim: true
                )
                SystemMonitorDetailHistory(
                    series: .memoryUsedPercent,
                    history: history,
                    range: 0...100,
                    accessibilityIdentifier: "monitor-memory-history"
                )
                .padding(.top, SystemMonitorPanelDesign.Space.xxs)
            } else {
                detailRow("記憶體", SystemMonitorPlainText.memoryUnavailable())
            }
        case .disk:
            let volumes = snapshot?.diskVolumes
            if let volumes, !volumes.isEmpty {
                ForEach(volumes) { volume in
                    diskVolumeBlock(volume)
                }
            } else if let disk = snapshot?.disk, disk.totalBytes > 0 {
                diskVolumeBlock(
                    DiskVolumeInfo(
                        id: "root",
                        path: "/",
                        capacity: disk,
                        isRoot: true,
                        isExternal: false
                    )
                )
            } else {
                detailRow("磁碟", SystemMonitorPlainText.text(for: .warmingUp, metric: .disk))
            }
            if metrics.contains(.diskIO) {
                SystemMonitorExtendedRows(metrics: [.diskIO], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-diskIO")
                    .chorusRenderProbe("monitor-nested-diskIO")
                SystemMonitorDetailHistory(
                    series: .diskRead,
                    history: history,
                    secondarySeries: .diskWrite,
                    valueFormat: .rate,
                    accessibilityIdentifier: "monitor-diskIO-history"
                )
                .padding(.top, SystemMonitorPanelDesign.Space.xxs)
            } else {
                Text(SystemMonitorPlainText.text(for: .unavailable(.metricOff), metric: .diskIO))
                    .font(SystemMonitorPanelDesign.Text.label)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            }
        case .network:
            if let network = snapshot?.network {
                detailRow(
                    SystemMonitorDetailStrings.networkDownload,
                    SystemMonitorFormatting.rate(network.downBytesPerSecond),
                    verbatim: true
                )
                detailRow(
                    SystemMonitorDetailStrings.networkUpload,
                    SystemMonitorFormatting.rate(network.upBytesPerSecond),
                    verbatim: true
                )
                if let address = network.localAddress, !address.isEmpty {
                    detailRow(
                        SystemMonitorDetailStrings.networkLocalIP,
                        address,
                        verbatim: true
                    )
                }
            } else if let state = snapshot?.states[.network] {
                detailRow(
                    "網路",
                    "",
                    wrappingNote: SystemMonitorPlainText.text(for: state, metric: .network)
                )
            } else {
                detailRow(
                    "網路",
                    "",
                    wrappingNote: SystemMonitorPlainText.text(for: .warmingUp, metric: .network)
                )
            }
            if let primary = snapshot?.primaryInterface, !primary.isEmpty {
                detailRow("主要介面", primary)
            }
            if metrics.contains(.wifiSignal) {
                SystemMonitorExtendedRows(metrics: [.wifiSignal], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-wifiSignal")
                    .chorusRenderProbe("monitor-nested-wifiSignal")
            }
            SystemMonitorDetailHistory(
                series: .netDown,
                history: history,
                secondarySeries: .netUp,
                valueFormat: .rate,
                accessibilityIdentifier: "monitor-network-history"
            )
            .padding(.top, SystemMonitorPanelDesign.Space.xxs)
        case .battery:
            batteryDetail
            if snapshot?.power?.battery?.onAC == true {
                detailRow(
                    SystemMonitorDetailStrings.batteryAdapter, batteryAdapterText,
                    verbatim: true, field: "battery-adapter"
                )
            }
            SystemMonitorDetailHistory(
                series: .battery,
                history: history,
                accessibilityIdentifier: "monitor-battery-history"
            )
            .padding(.top, SystemMonitorPanelDesign.Space.xxs)
            // Battery health needs AppleSmartBattery — skip on UPS-only / desktop Macs.
            if metrics.contains(.batteryHealth), snapshot?.power?.hasInternalBattery == true {
                SystemMonitorExtendedRows(metrics: [.batteryHealth], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-batteryHealth")
                    .chorusRenderProbe("monitor-nested-batteryHealth")
            }
        case .thermal:
            let lines = SystemMonitorThermalPanel.detailLines(
                thermalText: thermalStateText,
                smcEnabled: smcEnabled,
                smcUnavailable: smcIsUnavailable,
                reading: snapshot?.smc
            )
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line {
                case .pressure(let value):
                    detailRow(
                        SystemMonitorDetailStrings.thermalPressure, value,
                        verbatim: true, field: "thermal-pressure"
                    )
                case .row(let title, let value):
                    detailRow(title, value)
                case .fan(let number, let value):
                    detailRow(
                        SystemMonitorDetailStrings.thermalFan(number), value,
                        verbatim: true, field: "thermal-fan-\(number)"
                    )
                case .note(let text):
                    Text(verbatim: text)
                        .font(SystemMonitorPanelDesign.Text.label)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                        .accessibilityIdentifier("monitor-detail-thermal-note")
                }
            }
            if let fanTakeoverStatus {
                Text(verbatim: fanTakeoverStatus)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .accessibilityIdentifier("monitor-detail-fan-takeover")
                if fanTakeoverShowsHandBack, let onFanTakeoverHandBack {
                    Button("立即交還系統", action: onFanTakeoverHandBack)
                        .font(SystemMonitorPanelDesign.Text.label)
                        .accessibilityIdentifier("monitor-detail-fan-takeover-hand-back")
                }
            }
            if hasThermalTemperature {
                SystemMonitorDetailHistory(
                    series: .tempC,
                    history: history,
                    valueFormat: .temperature,
                    accessibilityIdentifier: "monitor-thermal-history"
                )
                .padding(.top, SystemMonitorPanelDesign.Space.xxs)
            }
        case .processes:
            // Task total lives in the header (「行程總數」); detail is the Top-5 table.
            SystemMonitorExtendedRows(
                metrics: [.processes],
                snapshot: snapshot,
                processSortMode: processSortMode
            )
                .font(SystemMonitorPanelDesign.Text.label)
                .accessibilityIdentifier("monitor-nested-processes")
                .chorusRenderProbe("monitor-nested-processes")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func diskVolumeBlock(_ volume: DiskVolumeInfo) -> some View {
        let capacity = volume.capacity
        let used = capacity.occupiedBytes
        if capacity.totalBytes > 0 {
            usageBar(fraction: Double(used) / Double(capacity.totalBytes))
        }
        let title: String = {
            if let name = capacity.volumeName, !name.isEmpty {
                return name
            }
            return volume.path
        }()
        detailRow("卷宗", title)
        detailRow(
            SystemMonitorDetailStrings.diskCapacity(
                used: SystemMonitorFormatting.bytes(used),
                total: SystemMonitorFormatting.bytes(capacity.totalBytes)
            ),
            SystemMonitorDetailStrings.diskFree(SystemMonitorFormatting.bytes(capacity.availableBytes)),
            verbatim: true
        )
        if let clearable = capacity.clearableBytes, clearable > 0 {
            detailRow("可清除", SystemMonitorFormatting.bytes(clearable))
        }
    }

    private func memoryCompositionBar(_ fractions: MemoryCompositionFractions) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            HStack(spacing: 1) {
                compositionSegment(width: width * fractions.app, opacity: 0.95)
                compositionSegment(width: width * fractions.wired, opacity: 0.75)
                compositionSegment(width: width * fractions.compressed, opacity: 0.55)
                compositionSegment(width: width * fractions.remainder, opacity: 0.22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(
                    cornerRadius: SystemMonitorPanelDesign.Radius.bar,
                    style: .continuous
                )
                .fill(SystemMonitorPanelDesign.Palette.track)
            )
            .clipShape(
                RoundedRectangle(
                    cornerRadius: SystemMonitorPanelDesign.Radius.bar,
                    style: .continuous
                )
            )
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func compositionSegment(width: CGFloat, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(ChorusPanelChrome.barFill.opacity(opacity))
            .frame(width: max(0, width))
    }

    @ViewBuilder
    private func memoryCompositionLegend(_ memory: MemoryUsage) -> some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xxs) {
            if let app = memory.appBytes {
                detailRow(
                    SystemMonitorDetailStrings.memoryApp,
                    SystemMonitorFormatting.bytes(app),
                    verbatim: true
                )
            }
            if let wired = memory.wiredBytes {
                detailRow(
                    SystemMonitorDetailStrings.memoryWired,
                    SystemMonitorFormatting.bytes(wired),
                    verbatim: true
                )
            }
            detailRow(
                SystemMonitorDetailStrings.memoryCompressed,
                SystemMonitorFormatting.bytes(memory.compressedBytes),
                verbatim: true
            )
            if let cached = memory.cachedBytes {
                detailRow(
                    SystemMonitorDetailStrings.memoryCachedReclaimable,
                    SystemMonitorFormatting.bytes(cached),
                    verbatim: true
                )
            } else {
                detailRow(
                    SystemMonitorDetailStrings.memoryCached,
                    SystemMonitorPlainText.cachedUnavailable(),
                    verbatim: true
                )
            }
        }
    }

    @ViewBuilder
    private var batteryDetail: some View {
        if let power = snapshot?.power, !power.hasInternalBattery, let battery = power.battery {
            // UPS via IOPowerSources: percent, power source, remaining time when provided.
            if let percent = battery.percent {
                usageBar(fraction: Double(percent) / 100)
            }
            detailRow(
                "電量",
                battery.percent.map { "\($0)%" } ?? SystemMonitorPlainText.batteryTimeCalculating()
            )
            detailRow("電力來源", upsPowerSourceText(battery))
            if let minutes = upsRemainingMinutes(battery) {
                detailRow("剩餘時間", Self.batteryTimeText(minutes: minutes))
            }
        } else if let power = snapshot?.power, !power.hasInternalBattery {
            EmptyView()
        } else if let battery = snapshot?.power?.battery {
            if let percent = battery.percent {
                usageBar(fraction: Double(percent) / 100)
            }
            detailRow("電量", battery.percent.map { "\($0)%" } ?? SystemMonitorPlainText.batteryTimeCalculating())
            if battery.isCharging == true {
                detailRow(
                    SystemMonitorDetailStrings.batteryState, SystemMonitorDetailStrings.batteryCharging,
                    verbatim: true, field: "battery-state"
                )
                detailRow("剩餘時間", Self.batteryTimeText(minutes: battery.minutesToFull))
            } else if battery.onAC == true {
                detailRow(
                    SystemMonitorDetailStrings.batteryState, SystemMonitorDetailStrings.batteryPluggedIn,
                    verbatim: true, field: "battery-state"
                )
            } else {
                detailRow(
                    SystemMonitorDetailStrings.batteryState, SystemMonitorDetailStrings.batteryDischarging,
                    verbatim: true, field: "battery-state"
                )
                detailRow("剩餘時間", Self.batteryTimeText(minutes: battery.minutesToEmpty))
            }
        } else {
            detailRow("電池", SystemMonitorPlainText.text(for: .warmingUp, metric: .battery))
        }
    }

    private var batteryAdapterText: String {
        let adapter = snapshot?.power?.battery?.adapter
        let watts = adapter?.watts.map { "\($0.formatted(.number)) W" }
        let fields = [adapter?.name, watts].compactMap { $0 }
        return fields.isEmpty ? SystemMonitorDetailStrings.unknown : fields.joined(separator: " · ")
    }

    private func upsPowerSourceText(_ battery: BatteryDetail) -> String {
        if battery.onAC == true {
            return String(localized: "電源轉接器")
        }
        if battery.onAC == false {
            return String(localized: "UPS 電池")
        }
        return "—"
    }

    /// Only surface remaining time when IOPowerSources provided a positive estimate.
    private func upsRemainingMinutes(_ battery: BatteryDetail) -> Int? {
        if battery.isCharging == true, let minutes = battery.minutesToFull, minutes > 0 {
            return minutes
        }
        if battery.onAC != true, let minutes = battery.minutesToEmpty, minutes > 0 {
            return minutes
        }
        return nil
    }

    private func usageBar(fraction: Double) -> some View {
        let clamped = min(1, max(0, fraction.isFinite ? fraction : 0))
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: SystemMonitorPanelDesign.Radius.bar, style: .continuous)
                    .fill(SystemMonitorPanelDesign.Palette.track)
                RoundedRectangle(cornerRadius: SystemMonitorPanelDesign.Radius.bar, style: .continuous)
                    .fill(ChorusPanelChrome.barFill)
                    .frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func detailRow(
        _ title: LocalizedStringResource,
        _ value: String,
        wrappingNote: String? = nil,
        field: String? = nil
    ) -> some View {
        detailRow(
            String(localized: title),
            value,
            wrappingNote: wrappingNote,
            verbatim: true,
            field: field
        )
    }

    @_disfavoredOverload
    @ViewBuilder
    private func detailRow<S: StringProtocol>(
        _ title: S,
        _ value: String,
        wrappingNote: String? = nil,
        verbatim: Bool = false,
        field: String? = nil
    ) -> some View {
        let titleString = String(title)
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xxs) {
            HStack {
                Text(verbatim: titleString)
                .font(SystemMonitorPanelDesign.Text.label)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(2)
                Spacer(minLength: SystemMonitorPanelDesign.Space.rowGap)
                if !value.isEmpty {
                    MonitorDetailValueTextField(
                        value: value,
                        identifier: "monitor-detail-\(field ?? Self.detailIdentifierSlug(titleString))"
                    )
                    .frame(maxWidth: SystemMonitorPanelDesign.detailValueMaxWidth, alignment: .trailing)
                }
            }
            if let wrappingNote, !wrappingNote.isEmpty {
                // NSTextField so 320pt geometry tests measure the long GPU copy in-tree.
                MonitorDetailValueTextField(
                    value: wrappingNote,
                    identifier: "monitor-detail-wrapping-note"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private static func detailIdentifierSlug(_ title: String) -> String {
        switch title {
        case "執行緒數", "Threads", "執行緒", "线程": return "threads"
        case "平均負載", "Load average", "平均负载": return "load-average"
        case "行程數": return "tasks"
        case "Cached", "Cached (reclaimable)", "快取", "快取（可回收）", "缓存", "缓存（可回收）":
            return "cached"
        case "App": return "app"
        case "Wired", "固定", "联动": return "wired"
        case "Compressed", "已壓縮", "已压缩": return "compressed"
        case "壓力", "Memory pressure", "Memory Pressure", "記憶體壓力", "内存压力": return "pressure"
        case "Swap", "交換空間", "交换空间": return "swap"
        case "Total", "總容量", "总容量": return "total"
        case "Shared memory", "共享記憶體", "共享内存": return "gpu-memory"
        case "Renderer", "渲染器": return "renderer"
        case "Tiler", "圖塊處理", "图块处理": return "tiler"
        default:
            return title
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "/", with: "-")
        }
    }
}

/// Non-drawing AX frame anchor for sparkline bounds. Must not paint pixels.
private struct MonitorSparklineFrameAnchor: NSViewRepresentable {
    var identifier: String
    var label: String

    func makeNSView(context: Context) -> MonitorSparklineFrameAnchorView {
        let view = MonitorSparklineFrameAnchorView()
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(label)
        return view
    }

    func updateNSView(_ nsView: MonitorSparklineFrameAnchorView, context: Context) {
        nsView.setAccessibilityIdentifier(identifier)
        nsView.setAccessibilityLabel(label)
    }
}

final class MonitorSparklineFrameAnchorView: NSView {
    override init(frame frameRect: NSRect = .zero) {
        super.init(frame: frameRect)
        wantsLayer = false
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
