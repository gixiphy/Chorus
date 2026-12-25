import AppKit
import ChorusCore
import Observation
import SwiftUI

@MainActor
@Observable
final class MenuBarCalendarModel {
    var displayed: MenuBarCalendarMonth
    var weeks: [MenuBarCalendarWeek] = []
    var weekdaySymbols: [String] = []
    /// When set, `.system` week rule uses this calendar instead of autoupdatingCurrent.
    var systemCalendarOverride: Calendar?
    private var today: Date
    private var weekRule: MenuBarClockSettings.WeekRule

    init(
        now: Date = Date(),
        weekRule: MenuBarClockSettings.WeekRule = .system
    ) {
        self.today = now
        self.weekRule = weekRule
        let calendar = Self.calendar(for: weekRule, override: nil)
        self.displayed = MenuBarCalendarMonth(
            year: calendar.component(.year, from: now),
            month: calendar.component(.month, from: now)
        )
        rebuild(calendar: calendar)
    }

    func resetToToday(settings: MenuBarClockSettings, now: Date) {
        today = now
        weekRule = settings.weekRule
        let calendar = activeCalendar()
        displayed = MenuBarCalendarMonth(
            year: calendar.component(.year, from: now),
            month: calendar.component(.month, from: now)
        )
        rebuild(calendar: calendar)
    }

    func noteDayChanged(settings: MenuBarClockSettings, now: Date) {
        today = now
        weekRule = settings.weekRule
        rebuild(calendar: activeCalendar())
    }

    func goPrev() {
        let calendar = activeCalendar()
        displayed = displayed.shifted(by: -1, calendar: calendar)
        rebuild(calendar: calendar)
    }

    func goNext() {
        let calendar = activeCalendar()
        displayed = displayed.shifted(by: 1, calendar: calendar)
        rebuild(calendar: calendar)
    }

    func goToday() {
        let calendar = activeCalendar()
        displayed = MenuBarCalendarMonth(
            year: calendar.component(.year, from: today),
            month: calendar.component(.month, from: today)
        )
        rebuild(calendar: calendar)
    }

    var title: String {
        MenuBarCalendarGrid.title(for: displayed)
    }

    var footerText: String {
        let calendar = activeCalendar()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "y年M月d日 EEEE"
        let dateText = formatter.string(from: today)
        let week = calendar.component(.weekOfYear, from: today)
        return "\(dateText) · 第 \(week) 週"
    }

    private func activeCalendar() -> Calendar {
        Self.calendar(for: weekRule, override: systemCalendarOverride)
    }

    private static func calendar(
        for rule: MenuBarClockSettings.WeekRule,
        override: Calendar?
    ) -> Calendar {
        switch rule {
        case .system:
            return override ?? MenuBarCalendarGrid.calendar(for: .system)
        case .iso8601:
            return MenuBarCalendarGrid.calendar(for: .iso8601)
        }
    }

    private func rebuild(calendar: Calendar) {
        weeks = MenuBarCalendarGrid.weeks(for: displayed, today: today, calendar: calendar)
        weekdaySymbols = MenuBarCalendarGrid.weekdaySymbols(
            calendar: calendar,
            locale: Locale(identifier: "zh_Hant_TW")
        )
    }
}

struct MenuBarCalendarView: View {
    static let panelWidth: CGFloat = 280
    static let contentPadding: CGFloat = 12
    /// Eight columns: the week-number column plus seven weekdays. (280 − 2×12) ÷ 8 = 32.
    static let columnWidth: CGFloat = (panelWidth - 2 * contentPadding) / 8
    /// Positive seed until the first geometry pass; large enough for sync event-list tests.
    static let seedHeightEventsOff: CGFloat = 300
    static let seedHeightEventsOn: CGFloat = 460
    /// Production floor for screen-derived max height (test overrides bypass this).
    static let productionMinMaxHeight: CGFloat = 200
    static let screenEdgeMargin: CGFloat = 48
    static let fallbackScreenHeight: CGFloat = 900

    @Bindable var model: MenuBarCalendarModel
    var settings: MenuBarClockSettings
    var upcomingSections: [MenuBarUpcomingDaySection] = []
    var calendarAccess: MenuBarCalendarAccess = .notDetermined
    var onOpenSettings: () -> Void
    /// Cap for the scroll viewport; also caps reported ideal popover height.
    var maxHeight: CGFloat = 900
    /// Host syncs `NSPopover.contentSize` from the measured ideal height.
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var contentHeight: CGFloat = 0

