import Foundation

// MARK: - Fixtures

private func fixedCalendar(_ timeZoneID: String = "Asia/Ho_Chi_Minh") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZoneID)!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

private func makeDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int = 0,
    _ minute: Int = 0,
    _ second: Int = 0,
    _ calendar: Calendar
) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    guard let date = calendar.date(from: components) else {
        fatalError("Invalid fixture date \(year)-\(month)-\(day)")
    }
    return date
}

/// Renders a date in the test calendar's own time zone so failures read as
/// wall-clock times rather than as absolute `Date` descriptions in UTC.
private func describe(_ date: Date?, _ calendar: Calendar) -> String {
    guard let date else { return "nil" }
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.string(from: date)
}

private func nextFire(
    _ schedule: ScriptSchedule,
    _ after: Date,
    _ calendar: Calendar
) -> Date? {
    ScheduleCalculator.nextFireDate(for: schedule, after: after, calendar: calendar)
}

// MARK: - Weekly

func testWeeklyMondayMidnight() {
    print("  testWeeklyMondayMidnight")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday]
    )

    // 2026-08-13 is a Thursday.
    let now = makeDate(2026, 8, 13, 10, 30, 0, calendar)
    let next = nextFire(schedule, now, calendar)

    assertEqual(describe(next, calendar), "2026-08-17 00:00", "weekly Monday 00:00 from a Thursday")
    if let next {
        assertEqual(calendar.component(.weekday, from: next), 2, "fire date must land on Monday")
    }
}

func testWeeklyIsStrictlyAfter() {
    print("  testWeeklyIsStrictlyAfter")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday]
    )

    // Evaluated at the exact fire instant it must return the following week,
    // otherwise the scheduler would re-fire the same slot forever.
    let now = makeDate(2026, 8, 17, 0, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-24 00:00",
                "weekly evaluated at fire time returns next week")
}

func testWeeklyMultipleWeekdaysPicksNearest() {
    print("  testWeeklyMultipleWeekdaysPicksNearest")
    let calendar = fixedCalendar()
    // Monday (2) and Wednesday (4).
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [2, 4]
    )

    let sunday = makeDate(2026, 8, 16, 12, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, sunday, calendar), calendar), "2026-08-17 00:00",
                "from Sunday the nearest slot is Monday")

    let monday = makeDate(2026, 8, 17, 1, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, monday, calendar), calendar), "2026-08-19 00:00",
                "past Monday's slot the nearest is Wednesday")
}

// MARK: - Daily

func testDailyNextDay() {
    print("  testDailyNextDay")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: true, frequency: .daily, hour: 9, minute: 0)

    let afterSlot = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, afterSlot, calendar), calendar), "2026-08-14 09:00",
                "daily past today's slot rolls to tomorrow")

    let beforeSlot = makeDate(2026, 8, 13, 8, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, beforeSlot, calendar), calendar), "2026-08-13 09:00",
                "daily before today's slot fires today")
}

func testDailyEveryThreeDays() {
    print("  testDailyEveryThreeDays")
    let calendar = fixedCalendar()
    let anchor = makeDate(2026, 8, 13, 0, 0, 0, calendar)
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .daily,
        interval: 3,
        hour: 9,
        minute: 0,
        anchorDate: anchor
    )

    let now = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-16 09:00",
                "every 3 days steps from the anchor day")

    let later = makeDate(2026, 8, 16, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, later, calendar), calendar), "2026-08-19 09:00",
                "every 3 days stays on the anchored grid")
}

func testDailyAnchorInFuture() {
    print("  testDailyAnchorInFuture")
    let calendar = fixedCalendar()
    let anchor = makeDate(2026, 9, 1, 0, 0, 0, calendar)
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .daily,
        interval: 5,
        hour: 9,
        minute: 0,
        anchorDate: anchor
    )

    let now = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-09-01 09:00",
                "a future anchor must not produce a date before the anchor")
}

// MARK: - Hourly

func testHourlyEveryHour() {
    print("  testHourlyEveryHour")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: true, frequency: .hourly, minute: 30)

    let now = makeDate(2026, 8, 13, 10, 45, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-13 11:30",
                "hourly at :30 past the slot rolls to the next hour")

    let before = makeDate(2026, 8, 13, 10, 15, 0, calendar)
    assertEqual(describe(nextFire(schedule, before, calendar), calendar), "2026-08-13 10:30",
                "hourly at :30 before the slot fires this hour")
}

