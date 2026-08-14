import SwiftUI

/// Schedule controls shared by the "New Script" form and the edit form, so the
/// two never drift apart. Renders bare rows — the caller supplies the `Section`.
struct ScheduleEditorView: View {
    @Binding var schedule: ScriptSchedule

    private var calendar: Calendar { .current }

    // Rows are emitted straight into the enclosing Form section rather than
    // wrapped in a stack, so each control lays out as a native grouped row.
    var body: some View {
        Toggle("Run on a schedule", isOn: enabledBinding)

        if schedule.isEnabled {
            Picker("Repeat", selection: frequencyBinding) {
                ForEach(ScheduleFrequency.allCases) { frequency in
                    Text(frequency.displayName).tag(frequency)
                }
            }

            if schedule.frequency.supportsInterval {
                intervalRow
            }

            if schedule.frequency == .hourly {
                minuteOfHourRow
            }

            if schedule.frequency == .weekly {
                weekdayRow
            }

            if schedule.frequency == .monthly {
                dayOfMonthRow
            }

            if schedule.usesTimeOfDay {
                DatePicker("At time", selection: timeOfDayBinding, displayedComponents: .hourAndMinute)
            }

            Picker("If already running", selection: overlapBinding) {
                ForEach(ScheduleOverlapPolicy.allCases) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }

            Toggle("Run missed schedule at launch", isOn: catchUpBinding)

            previewRow
        }
    }

    // MARK: - Rows

    private var intervalRow: some View {
        Stepper(
            value: intervalBinding,
            in: 1...schedule.frequency.maxInterval
        ) {
            Text(intervalLabel)
        }
    }

    private var intervalLabel: String {
        let unit = schedule.interval == 1
            ? schedule.frequency.unitName
            : schedule.frequency.pluralUnitName
        return schedule.interval == 1 ? "Every \(unit)" : "Every \(schedule.interval) \(unit)"
    }

    private var minuteOfHourRow: some View {
        Picker("At minute", selection: minuteBinding) {
            ForEach(0..<60, id: \.self) { minute in
                Text(String(format: ":%02d", minute)).tag(minute)
            }
        }
    }