    /// Scroll viewport tracks content, capped by `maxHeight`.
    private var scrollHeight: CGFloat {
        let seed = settings.calendarEventsEnabled
            ? Self.seedHeightEventsOn
            : Self.seedHeightEventsOff
        let measured = contentHeight > 0 ? contentHeight : seed
        return min(measured, maxHeight)
    }

    /// Screen-derived max popover height. Production applies `productionMinMaxHeight`;
    /// callers that need a smaller test seam pass the final value directly as `maxHeight`.
    static func maxPopoverHeight(
        visibleFrame: CGRect?,
        anchorScreenRect: CGRect?,
        fallbackHeight: CGFloat = fallbackScreenHeight,
        margin: CGFloat = screenEdgeMargin,
        minimum: CGFloat = productionMinMaxHeight
    ) -> CGFloat {
        guard let visibleFrame else {
            return max(minimum, fallbackHeight - margin)
        }
        let available: CGFloat
        if let anchor = anchorScreenRect,
           anchor.minY >= visibleFrame.minY,
           anchor.maxY <= visibleFrame.maxY
        {
            // Space below the status-item button within the visible frame (AppKit origin bottom-left).
            available = anchor.minY - visibleFrame.minY
        } else {
            available = visibleFrame.height
        }
        return max(minimum, available - margin)
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 8) {
                header
                weekdayHeader
                grid
                if settings.calendarEventsEnabled {
                    upcomingSection
                }
                footer
            }
            .padding(Self.contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.automatic)
        .frame(width: Self.panelWidth, height: scrollHeight, alignment: .topLeading)
        .fixedSize(horizontal: true, vertical: true)
        .chorusPanelSurface()
        .background {
            MenuBarCalendarKeyCatcher(
                onLeft: { model.goPrev() },
                onRight: { model.goNext() }
            )
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: MenuBarCalendarIdealHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(MenuBarCalendarIdealHeightKey.self) { height in
            guard height > 1 else { return }
            onIdealHeightChange?(height)
        }
        .onDisappear {
            contentHeight = 0
        }
    }

    @ViewBuilder
    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            MenuBarCalendarMessageField(
                text: "即將到來",
                identifier: "menubar-calendar-upcoming-header",
                emphasis: .secondary
            )
            switch calendarAccess {
            case .authorized:
                if upcomingSections.isEmpty {
                    MenuBarCalendarMessageField(
                        text: "這段期間沒有行程",
                        identifier: "menubar-calendar-upcoming-empty",
                        emphasis: .secondary
                    )
                } else {
                    // Document order: day header, then that day's rows (interleaved
                    // per day). A flat "all headers then all events" list fails
                    // formal midY pairing.
                    ForEach(upcomingSections) { section in
                        MenuBarCalendarMessageField(
                            text: section.header,
                            identifier: Self.dayIdentifier(for: section.dayStart),
                            emphasis: .secondary
                        )
                        ForEach(section.rows) { row in
                            MenuBarCalendarUpcomingRow(row: row)
                        }
                    }
                }
            case .denied, .restricted:
                MenuBarCalendarMessageField(
                    text: "無法讀取行事曆。請到「系統設定 › 隱私權與安全性 › 行事曆」允許 Chorus；日期與時間仍可正常使用。",
                    identifier: "menubar-calendar-upcoming-denied",
                    emphasis: .warning
                )
            case .notDetermined:
                MenuBarCalendarMessageField(
                    text: "尚未授權讀取行事曆。請到「日期與時間」設定頁開啟此功能以提出授權。",
                    identifier: "menubar-calendar-upcoming-need-auth",
                    emphasis: .secondary
                )
            }
        }
        .accessibilityIdentifier("menubar-calendar-upcoming")
    }

    private static func dayIdentifier(for dayStart: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let y = cal.component(.year, from: dayStart)
        let m = cal.component(.month, from: dayStart)
        let d = cal.component(.day, from: dayStart)
        return String(format: "menubar-calendar-upcoming-day-%04d-%02d-%02d", y, m, d)
    }

    private var header: some View {
        HStack {
            MenuBarCalendarButton(title: "‹", identifier: "menubar-calendar-prev") {
                model.goPrev()
            }
            Spacer()
            MenuBarCalendarTitleField(title: model.title)
            Spacer()
            MenuBarCalendarButton(title: "›", identifier: "menubar-calendar-next") {
                model.goNext()
            }
            MenuBarCalendarButton(title: "今天", identifier: "menubar-calendar-today") {
                model.goToday()
            }
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            MenuBarCalendarLabel(
                text: "週",
                identifier: "menubar-calendar-weekday-0",
                width: Self.columnWidth,
                secondary: true,
                font: NSFont.preferredFont(forTextStyle: .caption2),
                textColor: .secondaryLabelColor
            )
            ForEach(Array(model.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                MenuBarCalendarLabel(
                    text: symbol,
                    identifier: "menubar-calendar-weekday-\(index + 1)",
                    width: Self.columnWidth,
                    secondary: true,
                    font: NSFont.preferredFont(forTextStyle: .caption2),
                    textColor: .secondaryLabelColor
                )
            }
        }
    }

    private var grid: some View {
        VStack(spacing: 2) {
            ForEach(Array(model.weeks.enumerated()), id: \.offset) { row, week in
                HStack(spacing: 0) {
                    MenuBarCalendarLabel(
                        text: "\(week.weekOfYear)",
                        identifier: "menubar-calendar-week-\(row)",
                        width: Self.columnWidth,
                        secondary: true
                    )
                    ForEach(week.days, id: \.date) { day in
                        dayCell(day)
                    }
                }
            }
        }
    }

    private func dayCell(_ day: MenuBarCalendarDay) -> some View {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let y = cal.component(.year, from: day.date)
        let m = cal.component(.month, from: day.date)
        let d = cal.component(.day, from: day.date)
        let idBase = String(format: "menubar-calendar-day-%04d-%02d-%02d", y, m, d)
        let identifier = day.isToday ? "\(idBase)-today" : idBase
        return MenuBarCalendarDayCell(
            day: day.day,
            identifier: identifier,
            isToday: day.isToday,
            isInDisplayedMonth: day.isInDisplayedMonth,
            width: Self.columnWidth
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.footerText)
                .font(.caption)
                .foregroundStyle(.secondary)
            MenuBarCalendarButton(
                title: "日期與時間設定…",
                identifier: "menubar-calendar-open-settings"
            ) {
                onOpenSettings()
            }
        }
    }
}