func testHourlyEveryTwoHours() {
    print("  testHourlyEveryTwoHours")
    let calendar = fixedCalendar()
    let anchor = makeDate(2026, 8, 13, 8, 0, 0, calendar)
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .hourly,
        interval: 2,
        minute: 0,
        anchorDate: anchor
    )

    let now = makeDate(2026, 8, 13, 9, 15, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-13 10:00",
                "every 2 hours stays on the anchored even-hour grid")

    let later = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, later, calendar), calendar), "2026-08-13 12:00",
                "every 2 hours evaluated at the slot returns the next one")
}

// MARK: - Minutely

func testMinutelyEveryFifteen() {
    print("  testMinutelyEveryFifteen")
    let calendar = fixedCalendar()
    let anchor = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .minutely,
        interval: 15,
        anchorDate: anchor
    )

    let now = makeDate(2026, 8, 13, 10, 7, 30, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-13 10:15",
                "every 15 minutes snaps to the anchored grid")

    let onGrid = makeDate(2026, 8, 13, 10, 15, 0, calendar)
    assertEqual(describe(nextFire(schedule, onGrid, calendar), calendar), "2026-08-13 10:30",
                "every 15 minutes evaluated on the grid returns the next slot")
}

func testMinutelyTruncatesSeconds() {
    print("  testMinutelyTruncatesSeconds")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: true, frequency: .minutely, interval: 1)

    let now = makeDate(2026, 8, 13, 10, 0, 30, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-13 10:01",
                "a nil anchor is truncated to the minute, never mid-second")
}

func testMinutelyAnchorInFuture() {
    print("  testMinutelyAnchorInFuture")
    let calendar = fixedCalendar()
    let anchor = makeDate(2026, 8, 13, 12, 0, 0, calendar)
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .minutely,
        interval: 10,
        anchorDate: anchor
    )

    let now = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-13 12:00",
                "a future anchor is the first fire")
}

// MARK: - Monthly

func testMonthlyFirstDay() {
    print("  testMonthlyFirstDay")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: true, frequency: .monthly, hour: 0, minute: 0, dayOfMonth: 1)

    let now = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-09-01 00:00",
                "monthly on day 1")
}

func testMonthlySkipsMonthsWithoutDay31() {
    print("  testMonthlySkipsMonthsWithoutDay31")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: true, frequency: .monthly, hour: 0, minute: 0, dayOfMonth: 31)

    // April has 30 days — the next valid slot is 31 May.
    let april = makeDate(2026, 4, 15, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, april, calendar), calendar), "2026-05-31 00:00",
                "day 31 skips 30-day months")

    // February 2026 has 28 days.
    let february = makeDate(2026, 2, 5, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, february, calendar), calendar), "2026-03-31 00:00",
                "day 31 skips February")
}

func testMonthlyLastDayOfMonth() {
    print("  testMonthlyLastDayOfMonth")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .monthly,
        hour: 23,
        minute: 30,
        dayOfMonth: ScriptSchedule.lastDayOfMonth
    )

    let january = makeDate(2026, 1, 15, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, january, calendar), calendar), "2026-01-31 23:30",
                "last day of a 31-day month")

    let february = makeDate(2026, 2, 1, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, february, calendar), calendar), "2026-02-28 23:30",
                "last day of February in a common year")

    let april = makeDate(2026, 4, 1, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, april, calendar), calendar), "2026-04-30 23:30",
                "last day of a 30-day month")

    let leapFebruary = makeDate(2028, 2, 1, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, leapFebruary, calendar), calendar), "2028-02-29 23:30",
                "last day of February in a leap year")
}

func testMonthlyLeapDay() {
    print("  testMonthlyLeapDay")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: true, frequency: .monthly, hour: 0, minute: 0, dayOfMonth: 29)

    // 2026 is not a leap year — February is skipped entirely.
    let commonYear = makeDate(2026, 2, 1, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, commonYear, calendar), calendar), "2026-03-29 00:00",
                "day 29 skips February in a common year")

    // 2028 is a leap year — 29 February exists.
    let leapYear = makeDate(2028, 2, 1, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, leapYear, calendar), calendar), "2028-02-29 00:00",
                "day 29 fires on the leap day")
}

// MARK: - Daylight saving time

