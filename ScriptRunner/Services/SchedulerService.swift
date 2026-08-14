import AppKit
import Combine
import Foundation
import UserNotifications

/// Drives scheduled script runs from a single timer.
///
/// Everything runs on the main queue: `ScriptManager` deliberately is not
/// `@MainActor` and mutates its published state from the main thread, so the
/// scheduler stays on the same thread rather than adding a second writer.
final class SchedulerService: ObservableObject {

    static let shared = SchedulerService()

    static let enabledDefaultsKey = "scheduler.isEnabled"
    static let notifyDefaultsKey = "scheduler.notifyOnRun"
    private static let runtimeStateDefaultsKey = "ScriptRunner.scheduleState"

    /// The timer never sleeps longer than this even when the next run is days
    /// away, so wall-clock drift, timer coalescing and any missed system
    /// notification self-correct within a minute.
    private static let maxSleepInterval: TimeInterval = 60
    private static let minSleepInterval: TimeInterval = 1

    /// Pending fire time per script — what the timer is actually waiting for.
    @Published private(set) var nextFireDates: [UUID: Date] = [:]

    /// Persisted bookkeeping from previous runs. Published so schedule details
    /// in the UI refresh when a run happens.
    @Published private(set) var runtimeStates: [UUID: ScheduleRuntimeState] = [:]

