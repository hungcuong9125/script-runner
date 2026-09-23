import Foundation

/// Pure calendar math for schedules. All arithmetic goes through `Calendar`
/// so results stay correct across DST and variable-length months.
enum ScheduleCalculator {

    /// Iteration cap (512 months ≈ 42 years) so a pathological schedule can't spin.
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

            // `.nextTime` maps wall-clock times skipped by spring-forward to the next valid time.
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

    /// Walks month by month so "last day" and "skip months without day N" stay explicit.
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

    /// The earliest fire time missed between `reference` and `now`, or nil;
    /// a long outage owes a single catch-up run.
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

    /// Weekdays in the calendar's first-day-of-week order.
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