func testDailyAcrossSpringForward() {
    print("  testDailyAcrossSpringForward")
    let calendar = fixedCalendar("America/New_York")
    // 2026-03-08: clocks jump 02:00 → 03:00, so 02:30 does not exist that day.
    let schedule = ScriptSchedule(isEnabled: true, frequency: .daily, hour: 2, minute: 30)

    let now = makeDate(2026, 3, 7, 12, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-03-08 03:00",
                "a wall-clock time skipped by DST resolves to the next existing time")
}

func testDailyAcrossFallBack() {
    print("  testDailyAcrossFallBack")
    let calendar = fixedCalendar("America/New_York")
    // 2026-11-01: clocks fall back 02:00 → 01:00, so 01:30 happens twice.
    let schedule = ScriptSchedule(isEnabled: true, frequency: .daily, hour: 1, minute: 30)

    let now = makeDate(2026, 10, 31, 12, 0, 0, calendar)
    let next = nextFire(schedule, now, calendar)

    assertEqual(describe(next, calendar), "2026-11-01 01:30", "repeated wall-clock time still fires")
    if let next {
        assertEqual(calendar.timeZone.secondsFromGMT(for: next), -4 * 3600,
                    "the first (daylight) occurrence is chosen, not the second")
    }
}

func testWeeklyKeepsWallClockAcrossDST() {
    print("  testWeeklyKeepsWallClockAcrossDST")
    let calendar = fixedCalendar("America/New_York")
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday]
    )

    // The week of 2026-03-02 → 2026-03-09 contains the spring-forward Sunday.
    // Naive "+604800 seconds" arithmetic would land on 01:00, not 00:00.
    let monday = makeDate(2026, 3, 2, 0, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, monday, calendar), calendar), "2026-03-09 00:00",
                "weekly keeps its wall-clock time across a DST change")
}

// MARK: - Guards

func testDisabledScheduleNeverFires() {
    print("  testDisabledScheduleNeverFires")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(isEnabled: false, frequency: .daily, hour: 9)
    assertNil(nextFire(schedule, makeDate(2026, 8, 13, 0, 0, 0, calendar), calendar),
              "a disabled schedule has no next fire date")
}

func testNormalizedClampsValues() {
    print("  testNormalizedClampsValues")
    let raw = ScriptSchedule(
        isEnabled: true,
        frequency: .minutely,
        interval: 0,
        hour: 99,
        minute: -5,
        weekdays: [],
        dayOfMonth: 45
    )
    let normalized = raw.normalized()

    assertEqual(normalized.interval, 1, "interval below 1 is clamped up")
    assertEqual(normalized.hour, 23, "hour above 23 is clamped down")
    assertEqual(normalized.minute, 0, "negative minute is clamped up")
    assertEqual(normalized.dayOfMonth, 31, "dayOfMonth above 31 is clamped down")
    assertEqual(normalized.weekdays, [ScriptSchedule.monday], "empty weekdays falls back to Monday")

    let tooLarge = ScriptSchedule(isEnabled: true, frequency: .minutely, interval: 99_999).normalized()
    assertEqual(tooLarge.interval, 1440, "minutely interval is capped at a day")

    let weekly = ScriptSchedule(isEnabled: true, frequency: .weekly, interval: 5).normalized()
    assertEqual(weekly.interval, 1, "weekly does not support an interval")

    let badWeekday = ScriptSchedule(isEnabled: true, frequency: .weekly, weekdays: [0, 9, 3]).normalized()
    assertEqual(badWeekday.weekdays, [3], "out-of-range weekdays are dropped")

    let negativeDay = ScriptSchedule(isEnabled: true, frequency: .monthly, dayOfMonth: -3).normalized()
    assertEqual(negativeDay.dayOfMonth, ScriptSchedule.lastDayOfMonth,
                "negative dayOfMonth clamps to the last-day sentinel")
}

func testUnnormalizedScheduleStillFires() {
    print("  testUnnormalizedScheduleStillFires")
    let calendar = fixedCalendar()
    // interval 0 would loop forever if the calculator did not normalize first.
    let schedule = ScriptSchedule(isEnabled: true, frequency: .minutely, interval: 0)
    let now = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    assertEqual(describe(nextFire(schedule, now, calendar), calendar), "2026-08-13 10:01",
                "the calculator normalizes before computing")
}

// MARK: - Missed runs