    @Published var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledDefaultsKey)
            reschedule()
        }
    }

    @Published var notifyOnRun: Bool {
        didSet {
            guard oldValue != notifyOnRun else { return }
            UserDefaults.standard.set(notifyOnRun, forKey: Self.notifyDefaultsKey)
        }
    }

    private weak var manager: ScriptManager?
    private var timer: DispatchSourceTimer?
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?

    /// Last seen schedule per script, used to detect edits so a changed
    /// schedule drops its stale pending fire date instead of honouring it.
    private var knownSchedules: [UUID: ScriptSchedule] = [:]

    private init() {
        UserDefaults.standard.register(defaults: [
            Self.enabledDefaultsKey: true,
            Self.notifyDefaultsKey: false
        ])
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        notifyOnRun = UserDefaults.standard.bool(forKey: Self.notifyDefaultsKey)
        runtimeStates = Self.loadRuntimeStates()
    }

    deinit {
        timer?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        endActivity()
    }

    // MARK: - Lifecycle

    func start(manager: ScriptManager) {
        self.manager = manager
        observeSystemEvents()

        manager.$scripts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] scripts in
                self?.handleScriptsChanged(scripts)
            }
            .store(in: &cancellables)
    }

    func stop() {
        timer?.cancel()
        timer = nil
        endActivity()
    }

    /// Discards every pending fire date and recomputes from scratch. Used when
    /// the clock or time zone moves, which invalidates previously computed dates.
    func reschedule() {
        nextFireDates.removeAll()
        evaluate(now: Date())
    }

    // MARK: - Queries for the UI

    func nextRunDate(for scriptId: UUID) -> Date? {
        nextFireDates[scriptId]
    }

    func lastRunDate(for scriptId: UUID) -> Date? {
        runtimeStates[scriptId]?.lastRunAt
    }

    func lastOutcome(for scriptId: UUID) -> ScheduledRunOutcome? {
        runtimeStates[scriptId]?.lastOutcome
    }

    // MARK: - Change tracking

    private func handleScriptsChanged(_ scripts: [Script]) {
        var liveIds = Set<UUID>()
        var runtimeChanged = false

        for script in scripts {
            liveIds.insert(script.id)
            let schedule: ScriptSchedule? = script.hasActiveSchedule ? script.effectiveSchedule : nil

            if knownSchedules[script.id] != schedule {
                knownSchedules[script.id] = schedule
                nextFireDates.removeValue(forKey: script.id)
            }
        }

        for id in knownSchedules.keys where !liveIds.contains(id) {
            knownSchedules.removeValue(forKey: id)
            nextFireDates.removeValue(forKey: id)
        }

        for id in runtimeStates.keys where !liveIds.contains(id) {
            runtimeStates.removeValue(forKey: id)
            runtimeChanged = true
        }

        if runtimeChanged {
            saveRuntimeStates()
        }

        evaluate(now: Date())
    }

    private func observeSystemEvents() {
        guard observers.isEmpty else { return }

        // Timers do not fire while the machine is asleep; on wake, any pending
        // date already in the past is due and runs immediately — exactly once,
        // no matter how long the machine slept.
        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.evaluate(now: Date())
            }
        )

        for name in [NSNotification.Name.NSSystemClockDidChange,
                     NSNotification.Name.NSSystemTimeZoneDidChange] {
            observers.append(
                NotificationCenter.default.addObserver(
                    forName: name,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.reschedule()
                }
            )
        }
    }

    // MARK: - Evaluation

    private func evaluate(now: Date) {
        guard let manager else {
            stopTimerAndActivity()
            return
        }

        let active = manager.scripts.filter { $0.hasActiveSchedule }

        guard isEnabled, !active.isEmpty else {
            nextFireDates.removeAll()
            stopTimerAndActivity()
            return
        }

        beginActivity()

        var updated: [UUID: Date] = [:]
        var due: [Script] = []

        for script in active {
            let schedule = script.effectiveSchedule
            var pending = nextFireDates[script.id]
                ?? initialFireDate(for: script, schedule: schedule, now: now)

            // At most one run per evaluation: a week of downtime on a
            // 15-minute schedule owes one catch-up run, not six hundred.
            if let candidate = pending, candidate <= now {
                due.append(script)
                pending = ScheduleCalculator.nextFireDate(for: schedule, after: now)
            }

            updated[script.id] = pending
        }

        // Assigned only on a real change — evaluation runs at least once a
        // minute and an unconditional write would re-render every script row.
        if updated != nextFireDates {
            nextFireDates = updated
        }

        for script in due {
            fire(script, now: now)
        }

        armTimer(now: now)
    }

    /// The first fire date for a script the scheduler is not yet tracking —
    /// a missed slot when catch-up is on, otherwise the next slot from now.
    private func initialFireDate(for script: Script, schedule: ScriptSchedule, now: Date) -> Date? {
        if schedule.catchUpMissed {
            // Fall back to the anchor so a schedule created before the app was
            // quit still counts as having a slot to miss.
            let reference = runtimeStates[script.id]?.lastRunAt ?? schedule.anchorDate
            if let reference,
               let missed = ScheduleCalculator.missedFireDate(for: schedule, since: reference, now: now) {
                return missed
            }
        }
        return ScheduleCalculator.nextFireDate(for: schedule, after: now)
    }

    private func fire(_ script: Script, now: Date) {
        guard let manager else { return }

        let outcome = manager.runScheduled(script, policy: script.effectiveSchedule.overlapPolicy)

        // The slot is consumed even when the run was skipped, otherwise the
        // same missed slot would be replayed on the next evaluation.
        runtimeStates[script.id] = ScheduleRuntimeState(lastRunAt: now, lastOutcome: outcome)
        saveRuntimeStates()

        if let next = nextFireDates[script.id] {
            manager.logs[script.id]?.append("Next scheduled run: \(DateFormatter.scheduleRunDate.string(from: next))")
        }

        if notifyOnRun {
            sendNotification(script: script, outcome: outcome)
        }
    }

    // MARK: - Timer

    private func armTimer(now: Date) {
        let interval: TimeInterval
        if let earliest = nextFireDates.values.min() {
            interval = min(
                max(earliest.timeIntervalSince(now), Self.minSleepInterval),
                Self.maxSleepInterval
            )
        } else {
            interval = Self.maxSleepInterval
        }

        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + interval, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            self?.evaluate(now: Date())
        }
        timer = source
        source.resume()
    }

    private func stopTimerAndActivity() {
        timer?.cancel()
        timer = nil
        endActivity()
    }

    // MARK: - App Nap

    private func beginActivity() {
        guard activity == nil else { return }
        // Prevents App Nap from throttling the timer while still letting the
        // machine sleep normally.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .automaticTerminationDisabled],
            reason: "Waiting to run scheduled scripts"
        )
    }

    private func endActivity() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
    }

    // MARK: - Persistence

    private static func loadRuntimeStates() -> [UUID: ScheduleRuntimeState] {
        guard let data = UserDefaults.standard.data(forKey: runtimeStateDefaultsKey),
              let decoded = try? JSONDecoder().decode([UUID: ScheduleRuntimeState].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveRuntimeStates() {
        guard let data = try? JSONEncoder().encode(runtimeStates) else { return }
        UserDefaults.standard.set(data, forKey: Self.runtimeStateDefaultsKey)
    }

    // MARK: - Notifications

    private func sendNotification(script: Script, outcome: ScheduledRunOutcome) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else {
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "Scheduled Run"
            switch outcome {
            case .started:
                content.body = "\(script.name) started on schedule"
            case .restarted:
                content.body = "\(script.name) restarted on schedule"
            case .skipped:
                content.body = "\(script.name) skipped — already running"
            }

            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )

            center.add(request) { error in
                guard let error else { return }
                print("Failed to schedule run notification: \(error.localizedDescription)")
            }
        }
    }
}
