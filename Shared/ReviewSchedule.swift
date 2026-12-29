import Foundation

/// When a category reminds you to review it: hourly within a window, daily on
/// chosen weekdays, weekly every N weeks, monthly on a day of the month, or never.
/// Stored on the category as JSON (`ForLaterCategory.scheduleRaw`).
struct ReviewSchedule: Codable, Equatable {
    enum Frequency: String, Codable, CaseIterable, Identifiable {
        case none, hourly, daily, weekly, monthly
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: "No reminders"
            case .hourly: "Hourly"
            case .daily: "Daily"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            }
        }
    }

    var frequency: Frequency = .daily
    /// Times of day, in minutes after midnight. Used by daily, weekly and monthly.
    var times: [Int] = [18 * 60]
    /// Calendar weekdays (1 = Sunday ... 7 = Saturday). Used by hourly, daily and weekly.
    var weekdays: Set<Int> = Set(1...7)
    /// Hourly: remind every this many hours, between `windowStart` and `windowEnd`.
    var everyHours: Int = 2
    var windowStart: Int = 9 * 60
    var windowEnd: Int = 17 * 60
    /// Weekly: every 1, 2, 3 or 4 weeks, counted from `anchor`.
    var everyWeeks: Int = 1
    /// Monthly: on this day of the month (clamped to the month's last day), every N months.
    var monthDay: Int = 1
    var everyMonths: Int = 1
    /// Where "every N weeks/months" counts from: the day the schedule was set.
    var anchor: Date = Calendar.current.startOfDay(for: Date())

    static let none = ReviewSchedule(frequency: .none)
    /// What a new category starts with: every day at 6 PM.
    static let newCategoryDefault = ReviewSchedule()

    static func daily(times: [Int]) -> ReviewSchedule {
        ReviewSchedule(frequency: .daily, times: times.isEmpty ? [18 * 60] : times.sorted())
    }

    // MARK: Occurrences

    /// Every reminder moment in (start, end].
    func occurrences(after start: Date, through end: Date, calendar: Calendar = .current) -> [Date] {
        guard frequency != .none, end > start else { return [] }
        var result: [Date] = []
        var day = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        var guardCount = 0
        while day <= lastDay, guardCount < 800 {
            guardCount += 1
            for minutes in minutesOn(day: day, calendar: calendar) {
                if let moment = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                   moment > start, moment <= end {
                    result.append(moment)
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result.sorted()
    }

    func next(after date: Date) -> Date? {
        occurrences(after: date, through: date.addingTimeInterval(400 * 86_400)).first
    }

    /// The latest reminder moment at or before `date`, looking back up to `days`.
    func mostRecent(atOrBefore date: Date, days: Int = 62) -> Date? {
        occurrences(after: date.addingTimeInterval(-Double(days) * 86_400), through: date).last
    }

    /// The times on one day, or none if the schedule skips it.
    private func minutesOn(day: Date, calendar: Calendar) -> [Int] {
        let weekday = calendar.component(.weekday, from: day)
        switch frequency {
        case .none:
            return []
        case .hourly:
            guard weekdays.contains(weekday), everyHours > 0, windowEnd >= windowStart else { return [] }
            return Array(stride(from: windowStart, through: windowEnd, by: everyHours * 60))
        case .daily:
            return weekdays.contains(weekday) ? times : []
        case .weekly:
            guard weekdays.contains(weekday) else { return [] }
            let anchorWeek = calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
            let thisWeek = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            let weeks = calendar.dateComponents([.weekOfYear], from: anchorWeek, to: thisWeek).weekOfYear ?? 0
            return weeks >= 0 && weeks % max(everyWeeks, 1) == 0 ? times : []
        case .monthly:
            let range = calendar.range(of: .day, in: .month, for: day) ?? 1..<29
            let target = min(max(monthDay, 1), range.upperBound - 1)
            guard calendar.component(.day, from: day) == target else { return [] }
            let anchorMonth = calendar.dateComponents([.year, .month], from: anchor)
            let thisMonth = calendar.dateComponents([.year, .month], from: day)
            let months = ((thisMonth.year ?? 0) - (anchorMonth.year ?? 0)) * 12 + ((thisMonth.month ?? 0) - (anchorMonth.month ?? 0))
            return months >= 0 && months % max(everyMonths, 1) == 0 ? times : []
        }
    }

    // MARK: Labels

    /// "Weekdays at 10:00 AM", "Every 2 weeks on Sun at 9:00 AM", "Every 2 hours, 9 AM–5 PM".
    var summary: String {
        switch frequency {
        case .none:
            return "No reminders"
        case .hourly:
            let every = everyHours == 1 ? "Every hour" : "Every \(everyHours) hours"
            return "\(every), \(Self.timeLabel(windowStart))–\(Self.timeLabel(windowEnd))\(daysSuffix)"
        case .daily:
            let days = weekdays.count == 7 ? "Every day" : Self.daysLabel(weekdays)
            return "\(days) at \(timesLabel)"
        case .weekly:
            let every = everyWeeks == 1 ? "Weekly" : "Every \(everyWeeks) weeks"
            return "\(every) on \(Self.daysLabel(weekdays)) at \(timesLabel)"
        case .monthly:
            let every = everyMonths == 1 ? "Monthly" : "Every \(everyMonths) months"
            return "\(every) on the \(Self.ordinal(monthDay)) at \(timesLabel)"
        }
    }

    private var daysSuffix: String {
        weekdays.count == 7 ? "" : ", \(Self.daysLabel(weekdays))"
    }

    private var timesLabel: String {
        times.sorted().map(Self.timeLabel).joined(separator: ", ")
    }

    static func timeLabel(_ minutes: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(hour: minutes / 60, minute: minutes % 60)) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func daysLabel(_ days: Set<Int>) -> String {
        if days == Set(2...6) { return "Weekdays" }
        if days == [1, 7] { return "Weekends" }
        if days.count == 7 { return "Every day" }
        let symbols = Calendar.current.shortWeekdaySymbols
        return days.sorted().map { symbols[$0 - 1] }.joined(separator: ", ")
    }

    static func ordinal(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

/// How often a recurring item comes back after you mark it Done.
enum Recurrence: String, CaseIterable, Identifiable {
    case never, daily, weekly, everyTwoWeeks, monthly, everyThreeMonths, everySixMonths, yearly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .never: "Never"
        case .daily: "Every day"
        case .weekly: "Every week"
        case .everyTwoWeeks: "Every 2 weeks"
        case .monthly: "Every month"
        case .everyThreeMonths: "Every 3 months"
        case .everySixMonths: "Every 6 months"
        case .yearly: "Every year"
        }
    }

    /// The next time after `date`, or nil for never.
    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .never: nil
        case .daily: calendar.date(byAdding: .day, value: 1, to: date)
        case .weekly: calendar.date(byAdding: .day, value: 7, to: date)
        case .everyTwoWeeks: calendar.date(byAdding: .day, value: 14, to: date)
        case .monthly: calendar.date(byAdding: .month, value: 1, to: date)
        case .everyThreeMonths: calendar.date(byAdding: .month, value: 3, to: date)
        case .everySixMonths: calendar.date(byAdding: .month, value: 6, to: date)
        case .yearly: calendar.date(byAdding: .year, value: 1, to: date)
        }
    }
}

/// What to do with an item, shown on its card and used in its notification.
enum NextStep: String, CaseIterable, Identifiable {
    case review, complete, checkIn, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .review: "Review"
        case .complete: "Complete this task"
        case .checkIn: "Check in"
        case .other: "Other"
        }
    }

    var systemImage: String {
        switch self {
        case .review: "eye"
        case .complete: "checkmark.circle"
        case .checkIn: "arrow.triangle.2.circlepath"
        case .other: "pencil"
        }
    }
}

/// How long items stay on the desk before they expire to the archive.
enum ExpiryOption: Int, CaseIterable, Identifiable {
    /// Only on a category: use the app's default.
    case useDefault = -1
    case never = 0
    case oneWeek = 7
    case twoWeeks = 14
    case threeWeeks = 21
    case fourWeeks = 28
    case twoMonths = 60
    case threeMonths = 90

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .useDefault: "App default"
        case .never: "Never"
        case .oneWeek: "1 week"
        case .twoWeeks: "2 weeks"
        case .threeWeeks: "3 weeks"
        case .fourWeeks: "4 weeks"
        case .twoMonths: "2 months"
        case .threeMonths: "3 months"
        }
    }

    static let appChoices: [ExpiryOption] = allCases.filter { $0 != .useDefault }
}