func testMissedFireDateDetectsSkippedSlot() {
    print("  testMissedFireDateDetectsSkippedSlot")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday]
    )

    let reference = makeDate(2026, 8, 14, 9, 0, 0, calendar)  // Friday
    let now = makeDate(2026, 8, 18, 9, 0, 0, calendar)        // Tuesday
    let missed = ScheduleCalculator.missedFireDate(
        for: schedule, since: reference, now: now, calendar: calendar
    )

    assertEqual(describe(missed, calendar), "2026-08-17 00:00", "the skipped Monday is reported")
}

func testMissedFireDateReturnsNilWhenNothingMissed() {
    print("  testMissedFireDateReturnsNilWhenNothingMissed")
    let calendar = fixedCalendar()
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday]
    )

    let reference = makeDate(2026, 8, 17, 0, 0, 0, calendar)
    let now = makeDate(2026, 8, 18, 9, 0, 0, calendar)
    assertNil(ScheduleCalculator.missedFireDate(for: schedule, since: reference, now: now, calendar: calendar),
              "no catch-up when the last run already covered the slot")
}

func testMissedFireDateCollapsesLongOutage() {
    print("  testMissedFireDateCollapsesLongOutage")
    let calendar = fixedCalendar()
    let anchor = makeDate(2026, 8, 13, 10, 0, 0, calendar)
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .minutely,
        interval: 15,
        anchorDate: anchor
    )

    // A week asleep on a 15-minute schedule owes one catch-up run, not 672.
    let reference = anchor
    let now = makeDate(2026, 8, 20, 10, 0, 0, calendar)
    let missed = ScheduleCalculator.missedFireDate(
        for: schedule, since: reference, now: now, calendar: calendar
    )

    assertEqual(describe(missed, calendar), "2026-08-13 10:15",
                "only the earliest missed slot is returned")
}

// MARK: - Summaries

func testScheduleSummaries() {
    print("  testScheduleSummaries")
    let calendar = fixedCalendar()

    assertEqual(
        ScheduleCalculator.summary(
            for: ScriptSchedule(isEnabled: true, frequency: .minutely, interval: 1),
            calendar: calendar
        ),
        "Every minute", "minutely summary"
    )

    assertEqual(
        ScheduleCalculator.summary(
            for: ScriptSchedule(isEnabled: true, frequency: .minutely, interval: 15),
            calendar: calendar
        ),
        "Every 15 minutes", "minutely interval summary"
    )

    assertEqual(
        ScheduleCalculator.summary(
            for: ScriptSchedule(isEnabled: true, frequency: .hourly, interval: 2, minute: 5),
            calendar: calendar
        ),
        "Every 2 hours at :05", "hourly summary"
    )

    assertEqual(
        ScheduleCalculator.summary(
            for: ScriptSchedule(isEnabled: true, frequency: .daily, hour: 9, minute: 0),
            calendar: calendar
        ),
        "Every day at 09:00", "daily summary"
    )

    assertEqual(
        ScheduleCalculator.summary(
            for: ScriptSchedule(
                isEnabled: true,
                frequency: .weekly,
                hour: 0,
                minute: 0,
                weekdays: [ScriptSchedule.monday]
            ),
            calendar: calendar
        ),
        "Every week on Mon at 00:00", "weekly summary matches the requested use case"
    )

    assertEqual(
        ScheduleCalculator.summary(
            for: ScriptSchedule(
                isEnabled: true,
                frequency: .monthly,
                hour: 0,
                minute: 0,
                dayOfMonth: ScriptSchedule.lastDayOfMonth
            ),
            calendar: calendar
        ),
        "Every month on the last day at 00:00", "monthly last-day summary"
    )
}

func testWeekdayOrderingFollowsCalendar() {
    print("  testWeekdayOrderingFollowsCalendar")
    var sundayFirst = fixedCalendar()
    sundayFirst.firstWeekday = 1
    assertEqual(ScheduleCalculator.orderedWeekdays([1, 2, 7], calendar: sundayFirst), [1, 2, 7],
                "Sunday-first ordering")

    var mondayFirst = fixedCalendar()
    mondayFirst.firstWeekday = 2
    assertEqual(ScheduleCalculator.orderedWeekdays([1, 2, 7], calendar: mondayFirst), [2, 7, 1],
                "Monday-first ordering puts Sunday last")

    assertEqual(ScheduleCalculator.allWeekdaysInDisplayOrder(calendar: mondayFirst),
                [2, 3, 4, 5, 6, 7, 1], "all weekdays follow the calendar's first day")
}

