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
    private var today: Date
    private var weekRule: MenuBarClockSettings.WeekRule

    init(
        now: Date = Date(),
        weekRule: MenuBarClockSettings.WeekRule = .system
    ) {
        self.today = now
        self.weekRule = weekRule
        let calendar = MenuBarCalendarGrid.calendar(for: weekRule)
        self.displayed = MenuBarCalendarMonth(
            year: calendar.component(.year, from: now),
            month: calendar.component(.month, from: now)
        )
        rebuild(calendar: calendar)
    }

    func resetToToday(settings: MenuBarClockSettings, now: Date) {
        today = now
        weekRule = settings.weekRule
        let calendar = MenuBarCalendarGrid.calendar(for: weekRule)
        displayed = MenuBarCalendarMonth(
            year: calendar.component(.year, from: now),
            month: calendar.component(.month, from: now)
        )
        rebuild(calendar: calendar)
    }

    func noteDayChanged(settings: MenuBarClockSettings, now: Date) {
        today = now
        weekRule = settings.weekRule
        rebuild(calendar: MenuBarCalendarGrid.calendar(for: weekRule))
    }

    func goPrev() {
        let calendar = MenuBarCalendarGrid.calendar(for: weekRule)
        displayed = displayed.shifted(by: -1, calendar: calendar)
        rebuild(calendar: calendar)
    }

    func goNext() {
        let calendar = MenuBarCalendarGrid.calendar(for: weekRule)
        displayed = displayed.shifted(by: 1, calendar: calendar)
        rebuild(calendar: calendar)
    }

    func goToday() {
        let calendar = MenuBarCalendarGrid.calendar(for: weekRule)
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
        let calendar = MenuBarCalendarGrid.calendar(for: weekRule)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "y年M月d日 EEEE"
        let dateText = formatter.string(from: today)
        let week = calendar.component(.weekOfYear, from: today)
        return "\(dateText) · 第 \(week) 週"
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
    @Bindable var model: MenuBarCalendarModel
    var settings: MenuBarClockSettings
    var onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            weekdayHeader
            grid
            footer
        }
        .padding(12)
        .frame(width: 280, height: 300, alignment: .topLeading)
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
            Text("週")
                .frame(width: 28)
                .foregroundStyle(.secondary)
                .font(.caption2)
            ForEach(Array(model.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .frame(maxWidth: .infinity)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                        width: 28,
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
            isInDisplayedMonth: day.isInDisplayedMonth
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.footerText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("日期與時間設定…") {
                onOpenSettings()
            }
            .buttonStyle(.link)
            .font(.caption)
        }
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

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .center
        field.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        field.textColor = secondary ? .tertiaryLabelColor : .labelColor
        field.setAccessibilityIdentifier(identifier)
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.stringValue = text
        nsView.setAccessibilityIdentifier(identifier)
    }
}

private struct MenuBarCalendarDayCell: NSViewRepresentable {
    var day: Int
    var identifier: String
    var isToday: Bool
    var isInDisplayedMonth: Bool

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "\(day)")
        field.alignment = .center
        field.setAccessibilityIdentifier(identifier)
        apply(field)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.stringValue = "\(day)"
        nsView.setAccessibilityIdentifier(identifier)
        apply(nsView)
    }

    private func apply(_ field: NSTextField) {
        field.font = isToday
            ? NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
            : NSFont.systemFont(ofSize: NSFont.systemFontSize)
        if isToday {
            field.textColor = .white
            field.drawsBackground = true
            field.backgroundColor = .controlAccentColor
            field.setAccessibilityValue("今天")
        } else {
            field.drawsBackground = false
            field.backgroundColor = .clear
            field.textColor = isInDisplayedMonth ? .labelColor : .tertiaryLabelColor
            field.setAccessibilityValue(nil)
        }
    }
}