/// Accepts ←/→ so tests can deliver key events to the formal calendar view.
private struct MenuBarCalendarKeyCatcher: NSViewRepresentable {
    var onLeft: () -> Void
    var onRight: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLeft: onLeft, onRight: onRight)
    }

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.coordinator = context.coordinator
        view.setAccessibilityIdentifier("menubar-calendar-key-catcher")
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: KeyView, context: Context) {
        context.coordinator.onLeft = onLeft
        context.coordinator.onRight = onRight
        nsView.coordinator = context.coordinator
    }

    final class Coordinator {
        var onLeft: () -> Void
        var onRight: () -> Void
        init(onLeft: @escaping () -> Void, onRight: @escaping () -> Void) {
            self.onLeft = onLeft
            self.onRight = onRight
        }
    }

    final class KeyView: NSView {
        var coordinator: Coordinator?

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 123: // left arrow
                coordinator?.onLeft()
            case 124: // right arrow
                coordinator?.onRight()
            default:
                super.keyDown(with: event)
            }
        }
    }
}

private struct MenuBarCalendarUpcomingRow: View {
    var row: MenuBarUpcomingRow

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            MenuBarCalendarMessageField(
                text: row.timeText,
                identifier: "menubar-calendar-upcoming-row-\(row.id)-time",
                emphasis: .secondary,
                preferredWidth: 44
            )
            VStack(alignment: .leading, spacing: 1) {
                MenuBarCalendarMessageField(
                    text: row.title,
                    identifier: "menubar-calendar-upcoming-row-\(row.id)",
                    emphasis: .primary
                )
                if !row.calendarLabel.isEmpty {
                    MenuBarCalendarMessageField(
                        text: row.calendarLabel,
                        identifier: "menubar-calendar-upcoming-row-\(row.id)-calendar",
                        emphasis: .secondary
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MenuBarCalendarMessageField: NSViewRepresentable {
    enum Emphasis {
        case primary, secondary, warning
    }

    var text: String
    var identifier: String
    var emphasis: Emphasis
    var preferredWidth: CGFloat?

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        apply(emphasis, to: field)
        field.setAccessibilityIdentifier(identifier)
        if let preferredWidth {
            field.setContentHuggingPriority(.required, for: .horizontal)
            field.setContentCompressionResistancePriority(.required, for: .horizontal)
            field.preferredMaxLayoutWidth = preferredWidth
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: preferredWidth).isActive = true
        } else {
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.stringValue = text
        apply(emphasis, to: nsView)
        nsView.setAccessibilityIdentifier(identifier)
        if let preferredWidth {
            nsView.preferredMaxLayoutWidth = preferredWidth
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSTextField,
        context: Context
    ) -> CGSize? {
        if let preferredWidth {
            nsView.preferredMaxLayoutWidth = preferredWidth
            let fitted = nsView.sizeThatFits(
                NSSize(width: preferredWidth, height: .greatestFiniteMagnitude)
            )
            return CGSize(width: preferredWidth, height: ceil(fitted.height))
        }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            width = proposed
        } else {
            // Content width inside 280 panel with 12pt padding each side.
            width = MenuBarCalendarView.panelWidth - 24
        }
        nsView.preferredMaxLayoutWidth = width
        let fitted = nsView.sizeThatFits(
            NSSize(width: width, height: .greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: ceil(fitted.height))
    }

    private func apply(_ emphasis: Emphasis, to field: NSTextField) {
        switch emphasis {
        case .primary:
            field.textColor = .labelColor
        case .secondary:
            field.textColor = .secondaryLabelColor
        case .warning:
            field.textColor = .systemOrange
        }
    }
}

private struct MenuBarCalendarIdealHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct MenuBarCalendarTitleField: NSViewRepresentable {
    var title: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.alignment = .center
        field.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        field.setAccessibilityIdentifier("menubar-calendar-title")
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.stringValue = title
        nsView.setAccessibilityIdentifier("menubar-calendar-title")
    }
}

private struct MenuBarCalendarButton: NSViewRepresentable {
    var title: String
    var identifier: String
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.tap))
        button.bezelStyle = .inline
        button.isBordered = false
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(title)
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        nsView.title = title
        context.coordinator.action = action
        nsView.setAccessibilityIdentifier(identifier)
        nsView.setAccessibilityLabel(title)
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tap() { action() }
    }
}