    private var weekdayRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("On days")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 4) {
                ForEach(ScheduleCalculator.allWeekdaysInDisplayOrder(calendar: calendar), id: \.self) { weekday in
                    weekdayChip(weekday)
                }
            }
        }
    }

    private func weekdayChip(_ weekday: Int) -> some View {
        let isSelected = schedule.weekdays.contains(weekday)

        return Button {
            toggleWeekday(weekday)
        } label: {
            Text(ScheduleCalculator.weekdayName(weekday, calendar: calendar))
                .font(.caption)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(isSelected ? Color.accentColor : Color.gray.opacity(0.15))
                .foregroundColor(isSelected ? .white : .primary)
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
        .help(isSelected && schedule.weekdays.count == 1
              ? "At least one day must stay selected"
              : "Toggle \(ScheduleCalculator.weekdayName(weekday, calendar: calendar))")
        .pointingHandCursor()
    }

    private var dayOfMonthRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("On day", selection: dayOfMonthBinding) {
                Text("Last day of month").tag(ScriptSchedule.lastDayOfMonth)
                ForEach(1...31, id: \.self) { day in
                    Text("\(day)").tag(day)
                }
            }

            if schedule.dayOfMonth > 28 {
                Label("Months without day \(schedule.dayOfMonth) are skipped.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var previewRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ScheduleCalculator.summary(for: schedule, calendar: calendar))
                .font(.caption)
                .foregroundColor(.secondary)

            if let next = ScheduleCalculator.nextFireDate(for: schedule, after: Date(), calendar: calendar) {
                Text("Next run: \(DateFormatter.scheduleRunDate.string(from: next))")
                    .font(.caption)
                    .foregroundColor(.accentColor)
            } else {
                Text("This schedule never fires — check the settings above.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Bindings

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { schedule.isEnabled },
            set: { newValue in
                schedule.isEnabled = newValue
                // Re-anchoring on enable stops a schedule that was switched off
                // months ago from claiming a huge backlog of missed runs.
                if newValue {
                    resetAnchor()
                }
            }
        )
    }

    private var frequencyBinding: Binding<ScheduleFrequency> {
        Binding(
            get: { schedule.frequency },
            set: { newValue in
                schedule.frequency = newValue
                schedule = schedule.normalized()
                resetAnchor()
            }
        )
    }

    private var intervalBinding: Binding<Int> {
        Binding(
            get: { schedule.interval },
            set: { newValue in
                schedule.interval = newValue
                resetAnchor()
            }
        )
    }

    private var minuteBinding: Binding<Int> {
        Binding(
            get: { schedule.minute },
            set: { schedule.minute = $0 }
        )
    }

    private var dayOfMonthBinding: Binding<Int> {
        Binding(
            get: { schedule.dayOfMonth },
            set: { schedule.dayOfMonth = $0 }
        )
    }

    private var overlapBinding: Binding<ScheduleOverlapPolicy> {
        Binding(
            get: { schedule.overlapPolicy },
            set: { schedule.overlapPolicy = $0 }
        )
    }

    private var catchUpBinding: Binding<Bool> {
        Binding(
            get: { schedule.catchUpMissed },
            set: { schedule.catchUpMissed = $0 }
        )
    }

    /// `DatePicker` needs a full `Date`; only the time components are read back.
    private var timeOfDayBinding: Binding<Date> {
        Binding(
            get: {
                var components = calendar.dateComponents([.year, .month, .day], from: Date())
                components.hour = schedule.hour
                components.minute = schedule.minute
                return calendar.date(from: components) ?? Date()
            },
            set: { newValue in
                let components = calendar.dateComponents([.hour, .minute], from: newValue)
                schedule.hour = components.hour ?? 0
                schedule.minute = components.minute ?? 0
            }
        )
    }

    // MARK: - Actions

    private func toggleWeekday(_ weekday: Int) {
        var weekdays = schedule.weekdays
        if weekdays.contains(weekday) {
            // A weekly schedule with no days selected would never fire.
            guard weekdays.count > 1 else { return }
            weekdays.remove(weekday)
        } else {
            weekdays.insert(weekday)
        }
        schedule.weekdays = weekdays
    }

    private func resetAnchor() {
        schedule.anchorDate = Date()
    }
}

/// Read-only schedule summary for the script detail pane.
struct ScheduleSummaryView: View {
    let script: Script
    @ObservedObject var scheduler: SchedulerService

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if script.hasActiveSchedule {
                HStack(spacing: 6) {
                    Image(systemName: "clock.fill")
                        .foregroundColor(.accentColor)
                    Text(ScheduleCalculator.summary(for: script.effectiveSchedule))
                }

                LabeledRow(label: "Next run", value: nextRunText, isMuted: !scheduler.isEnabled)
                LabeledRow(label: "Last run", value: lastRunText, isMuted: false)
                LabeledRow(label: "If already running",
                           value: script.effectiveSchedule.overlapPolicy.displayName,
                           isMuted: false)

                if !scheduler.isEnabled {
                    Label("The scheduler is turned off in Settings.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .foregroundColor(.secondary)
                    Text("No schedule")
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var nextRunText: String {
        guard scheduler.isEnabled else { return "Scheduler disabled" }
        guard let next = scheduler.nextRunDate(for: script.id) else { return "Not scheduled yet" }
        return DateFormatter.scheduleRunDate.string(from: next)
    }

    private var lastRunText: String {
        guard let last = scheduler.lastRunDate(for: script.id) else { return "Never" }
        let formatted = DateFormatter.scheduleRunDate.string(from: last)
        guard let outcome = scheduler.lastOutcome(for: script.id) else { return formatted }
        return "\(formatted) (\(outcome.logDescription))"
    }
}

private struct LabeledRow: View {
    let label: String
    let value: String
    let isMuted: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(label):")
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.caption)
                .foregroundColor(isMuted ? .secondary : .primary)
                .textSelection(.enabled)
        }
    }
}
