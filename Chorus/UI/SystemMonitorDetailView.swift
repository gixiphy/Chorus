import AppKit
import ChorusCore
import SwiftUI

/// System-monitor panel: AirStats-style module list with 24h sparklines (Chorus-owned SwiftUI).
struct SystemMonitorDetailView: View {
    var enabled: Bool
    var sectionExpanded: Bool
    var metrics: Set<SystemMonitorMetric>
    /// Primary panel module order from settings; defaults to CPU…熱狀態.
    var panelModuleOrder: [SystemMonitorMetric] = SystemMonitorConfiguration.defaultPanelModuleOrder
    var snapshot: SystemMonitorSnapshot?
    var history: SystemMonitorHistory = SystemMonitorHistory()
    var panelExpanded: Binding<Set<SystemMonitorMetric>>?
    var updateIntervalSeconds: Int = 2
    var smcEnabled: Bool
    var smcUnavailable: Bool
    var smcUnavailableReason: SMCUnavailableReason?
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
    @State private var smcCollapsed = true
    @State private var contentHeight: CGFloat = 0

    private var expandedBinding: Binding<Set<SystemMonitorMetric>> {
        panelExpanded ?? $localExpanded
    }

    private var modules: [SystemMonitorMetric] {
        var result = Self.panelModules(
            metrics: metrics,
            smcEnabled: smcEnabled,
            order: panelModuleOrder
        )
        if shouldHideBatteryModule {
            result.removeAll { $0 == .battery }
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

    /// Visible primary panel rows for the given settings (test seam for M2–M8 / M9–M13).
    static func panelModules(
        metrics: Set<SystemMonitorMetric>,
        smcEnabled: Bool,
        order: [SystemMonitorMetric] = SystemMonitorConfiguration.defaultPanelModuleOrder
    ) -> [SystemMonitorMetric] {
        // Nested modules (分核心 CPU／磁碟 I/O／電池健康) stay inside their parent rows.
        let primary = SystemMonitorConfiguration.primaryPanelModuleOrder(order)
        var result = primary.filter { metrics.contains($0) }
        if metrics.contains(.processes) {
            result.append(.processes)
        }
        // Temperature row uses thermal metric; SMC still optional below.
        if smcEnabled, !result.contains(.thermal) {
            result.append(.thermal)
        }
        return result
    }

    static func footerIntervalText(seconds: Int) -> String {
        "每 \(seconds) 秒更新"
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
                    ForEach(Array(modules.enumerated()), id: \.element) { index, module in
                        if index > 0 {
                            separator(before: index)
                        }
                        moduleRow(module)
                    }
                    if smcEnabled {
                        if let last = modules.last {
                            panelSeparator(visible: !smcCollapsed || expandedBinding.wrappedValue.contains(last))
                        }
                        smcModule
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
    }

    /// Scroll area height tracks content, capped by `maxScrollHeight`.
    /// Provisional 80pt until the first geometry pass so the popover can show.
    private var scrollHeight: CGFloat {
        let measured = contentHeight > 0 ? contentHeight : 80
        return min(measured, maxScrollHeight)
    }

    private func separator(before index: Int) -> some View {
        let previous = modules[index - 1]
        let current = modules[index]
        let visible = expandedBinding.wrappedValue.contains(previous)
            || expandedBinding.wrappedValue.contains(current)
        return panelSeparator(visible: visible)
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
            // Formal NSButton hosts AX id so height / geometry tests can pressControl + frame.
            ZStack(alignment: .leading) {
                MonitorModuleDisclosureButton(
                    identifier: "monitor-module-\(module.rawValue)",
                    accessibilityLabel: label(for: module),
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
                )
                HStack(spacing: SystemMonitorPanelDesign.Space.m) {
                    Image(systemName: "chevron.right")
                        .font(SystemMonitorPanelDesign.Text.micro.weight(.semibold))
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: SystemMonitorPanelDesign.Space.m)
                    Image(systemName: symbolName(for: module))
                        .font(SystemMonitorPanelDesign.Text.sectionHeader)
                        .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                        .frame(width: SystemMonitorPanelDesign.Space.xl)
                    MonitorModuleLabelTextField(
                        value: label(for: module),
                        identifier: "monitor-label-\(module.rawValue)"
                    )
                    if module != .processes {
                        sparkline(for: module)
                            .frame(width: SystemMonitorPanelDesign.sparklineWidth)
                            .clipped()
                            .background {
                                MonitorSparklineFrameAnchor(
                                    identifier: "monitor-sparkline-\(module.rawValue)",
                                    label: "\(label(for: module)) 趨勢"
                                )
                            }
                    }
                    Spacer(minLength: SystemMonitorPanelDesign.Space.s)
                    if module == .processes {
                        // Whole-Mac task count (all accounts), not the Top-5 list length.
                        Text("行程總數")
                            .font(SystemMonitorPanelDesign.Text.caption)
                            .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                            .fixedSize()
                            .accessibilityIdentifier("monitor-headline-caption-processes")
                    }
                    MonitorHeadlineTextField(
                        value: headline(for: module),
                        identifier: "monitor-headline-\(module.rawValue)"
                    )
                    .frame(maxWidth: SystemMonitorPanelDesign.headlineMaxWidth, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }
                .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
                .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
                .allowsHitTesting(false)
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
    private func sparkline(for module: SystemMonitorMetric) -> some View {
        let series: SystemMonitorHistory.Series? = {
            switch module {
            case .cpu: return .cpu
            case .gpu: return .gpu
            case .memory: return .memoryUsed
            case .network: return .netDown
            case .disk: return .diskFree
            case .battery: return .battery
            case .thermal: return smcEnabled ? .tempC : .thermal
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

    @ViewBuilder
    private var smcModule: some View {
        disclosureHeader(
            title: "SMC",
            symbol: "thermometer.medium",
            value: smcHeadline,
            expanded: !smcCollapsed
        ) {
            smcCollapsed.toggle()
        }
        if !smcCollapsed {
            SystemMonitorSMCRows(
                smcEnabled: smcEnabled,
                reading: snapshot?.smc,
                unavailable: smcUnavailable
                    ? (smcUnavailableReason ?? .openFailed)
                    : snapshot?.smcUnavailable
            )
            .font(SystemMonitorPanelDesign.Text.label)
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
        }
    }

    @ViewBuilder
    private var peersModule: some View {
        // Fixed open: no disclosure chevron / collapse (b153 peers).
        HStack(spacing: SystemMonitorPanelDesign.Space.m) {
            Color.clear
                .frame(width: SystemMonitorPanelDesign.Space.m)
            Image(systemName: "laptopcomputer.and.iphone")
                .font(SystemMonitorPanelDesign.Text.sectionHeader)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                .frame(width: SystemMonitorPanelDesign.Space.xl)
            Text("其他裝置")
                .font(SystemMonitorPanelDesign.Text.sectionHeader)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            Spacer()
            Text(peers.isEmpty ? "—" : "\(peers.count)")
                .font(SystemMonitorPanelDesign.Text.headline)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                .monospacedDigit()
        }
        .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
        .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
        SystemMonitorPeerRows(show: true, peers: peers)
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.bottom, SystemMonitorPanelDesign.Space.xs)
    }

    private func disclosureHeader(
        title: String,
        symbol: String,
        value: String,
        expanded: Bool,
        toggle: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(SystemMonitorPanelDesign.Motion.respectingAccessibility(
                SystemMonitorPanelDesign.Motion.disclosure
            )) {
                toggle()
            }
        } label: {
            HStack(spacing: SystemMonitorPanelDesign.Space.m) {
                Image(systemName: "chevron.right")
                    .font(SystemMonitorPanelDesign.Text.micro.weight(.semibold))
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: SystemMonitorPanelDesign.Space.m)
                Image(systemName: symbol)
                    .font(SystemMonitorPanelDesign.Text.sectionHeader)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .frame(width: SystemMonitorPanelDesign.Space.xl)
                Text(title)
                    .font(SystemMonitorPanelDesign.Text.sectionHeader)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                Spacer()
                Text(value)
                    .font(SystemMonitorPanelDesign.Text.headline)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                    .monospacedDigit()
                    .accessibilityLabel(value)
            }
            .padding(.horizontal, SystemMonitorPanelDesign.Space.panelInset)
            .padding(.vertical, SystemMonitorPanelDesign.Space.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        let button = NSButton(
            title: "設定…",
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
        button.setAccessibilityLabel("設定…")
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
}

/// Module headline as `NSTextField` so formal AX / stringValue reads lock plain text.
private struct MonitorHeadlineTextField: NSViewRepresentable {
    var value: String
    var identifier: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.isEditable = false
        field.isSelectable = false
        field.isBordered = false
        field.drawsBackground = false
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.textColor = .labelColor
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.cell?.truncatesLastVisibleLine = true
        field.toolTip = value
        field.setAccessibilityIdentifier(identifier)
        field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != value {
            field.stringValue = value
            field.invalidateIntrinsicContentSize()
        }
        field.toolTip = value
        field.setAccessibilityIdentifier(identifier)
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

    private var smcHeadline: String {
        if smcUnavailable { return "不可用" }
        if let temps = snapshot?.smc?.temperatures, let first = temps.first {
            return String(format: "%.0f°", first.celsius)
        }
        return "—"
    }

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
        switch module {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "記憶體"
        case .disk: return "磁碟"
        case .network: return "網路"
        case .battery: return showsUPSBattery ? "UPS" : "電池"
        case .thermal: return smcEnabled ? "溫度" : "熱狀態"
        case .cpuCores: return "分核心"
        case .diskIO: return "磁碟 I/O"
        case .batteryHealth: return "電池健康"
        case .processes: return "高佔用程序"
        case .wifiSignal: return "Wi-Fi"
        default: return module.rawValue
        }
    }

    private func headline(for module: SystemMonitorMetric) -> String {
        if let state = snapshot?.states[module] {
            switch module {
            case .network:
                // Retained rate wins over warmingUp; only never-sampled shows「取樣中…」.
                if case .warmingUp = state, let network = snapshot?.network {
                    let down = SystemMonitorFormatting.rate(network.downBytesPerSecond)
                    let up = SystemMonitorFormatting.rate(network.upBytesPerSecond)
                    return "↓\(down) ↑\(up)"
                }
                return SystemMonitorPlainText.text(for: state, metric: module)
            case .gpu:
                // Prefer a concrete GPU sample over a sticky unavailable left in
                // `states` by a later sampler partial that did not clear `gpu`.
                if case .percent(let value) = snapshot?.gpu {
                    return SystemMonitorFormatting.percent(value)
                }
                // Long unavailable copy belongs in the detail row, not the headline.
                if case .unavailable = state {
                    return "無法讀取"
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
                // Short headline; long plain-language copy lives in the detail row.
                return "無法讀取"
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
            let down = SystemMonitorFormatting.rate(network.downBytesPerSecond)
            let up = SystemMonitorFormatting.rate(network.upBytesPerSecond)
            return "↓\(down) ↑\(up)"
        case .battery:
            if let percent = snapshot?.power?.battery?.percent {
                return "\(percent)%"
            }
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .battery)
        case .thermal:
            switch snapshot?.power?.thermal {
            case .nominal: return "正常"
            case .fair: return "偏高"
            case .serious: return "高"
            case .critical: return "過熱"
            case .unknown, nil:
                return SystemMonitorPlainText.text(for: .warmingUp, metric: .thermal)
            }
        case .processes:
            if let tasks = snapshot?.taskCounts?.tasks {
                return Self.integerString(tasks)
            }
            // Never fall back to Top-list length when taskCounts is missing.
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .processes)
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
            return "約 \(hours) 小時 \(mins) 分"
        }
        return "約 \(mins) 分"
    }

    @ViewBuilder
    private func detail(for module: SystemMonitorMetric) -> some View {
        switch module {
        case .cpu:
            usageBar(fraction: (snapshot?.cpu ?? 0) / 100)
            detailRow("使用率", SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan))
            if metrics.contains(.cpuCores) {
                SystemMonitorExtendedRows(metrics: [.cpuCores], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-cpuCores")
                    .chorusRenderProbe("monitor-nested-cpuCores")
            }
            if let threads = snapshot?.taskCounts?.threads {
                detailRow("執行緒數", Self.integerString(threads))
            } else {
                detailRow("執行緒數", SystemMonitorPlainText.threadCountUnavailable())
            }
        case .gpu:
            if case .percent(let value) = snapshot?.gpu {
                usageBar(fraction: value / 100)
                detailRow("使用率", SystemMonitorFormatting.percent(value))
            } else if case .unsupported = snapshot?.gpu {
                detailRow(
                    "使用率",
                    "無法讀取",
                    wrappingNote: SystemMonitorPlainText.text(
                        for: .unavailable(.gpuNotExposed),
                        metric: .gpu
                    )
                )
            } else if case .unavailable(.gpuNotExposed) = snapshot?.states[.gpu] {
                detailRow(
                    "使用率",
                    "無法讀取",
                    wrappingNote: SystemMonitorPlainText.text(
                        for: .unavailable(.gpuNotExposed),
                        metric: .gpu
                    )
                )
            } else {
                detailRow("使用率", headline(for: .gpu))
            }
            if let detail = snapshot?.gpuDetail {
                if let renderer = detail.rendererPercent {
                    detailRow("Renderer", SystemMonitorFormatting.percent(renderer))
                }
                if let tiler = detail.tilerPercent {
                    detailRow("Tiler", SystemMonitorFormatting.percent(tiler))
                }
                if let inUse = detail.inUseSystemMemoryBytes {
                    detailRow("使用中記憶體", SystemMonitorFormatting.bytes(inUse))
                }
            }
        case .memory:
            if let memory = snapshot?.memory, memory.totalBytes > 0 {
                usageBar(fraction: Double(memory.usedBytes) / Double(memory.totalBytes))
                if let app = memory.appBytes {
                    detailRow("App", SystemMonitorFormatting.bytes(app))
                }
                if let wired = memory.wiredBytes {
                    detailRow("Wired", SystemMonitorFormatting.bytes(wired))
                }
                detailRow("Compressed", SystemMonitorFormatting.bytes(memory.compressedBytes))
                if let cached = memory.cachedBytes {
                    detailRow("Cached", SystemMonitorFormatting.bytes(cached))
                } else {
                    detailRow("Cached", SystemMonitorPlainText.cachedUnavailable())
                }
                if let pressure = memory.pressure {
                    let available = memory.availablePercent.map { "（可用約 \($0)%）" } ?? ""
                    detailRow("記憶體壓力", "\(pressureLabel(pressure))\(available)")
                    let barFraction = (memory.availablePercent.map { Double(100 - $0) }
                        ?? pressure.percentEstimate) / 100
                    usageBar(fraction: barFraction)
                } else {
                    detailRow("記憶體壓力", SystemMonitorPlainText.pressureUnavailable())
                }
                detailRow("Swap", SystemMonitorFormatting.bytes(memory.swapUsedBytes))
                detailRow("Total", SystemMonitorFormatting.bytes(memory.totalBytes))
            } else {
                detailRow("記憶體", SystemMonitorPlainText.memoryUnavailable())
            }
        case .disk:
            if let disk = snapshot?.disk, disk.totalBytes > 0 {
                let used = disk.totalBytes - disk.availableBytes
                usageBar(fraction: Double(used) / Double(disk.totalBytes))
                if let name = disk.volumeName, !name.isEmpty {
                    detailRow("卷宗", name)
                }
                detailRow("已使用", SystemMonitorFormatting.bytes(used))
                detailRow("可用", SystemMonitorFormatting.bytes(disk.availableBytes))
                if let clearable = disk.clearableBytes, clearable > 0 {
                    detailRow("可清除", SystemMonitorFormatting.bytes(clearable))
                }
                detailRow("總容量", SystemMonitorFormatting.bytes(disk.totalBytes))
            } else {
                detailRow("磁碟", SystemMonitorPlainText.text(for: .warmingUp, metric: .disk))
            }
            if metrics.contains(.diskIO) {
                SystemMonitorExtendedRows(metrics: [.diskIO], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-diskIO")
                    .chorusRenderProbe("monitor-nested-diskIO")
            } else {
                Text(SystemMonitorPlainText.text(for: .unavailable(.metricOff), metric: .diskIO))
                    .font(SystemMonitorPanelDesign.Text.label)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            }
        case .network:
            if let network = snapshot?.network {
                detailRow("下行", SystemMonitorFormatting.rate(network.downBytesPerSecond))
                detailRow("上行", SystemMonitorFormatting.rate(network.upBytesPerSecond))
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
        case .battery:
            batteryDetail
            // Battery health needs AppleSmartBattery — skip on UPS-only / desktop Macs.
            if metrics.contains(.batteryHealth), snapshot?.power?.hasInternalBattery == true {
                SystemMonitorExtendedRows(metrics: [.batteryHealth], snapshot: snapshot)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .accessibilityIdentifier("monitor-nested-batteryHealth")
                    .chorusRenderProbe("monitor-nested-batteryHealth")
            }
        case .thermal:
            if smcEnabled, let temp = snapshot?.smc?.temperatures.first?.celsius {
                detailRow("溫度", String(format: "%.0f°C", temp))
            } else {
                detailRow("熱狀態", headline(for: .thermal))
            }
        case .processes:
            // Task total lives in the header (「行程總數」); detail is the Top-5 table.
            SystemMonitorExtendedRows(metrics: [.processes], snapshot: snapshot)
                .font(SystemMonitorPanelDesign.Text.label)
                .accessibilityIdentifier("monitor-nested-processes")
                .chorusRenderProbe("monitor-nested-processes")
        default:
            EmptyView()
        }
    }

    private func pressureLabel(_ level: MemoryPressureLevel) -> String {
        switch level {
        case .normal: return "正常"
        case .warning: return "警告"
        case .critical: return "嚴重"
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
                detailRow("狀態", "充電中")
                detailRow("剩餘時間", Self.batteryTimeText(minutes: battery.minutesToFull))
            } else if battery.onAC == true {
                detailRow("狀態", "已接上電源，未充電")
            } else {
                detailRow("狀態", "使用電池")
                detailRow("剩餘時間", Self.batteryTimeText(minutes: battery.minutesToEmpty))
            }
        } else {
            detailRow("電池", SystemMonitorPlainText.text(for: .warmingUp, metric: .battery))
        }
    }

    private func upsPowerSourceText(_ battery: BatteryDetail) -> String {
        if battery.onAC == true {
            return "電源轉接器"
        }
        if battery.onAC == false {
            return "UPS 電池"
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
        _ title: String,
        _ value: String,
        wrappingNote: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xxs) {
            HStack {
                Text(title)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
                Spacer(minLength: SystemMonitorPanelDesign.Space.rowGap)
                if !value.isEmpty {
                    MonitorDetailValueTextField(
                        value: value,
                        identifier: "monitor-detail-\(Self.detailIdentifierSlug(title))"
                    )
                    .frame(maxWidth: SystemMonitorPanelDesign.detailValueMaxWidth)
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
        case "執行緒數": return "threads"
        case "行程數": return "tasks"
        case "Cached": return "cached"
        case "App": return "app"
        case "壓力": return "pressure"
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