private struct MenuBarCalendarLabel: NSViewRepresentable {
    var text: String
    var identifier: String
    var width: CGFloat
    var secondary: Bool
    var font: NSFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    var textColor: NSColor? = nil

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .center
        applyAppearance(to: field)
        field.setAccessibilityIdentifier(identifier)
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.stringValue = text
        applyAppearance(to: nsView)
        nsView.setAccessibilityIdentifier(identifier)
    }

    private func applyAppearance(to field: NSTextField) {
        field.font = font
        field.textColor = textColor ?? (secondary ? .tertiaryLabelColor : .labelColor)
    }
}

/// Day cell with a solid circular fill for today (plan §3.2), AX value「今天」.
private struct MenuBarCalendarDayCell: NSViewRepresentable {
    var day: Int
    var identifier: String
    var isToday: Bool
    var isInDisplayedMonth: Bool
    var width: CGFloat

    func makeNSView(context: Context) -> DayCellView {
        let view = DayCellView(width: width)
        view.apply(day: day, identifier: identifier, isToday: isToday, isInDisplayedMonth: isInDisplayedMonth)
        return view
    }

    func updateNSView(_ nsView: DayCellView, context: Context) {
        nsView.apply(day: day, identifier: identifier, isToday: isToday, isInDisplayedMonth: isInDisplayedMonth)
    }

    final class DayCellView: NSView {
        private let label = NSTextField(labelWithString: "")
        private var isToday = false

        init(width: CGFloat) {
            super.init(frame: .zero)
            wantsLayer = true
            label.alignment = .center
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.isSelectable = false
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                widthAnchor.constraint(equalToConstant: width),
                heightAnchor.constraint(equalToConstant: 28),
            ])
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard isToday else { return }
            let side = min(bounds.width, bounds.height) - 2
            let rect = NSRect(
                x: (bounds.width - side) / 2,
                y: (bounds.height - side) / 2,
                width: side,
                height: side
            )
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }

        func apply(
            day: Int,
            identifier: String,
            isToday: Bool,
            isInDisplayedMonth: Bool
        ) {
            self.isToday = isToday
            label.stringValue = "\(day)"
            label.font = isToday
                ? NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
                : NSFont.systemFont(ofSize: NSFont.systemFontSize)
            label.textColor = isToday
                ? .white
                : (isInDisplayedMonth ? .labelColor : .tertiaryLabelColor)
            setAccessibilityIdentifier(identifier)
            setAccessibilityRole(.staticText)
            setAccessibilityValue(isToday ? "今天" : nil)
            setAccessibilityTitle("\(day)")
            needsDisplay = true
        }
    }
}
