import Foundation

/// Pure calendar math for schedules — no state, no singletons, no side effects,
/// so every branch is unit-testable against a fixed calendar and time zone.
///
/// All date arithmetic goes through `Calendar`. Adding raw seconds would drift
/// across daylight-saving transitions and break on months of differing length.
enum ScheduleCalculator {

    /// Upper bound on candidate iteration so a pathological schedule can never spin.
    /// 512 months ≈ 42 years — far past any real "next run".
    private static let maxIterations = 512

    // MARK: - Next fire date

    /// The first moment strictly after `date` at which `schedule` should fire,
    /// or nil when the schedule is disabled or unsatisfiable.
    static func nextFireDate(
        for schedule: ScriptSchedule,
        after date: Date,
        calendar: Calendar = .current
    ) -> Date? {
        let schedule = schedule.normalized()
        guard schedule.isEnabled else { return nil }

        switch schedule.frequency {
        case .minutely: return nextMinutely(schedule, after: date, calendar: calendar)
        case .hourly:   return nextHourly(schedule, after: date, calendar: calendar)
        case .daily:    return nextDaily(schedule, after: date, calendar: calendar)
        case .weekly:   return nextWeekly(schedule, after: date, calendar: calendar)
        case .monthly:  return nextMonthly(schedule, after: date, calendar: calendar)
        }
    }

    private static func nextMinutely(
        _ schedule: ScriptSchedule,
        after date: Date,
        calendar: Calendar
    ) -> Date? {
        guard let anchor = truncatedToMinute(schedule.anchorDate ?? date, calendar: calendar) else {
            return nil
        }
        if anchor > date { return anchor }

        let elapsed = calendar.dateComponents([.minute], from: anchor, to: date).minute ?? 0
        var steps = max(elapsed / schedule.interval, 0)

        for _ in 0...maxIterations {
            guard let candidate = calendar.date(
                byAdding: .minute,
                value: steps * schedule.interval,
                to: anchor
            ) else { return nil }

            if candidate > date { return candidate }
            steps += 1
        }
        return nil
    }