// MARK: - Persistence

func testLegacyScriptJSONDecodesWithoutSchedule() {
    print("  testLegacyScriptJSONDecodesWithoutSchedule")
    // Exactly the shape written by builds before the scheduler existed.
    let legacy = """
    [{"workingDirectory":"","isAutoStart":false,"killCommand":"pkill -f gkg",\
    "id":"A9464183-7827-4E40-8E6B-766C28A169F6","createdAt":789992090.433466,\
    "updatedAt":789992090.433466,"command":"gkg server start","name":"GKG"}]
    """

    guard let data = legacy.data(using: .utf8) else {
        assert(false, "fixture encoding failed")
        return
    }

    do {
        let scripts = try JSONDecoder().decode([Script].self, from: data)
        assertEqual(scripts.count, 1, "legacy config still decodes")
        assertEqual(scripts.first?.name, "GKG", "legacy fields survive")
        assertNil(scripts.first?.schedule, "a missing schedule decodes as nil")
        assertEqual(scripts.first?.hasActiveSchedule, false, "nil schedule is not active")
    } catch {
        assert(false, "legacy config must decode, got error: \(error)")
    }
}

func testScriptWithScheduleRoundTrips() {
    print("  testScriptWithScheduleRoundTrips")
    let schedule = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday],
        overlapPolicy: .restart,
        catchUpMissed: false,
        anchorDate: Date(timeIntervalSince1970: 1_770_000_000)
    )
    let script = Script(name: "Clean Cache", command: "rm -rf ~/Library/Caches/tmp", schedule: schedule)

    do {
        let data = try JSONEncoder().encode([script])
        let decoded = try JSONDecoder().decode([Script].self, from: data)
        assertEqual(decoded.first?.schedule, schedule, "schedule survives an encode/decode round trip")
        assertEqual(decoded.first?.hasActiveSchedule, true, "enabled schedule stays active")
    } catch {
        assert(false, "round trip must not throw, got error: \(error)")
    }
}

func testPartialScheduleJSONUsesDefaults() {
    print("  testPartialScheduleJSONUsesDefaults")
    // Simulates a schedule written by an older build that lacked newer fields.
    let partial = """
    {"isEnabled":true,"frequency":"weekly"}
    """

    guard let data = partial.data(using: .utf8) else {
        assert(false, "fixture encoding failed")
        return
    }

    do {
        let schedule = try JSONDecoder().decode(ScriptSchedule.self, from: data)
        assertEqual(schedule.isEnabled, true, "present fields are honoured")
        assertEqual(schedule.frequency, .weekly, "present fields are honoured")
        assertEqual(schedule.interval, 1, "missing interval defaults")
        assertEqual(schedule.overlapPolicy, .skip, "missing overlap policy defaults to skip")
        assertEqual(schedule.catchUpMissed, true, "missing catch-up flag defaults to on")
        assertNil(schedule.anchorDate, "missing anchor stays nil")
    } catch {
        assert(false, "partial schedule must decode, got error: \(error)")
    }
}

func testCorruptScheduleJSONIsNormalizedOnDecode() {
    print("  testCorruptScheduleJSONIsNormalizedOnDecode")
    let corrupt = """
    {"isEnabled":true,"frequency":"weekly","interval":7,"hour":81,"minute":-9,"weekdays":[],"dayOfMonth":99}
    """

    guard let data = corrupt.data(using: .utf8) else {
        assert(false, "fixture encoding failed")
        return
    }

    do {
        let schedule = try JSONDecoder().decode(ScriptSchedule.self, from: data)
        assertEqual(schedule.interval, 1, "weekly interval normalized on decode")
        assertEqual(schedule.hour, 23, "hour normalized on decode")
        assertEqual(schedule.minute, 0, "minute normalized on decode")
        assertEqual(schedule.dayOfMonth, 31, "dayOfMonth normalized on decode")
        assertEqual(schedule.weekdays, [ScriptSchedule.monday], "weekdays normalized on decode")
    } catch {
        assert(false, "corrupt schedule must decode, got error: \(error)")
    }
}

