import Foundation

/// Converts between the API's "YYYY-MM-DD" and a Date, using the user's own
/// calendar. A UTC conversion would shift the day for anyone west of London.
nonisolated enum DueDate {
    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(from value: String, calendar: Calendar = .current) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static var today: String { string(from: .now) }

    /// "today", "tomorrow", "yesterday", a weekday within 6 days, or a short date.
    static func relative(_ value: String, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let date = date(from: value, calendar: calendar),
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day
        else { return value }
        var format = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case -6...6: format = format.weekday(.wide)
        default: format = format.day().month(.abbreviated)
        }
        return date.formatted(format)
    }

    /// The big date in the task editor: "18 Dec".
    static func short(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// Under the big date: "Due Friday, in 2 days", "Was due Monday, 3 days ago".
    static func caption(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        let weekday = date.formatted(Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar,
                                                      timeZone: calendar.timeZone).weekday(.wide))
        switch days {
        case 0: return "Due today"
        case 1: return "Due tomorrow"
        case -1: return "Was due yesterday"
        case 2...: return "Due \(weekday), in \(days) days"
        default: return "Was due \(weekday), \(-days) days ago"
        }
    }
}