    private static func nextHourly(
        _ schedule: ScriptSchedule,
        after date: Date,
        calendar: Calendar
    ) -> Date? {
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour],
            from: schedule.anchorDate ?? date
        )
        components.minute = schedule.minute
        components.second = 0

        guard let base = calendar.date(from: components) else { return nil }

        var steps = 0
        if base <= date {
            let elapsed = calendar.dateComponents([.hour], from: base, to: date).hour ?? 0
            steps = max(elapsed / schedule.interval, 0)
        }

        for _ in 0...maxIterations {
            guard let candidate = calendar.date(
                byAdding: .hour,
                value: steps * schedule.interval,
                to: base
            ) else { return nil }

            if candidate > date { return candidate }
            steps += 1
        }
        return nil
    }

    private static func nextDaily(
        _ schedule: ScriptSchedule,
        after date: Date,
        calendar: Calendar
    ) -> Date? {
        let anchorDay = calendar.startOfDay(for: schedule.anchorDate ?? date)
        let elapsedDays = calendar.dateComponents(
            [.day],
            from: anchorDay,
            to: calendar.startOfDay(for: date)
        ).day ?? 0

        var steps = elapsedDays > 0 ? elapsedDays / schedule.interval : 0

        for _ in 0...maxIterations {
            guard let day = calendar.date(
                byAdding: .day,
                value: steps * schedule.interval,
                to: anchorDay
            ) else { return nil }

            // `.nextTime` resolves wall-clock times that do not exist on a
            // spring-forward day to the next time that does.
            guard let candidate = calendar.date(
                bySettingHour: schedule.hour,
                minute: schedule.minute,
                second: 0,
                of: day,
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first,
                direction: .forward
            ) else { return nil }

            if candidate > date { return candidate }
            steps += 1
        }
        return nil
    }

    private static func nextWeekly(
        _ schedule: ScriptSchedule,
        after date: Date,
        calendar: Calendar
    ) -> Date? {
        var earliest: Date?

        for weekday in schedule.weekdays {
            var components = DateComponents()
            components.weekday = weekday
            components.hour = schedule.hour
            components.minute = schedule.minute
            components.second = 0

            guard let candidate = calendar.nextDate(
                after: date,
                matching: components,
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first,
                direction: .forward
            ) else { continue }

            if earliest == nil || candidate < earliest! {
                earliest = candidate
            }
        }
        return earliest
    }

    /// Walks month by month rather than using `nextDate(matching:)` so that
    /// "last day of month" and "skip months without day 31" are both explicit.
    private static func nextMonthly(
        _ schedule: ScriptSchedule,
        after date: Date,
        calendar: Calendar
    ) -> Date? {
        var monthComponents = calendar.dateComponents([.year, .month], from: date)

        for _ in 0..<maxIterations {
            guard let monthStart = calendar.date(from: monthComponents),
                  let dayRange = calendar.range(of: .day, in: .month, for: monthStart) else {
                return nil
            }

            let lastDay = dayRange.upperBound - 1
            let day = schedule.dayOfMonth == ScriptSchedule.lastDayOfMonth
                ? lastDay
                : schedule.dayOfMonth

            if day <= lastDay {
                var target = calendar.dateComponents([.year, .month], from: monthStart)
                target.day = day
                target.hour = schedule.hour
                target.minute = schedule.minute
                target.second = 0

                if let candidate = calendar.date(from: target), candidate > date {
                    return candidate
                }
            }

            guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart) else {
                return nil
            }
            monthComponents = calendar.dateComponents([.year, .month], from: nextMonth)
        }
        return nil
    }

    private static func truncatedToMinute(_ date: Date, calendar: Calendar) -> Date? {
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return calendar.date(from: components)
    }

    // MARK: - Missed runs

    /// The fire time a schedule should have hit between `reference` and `now`,
    /// or nil when nothing was missed. Only the *earliest* missed slot is
    /// returned — a machine asleep for a week owes one catch-up run, not 500.
    static func missedFireDate(
        for schedule: ScriptSchedule,
        since reference: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        guard reference < now,
              let candidate = nextFireDate(for: schedule, after: reference, calendar: calendar),
              candidate <= now else {
            return nil
        }
        return candidate
    }

    // MARK: - Human-readable description

    static func summary(for schedule: ScriptSchedule, calendar: Calendar = .current) -> String {
        let schedule = schedule.normalized()

        switch schedule.frequency {
        case .minutely:
            return schedule.interval == 1
                ? "Every minute"
                : "Every \(schedule.interval) minutes"

        case .hourly:
            let atMinute = String(format: ":%02d", schedule.minute)
            return schedule.interval == 1
                ? "Every hour at \(atMinute)"
                : "Every \(schedule.interval) hours at \(atMinute)"

        case .daily:
            return schedule.interval == 1
                ? "Every day at \(schedule.formattedTimeOfDay)"
                : "Every \(schedule.interval) days at \(schedule.formattedTimeOfDay)"

        case .weekly:
            let names = orderedWeekdays(schedule.weekdays, calendar: calendar)
                .map { weekdayName($0, calendar: calendar) }
                .joined(separator: ", ")
            return "Every week on \(names) at \(schedule.formattedTimeOfDay)"

        case .monthly:
            let dayText = schedule.dayOfMonth == ScriptSchedule.lastDayOfMonth
                ? "the last day"
                : "day \(schedule.dayOfMonth)"
            return "Every month on \(dayText) at \(schedule.formattedTimeOfDay)"
        }
    }

    static func weekdayName(_ weekday: Int, calendar: Calendar = .current) -> String {
        let symbols = calendar.shortWeekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return "?" }
        return symbols[weekday - 1]
    }

    /// Weekdays sorted by the calendar's own first day of week, so a locale
    /// starting on Monday does not render "Sun, Mon, Tue".
    static func orderedWeekdays(_ weekdays: Set<Int>, calendar: Calendar = .current) -> [Int] {
        let first = calendar.firstWeekday
        return weekdays.sorted { lhs, rhs in
            ((lhs - first + 7) % 7) < ((rhs - first + 7) % 7)
        }
    }

    /// All seven weekdays in the calendar's display order — for weekday pickers.
    static func allWeekdaysInDisplayOrder(calendar: Calendar = .current) -> [Int] {
        orderedWeekdays(Set(1...7), calendar: calendar)
    }
}