func testScheduleRuntimeStateRoundTrips() {
    print("  testScheduleRuntimeStateRoundTrips")
    let id = UUID()
    let state = ScheduleRuntimeState(
        lastRunAt: Date(timeIntervalSince1970: 1_770_000_000),
        lastOutcome: .skipped
    )

    do {
        let data = try JSONEncoder().encode([id: state])
        let decoded = try JSONDecoder().decode([UUID: ScheduleRuntimeState].self, from: data)
        assertEqual(decoded[id], state, "runtime state survives a round trip")
    } catch {
        assert(false, "runtime state round trip must not throw, got error: \(error)")
    }
}

func testReanchoredScheduleResetsOnlyEnabledSchedules() {
    print("  testReanchoredScheduleResetsOnlyEnabledSchedules")
    let calendar = fixedCalendar()
    let oldAnchor = makeDate(2020, 1, 1, 0, 0, 0, calendar)
    let now = makeDate(2026, 8, 13, 10, 0, 0, calendar)

    assertNil(ScriptManager.reanchoredSchedule(nil, now: now), "nil schedule stays nil")

    let disabled = ScriptSchedule(isEnabled: false, frequency: .weekly, anchorDate: oldAnchor)
    assertEqual(ScriptManager.reanchoredSchedule(disabled, now: now)?.anchorDate, oldAnchor,
                "a disabled schedule keeps its anchor")

    let enabled = ScriptSchedule(
        isEnabled: true,
        frequency: .weekly,
        hour: 0,
        minute: 0,
        weekdays: [ScriptSchedule.monday],
        anchorDate: oldAnchor
    )
    let reanchored = ScriptManager.reanchoredSchedule(enabled, now: now)

    assertEqual(reanchored?.anchorDate, now, "an enabled schedule is re-anchored to now")
    assertEqual(reanchored?.frequency, .weekly, "re-anchoring leaves the configuration alone")
    assertEqual(reanchored?.weekdays, [ScriptSchedule.monday], "re-anchoring leaves the weekdays alone")

    // A six-year-old anchor would otherwise register as a missed run.
    assertNotNil(ScheduleCalculator.missedFireDate(for: enabled, since: oldAnchor, now: now, calendar: calendar),
                 "the stale anchor would have triggered a catch-up run")
    if let reanchored {
        assertNil(ScheduleCalculator.missedFireDate(for: reanchored, since: now, now: now, calendar: calendar),
                  "the re-anchored schedule owes nothing")
    }
}

// MARK: - Suite

func runScheduleTests() {
    print("[ScheduleCalculator — Weekly]")
    testWeeklyMondayMidnight()
    testWeeklyIsStrictlyAfter()
    testWeeklyMultipleWeekdaysPicksNearest()

    print("\n[ScheduleCalculator — Daily]")
    testDailyNextDay()
    testDailyEveryThreeDays()
    testDailyAnchorInFuture()

    print("\n[ScheduleCalculator — Hourly]")
    testHourlyEveryHour()
    testHourlyEveryTwoHours()

    print("\n[ScheduleCalculator — Minutely]")
    testMinutelyEveryFifteen()
    testMinutelyTruncatesSeconds()
    testMinutelyAnchorInFuture()

    print("\n[ScheduleCalculator — Monthly]")
    testMonthlyFirstDay()
    testMonthlySkipsMonthsWithoutDay31()
    testMonthlyLastDayOfMonth()
    testMonthlyLeapDay()

    print("\n[ScheduleCalculator — Daylight saving]")
    testDailyAcrossSpringForward()
    testDailyAcrossFallBack()
    testWeeklyKeepsWallClockAcrossDST()

    print("\n[ScheduleCalculator — Guards]")
    testDisabledScheduleNeverFires()
    testNormalizedClampsValues()
    testUnnormalizedScheduleStillFires()

    print("\n[ScheduleCalculator — Missed runs]")
    testMissedFireDateDetectsSkippedSlot()
    testMissedFireDateReturnsNilWhenNothingMissed()
    testMissedFireDateCollapsesLongOutage()

    print("\n[ScheduleCalculator — Summaries]")
    testScheduleSummaries()
    testWeekdayOrderingFollowsCalendar()

    print("\n[Schedule persistence]")
    testLegacyScriptJSONDecodesWithoutSchedule()
    testScriptWithScheduleRoundTrips()
    testPartialScheduleJSONUsesDefaults()
    testCorruptScheduleJSONIsNormalizedOnDecode()
    testScheduleRuntimeStateRoundTrips()
    testReanchoredScheduleResetsOnlyEnabledSchedules()
}
