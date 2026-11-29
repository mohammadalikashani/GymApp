import Foundation
import GymDomain

/// Calendar + formatting for the app language, independent of the device's calendar and locale settings.
///
/// Persian: Solar Hijri (Jalali) calendar, fa_IR locale, Persian digits, weeks start on Saturday.
/// English: Gregorian calendar, en_US locale, weeks start on Monday.
/// Dates are always stored as absolute instants; this type only computes boundaries and display text.
public struct AppCalendar: Sendable {
    public let language: AppLanguage
    public let calendar: Calendar
    public let locale: Locale

    public init(language: AppLanguage, timeZone: TimeZone = .current) {
        self.language = language
        var cal: Calendar
        switch language {
        case .persian:
            cal = Calendar(identifier: .persian)
            locale = Locale(identifier: "fa_IR@calendar=persian;numbers=arabext")
            cal.firstWeekday = 7   // Saturday
        case .english:
            cal = Calendar(identifier: .gregorian)
            locale = Locale(identifier: "en_US")
            cal.firstWeekday = 2   // Monday
        }
        cal.locale = locale
        cal.timeZone = timeZone
        cal.minimumDaysInFirstWeek = 1
        calendar = cal
    }

    // MARK: Components & boundaries

    public func components(_ date: Date) -> (year: Int, month: Int, day: Int) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return (c.year!, c.month!, c.day!)
    }

    public func date(year: Int, month: Int, day: Int, hour: Int = 12) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))
    }

    public func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    public func interval(_ unit: Calendar.Component, containing date: Date) -> DateInterval {
        calendar.dateInterval(of: unit, for: date)!
    }

    public func daysInMonth(containing date: Date) -> Int {
        calendar.range(of: .day, in: .month, for: date)!.count
    }

    public func adding(_ value: Int, _ unit: Calendar.Component, to date: Date) -> Date {
        calendar.date(byAdding: unit, value: value, to: date)!
    }

    /// Month grid for a calendar view: leading `nil`s pad the first week so day 1 sits under its weekday.
    public func monthGrid(containing date: Date) -> [Date?] {
        let month = interval(.month, containing: date)
        let firstWeekday = calendar.component(.weekday, from: month.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days = (0..<daysInMonth(containing: date)).map { adding($0, .day, to: month.start) }
        return Array(repeating: nil, count: leading) + days.map(Optional.some)
    }

    /// Very short weekday symbols in display order (starting from `firstWeekday`).
    public var orderedWeekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return Array(symbols[start...] + symbols[..<start])
    }

    // MARK: Formatting

    private func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = locale
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    /// "۱۵ فروردین ۱۴۰۵" / "Apr 4, 2026"
    public func mediumDate(_ date: Date) -> String { formatter("yMMMd").string(from: date) }
    /// "شنبه ۱۵ فروردین" / "Saturday, Apr 4"
    public func weekdayDayMonth(_ date: Date) -> String { formatter("EEEEdMMMM").string(from: date) }
    /// "فروردین ۱۴۰۵" / "April 2026"
    public func monthYear(_ date: Date) -> String { formatter("yMMMM").string(from: date) }
    public func time(_ date: Date) -> String { formatter("jmm").string(from: date) }

    public func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale).grouping(.never))
    }

    /// Weight with up to 2 decimals, no trailing zeros: "12.5" / "۱۲٫۵".
    public func decimal(_ value: Double) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(0...2)).grouping(.never))
    }

    /// "1:05" / "۱:۰۵", or "1:02:03" past an hour. Negative values are clamped to 0.
    public func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        let text = h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
        return language == .persian ? PersianText.persianDigits(text) : text
    }
}
