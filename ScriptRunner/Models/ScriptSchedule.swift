import Foundation

enum ScheduleFrequency: String, Codable, CaseIterable, Identifiable {
    case minutely
    case hourly
    case daily
    case weekly
    case monthly

    var id: String { rawValue }

    var unitName: String {
        switch self {
        case .minutely: return "minute"
        case .hourly: return "hour"
        case .daily: return "day"
        case .weekly: return "week"
        case .monthly: return "month"
        }
    }

    var pluralUnitName: String {
        switch self {
        case .minutely: return "minutes"
        case .hourly: return "hours"
        case .daily: return "days"
        case .weekly: return "weeks"
        case .monthly: return "months"
        }
    }

    var displayName: String {
        switch self {
        case .minutely: return "Minutes"
        case .hourly: return "Hourly"
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        }
    }

    /// Weekly and monthly always repeat once per period — only the shorter
    /// frequencies expose an "every N" interval, which keeps the calendar math
    /// free of anchor drift across DST and variable-length months.
    var supportsInterval: Bool {
        switch self {
        case .minutely, .hourly, .daily: return true
        case .weekly, .monthly: return false
        }
    }

    var maxInterval: Int {
        switch self {
        case .minutely: return 1440
        case .hourly: return 24
        case .daily: return 365
        case .weekly, .monthly: return 1
        }
    }
}

enum ScheduleOverlapPolicy: String, Codable, CaseIterable, Identifiable {
    case skip
    case restart

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .skip: return "Skip this run"
        case .restart: return "Restart the script"
        }
    }
}

enum ScheduledRunOutcome: String, Codable, Equatable {
    case started
    case restarted
    case skipped

    var logDescription: String {
        switch self {
        case .started: return "started"
        case .restarted: return "restarted"
        case .skipped: return "skipped"
        }
    }
}

/// Bookkeeping the scheduler writes after every fire. Stored under its own
/// UserDefaults key rather than inside `Script`, so a scheduled run never
/// rewrites the script array — which would bump `updatedAt` and re-publish
/// `ScriptManager.scripts`, feeding the scheduler's own change observer.
struct ScheduleRuntimeState: Codable, Equatable {
    var lastRunAt: Date?
    var lastOutcome: ScheduledRunOutcome?

    init(lastRunAt: Date? = nil, lastOutcome: ScheduledRunOutcome? = nil) {
        self.lastRunAt = lastRunAt
        self.lastOutcome = lastOutcome
    }
}

/// User-configured schedule for a script. Runtime bookkeeping (last run time,
/// last outcome) deliberately lives in `ScheduleRuntimeState`, not here, so
/// firing a schedule never rewrites the persisted `Script` array.
struct ScriptSchedule: Codable, Equatable, Hashable {

    /// Sentinel for `dayOfMonth` meaning "whatever the last day of that month is".
    static let lastDayOfMonth = 0

    /// `Calendar.weekday` convention: 1 = Sunday … 7 = Saturday.
    static let monday = 2

    var isEnabled: Bool
    var frequency: ScheduleFrequency
    var interval: Int
    var hour: Int
    var minute: Int
    var weekdays: Set<Int>
    var dayOfMonth: Int
    var overlapPolicy: ScheduleOverlapPolicy
    var catchUpMissed: Bool
    var anchorDate: Date?

    init(
        isEnabled: Bool = false,
        frequency: ScheduleFrequency = .daily,
        interval: Int = 1,
        hour: Int = 9,
        minute: Int = 0,
        weekdays: Set<Int> = [ScriptSchedule.monday],
        dayOfMonth: Int = 1,
        overlapPolicy: ScheduleOverlapPolicy = .skip,
        catchUpMissed: Bool = true,
        anchorDate: Date? = nil
    ) {
        self.isEnabled = isEnabled
        self.frequency = frequency
        self.interval = interval
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.dayOfMonth = dayOfMonth
        self.overlapPolicy = overlapPolicy
        self.catchUpMissed = catchUpMissed
        self.anchorDate = anchorDate
    }

    // Hand-written so a schedule saved by an older build — or a future build that
    // gains another field — still decodes instead of throwing `keyNotFound`.
    // Swift's synthesized decoder ignores property default values.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ScriptSchedule()

        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        frequency = try container.decodeIfPresent(ScheduleFrequency.self, forKey: .frequency) ?? fallback.frequency
        interval = try container.decodeIfPresent(Int.self, forKey: .interval) ?? fallback.interval
        hour = try container.decodeIfPresent(Int.self, forKey: .hour) ?? fallback.hour
        minute = try container.decodeIfPresent(Int.self, forKey: .minute) ?? fallback.minute
        weekdays = try container.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? fallback.weekdays
        dayOfMonth = try container.decodeIfPresent(Int.self, forKey: .dayOfMonth) ?? fallback.dayOfMonth
        overlapPolicy = try container.decodeIfPresent(ScheduleOverlapPolicy.self, forKey: .overlapPolicy) ?? fallback.overlapPolicy
        catchUpMissed = try container.decodeIfPresent(Bool.self, forKey: .catchUpMissed) ?? fallback.catchUpMissed
        anchorDate = try container.decodeIfPresent(Date.self, forKey: .anchorDate)

        self = normalized()
    }

    /// Clamps every field into a range the calculator can actually satisfy, so
    /// hand-edited or corrupted JSON can never produce a schedule that never fires.
    func normalized() -> ScriptSchedule {
        var copy = self
        copy.interval = min(max(interval, 1), frequency.maxInterval)
        copy.hour = min(max(hour, 0), 23)
        copy.minute = min(max(minute, 0), 59)
        copy.dayOfMonth = min(max(dayOfMonth, ScriptSchedule.lastDayOfMonth), 31)

        let validWeekdays = weekdays.filter { (1...7).contains($0) }
        copy.weekdays = validWeekdays.isEmpty ? [ScriptSchedule.monday] : validWeekdays

        if !frequency.supportsInterval {
            copy.interval = 1
        }
        return copy
    }

    var usesTimeOfDay: Bool {
        switch frequency {
        case .minutely: return false
        case .hourly: return false
        case .daily, .weekly, .monthly: return true
        }
    }

    var formattedTimeOfDay: String {
        String(format: "%02d:%02d", hour, minute)
    }
}
