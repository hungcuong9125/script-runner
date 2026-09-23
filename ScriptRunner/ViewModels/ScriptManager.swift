import Foundation
import Combine
import UserNotifications

// Not annotated @MainActor because ShellExecutor.execute() runs termination handlers
// that dispatch to DispatchQueue.main, and terminateAllScriptsForAppExit accesses state
// from the main thread (AppKit's applicationWillTerminate). All @Published mutations
// happen via DispatchQueue.main.async or from main-thread callers.
class ScriptManager: ObservableObject {
    static let shared = ScriptManager()

    @Published private(set) var scripts: [Script] = []
    @Published private(set) var statuses: [UUID: ScriptStatus] = [:]
    @Published private(set) var logs: [UUID: LogStore] = [:]

    private var handles: [UUID: ExecutorHandle] = [:]
    private var killHandles: [UUID: ExecutorHandle] = [:]
    private let executor: CommandExecutor = ShellExecutor()
    private let storageKey = "ScriptRunner.scripts"
    private var pendingRestartIds: Set<UUID> = []
    private var manuallyStoppedIds: Set<UUID> = []

    static let logDirectory: String = {
        let home = ShellExecutor.realHomeDirectory
        return (home as NSString).appendingPathComponent("Library/Logs/ScriptRunner")
    }()

    func logFilePath(for script: Script) -> String {
        let safeName = Self.sanitizeFileName(script.name)
        return "\(Self.logDirectory)/\(safeName)-\(script.id.uuidString.prefix(8)).log"
    }

    private static let unsafeFileNameChars = CharacterSet(charactersIn: "/:\\?*\"<>| ")

    static func sanitizeFileName(_ name: String) -> String {
        // Empty components are dropped so a run of unsafe characters ("a<>b",
        // "a  b") collapses to a single separator instead of "a--b".
        return name
            .components(separatedBy: unsafeFileNameChars)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }

    /// Log paths written by older builds, newest scheme first. Used to migrate a
    /// script's existing log file when the naming scheme changes.
    static func legacyLogFilePaths(for script: Script) -> [String] {
        let suffix = "\(script.id.uuidString.prefix(8)).log"

        // Pre-collapse sanitizer: kept every empty component, so unsafe runs
        // produced repeated separators.
        let uncollapsed = script.name
            .components(separatedBy: unsafeFileNameChars)
            .joined(separator: "-")

        // Original scheme: only forward slashes were replaced.
        let slashOnly = script.name.replacingOccurrences(of: "/", with: "-")

        return [uncollapsed, slashOnly].map { "\(logDirectory)/\($0)-\(suffix)" }
    }

    static func legacyLogFilePath(for script: Script) -> String {
        let safeName = script.name.replacingOccurrences(of: "/", with: "-")
        return "\(logDirectory)/\(safeName)-\(script.id.uuidString.prefix(8)).log"
    }

    var hasRunningScripts: Bool {
        statuses.values.contains { $0 == .running }
    }

    var runningCount: Int {
        statuses.values.filter { $0 == .running }.count
    }

    private init() {
        loadScripts()
    }

    func loadScripts() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([Script].self, from: data) else {
            return
        }
        scripts = decoded
        for script in scripts {
            statuses[script.id] = .stopped
            let newPath = logFilePath(for: script)
            migrateLogIfNeeded(script: script, newPath: newPath)
            logs[script.id] = LogStore(logFilePath: newPath)
        }
    }

    private func migrateLogIfNeeded(script: Script, newPath: String) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: newPath) else { return }

        for oldPath in Self.legacyLogFilePaths(for: script) {
            guard oldPath != newPath, fm.fileExists(atPath: oldPath) else { continue }
            let dir = (newPath as NSString).deletingLastPathComponent
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? fm.moveItem(atPath: oldPath, toPath: newPath)
            return
        }
    }

    func saveScripts() {
        if let encoded = try? JSONEncoder().encode(scripts) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }

    func addScript(_ script: Script) {
        scripts.append(script)
        statuses[script.id] = .stopped
        logs[script.id] = LogStore(logFilePath: logFilePath(for: script))
        saveScripts()
    }

    /// Re-anchors a schedule that arrives from a copy or an import.
    ///
    /// Keeping the original anchor would make the scheduler read every slot
    /// since then as a missed run and fire the script the moment it appears.
    static func reanchoredSchedule(_ schedule: ScriptSchedule?, now: Date = Date()) -> ScriptSchedule? {
        guard var schedule, schedule.isEnabled else { return schedule }
        schedule.anchorDate = now
        return schedule
    }

    func duplicateScript(_ script: Script) -> Script {
        let duplicated = Script(
            name: "\(script.name) Copy",
            command: script.command,
            workingDirectory: script.workingDirectory,
            isAutoStart: script.isAutoStart,
            killCommand: script.killCommand,
            note: script.note,
            schedule: Self.reanchoredSchedule(script.schedule)
        )

        guard let sourceIndex = scripts.firstIndex(where: { $0.id == script.id }) else {
            addScript(duplicated)
            return duplicated
        }

        let insertIndex = scripts.index(after: sourceIndex)
        scripts.insert(duplicated, at: insertIndex)
        statuses[duplicated.id] = .stopped
        logs[duplicated.id] = LogStore(logFilePath: logFilePath(for: duplicated))
        saveScripts()
        return duplicated
    }

    func updateScript(_ script: Script) {
        if let index = scripts.firstIndex(where: { $0.id == script.id }) {
            let oldScript = scripts[index]
            let oldPath = logFilePath(for: oldScript)
            var updated = script
            updated.updatedAt = Date()
            scripts[index] = updated
            let newPath = logFilePath(for: updated)
            if oldPath != newPath {
                migrateLogIfNeeded(script: oldScript, newPath: newPath)
                logs[script.id] = LogStore(logFilePath: newPath)
            }
            saveScripts()
        }
    }

    func deleteScript(_ script: Script) {
        stopScript(script)
        handles.removeValue(forKey: script.id)
        scripts.removeAll { $0.id == script.id }
        statuses.removeValue(forKey: script.id)
        logs.removeValue(forKey: script.id)
        saveScripts()
    }

    func moveScript(id: UUID, by delta: Int) {
        guard let sourceIndex = scripts.firstIndex(where: { $0.id == id }) else {
            return
        }

        let destinationIndex = sourceIndex + delta
        guard scripts.indices.contains(destinationIndex) else {
            return
        }

        let script = scripts.remove(at: sourceIndex)
        scripts.insert(script, at: destinationIndex)
        saveScripts()
    }

    func startScript(_ script: Script) {
        if let existingHandle = handles[script.id] {
            if existingHandle.isRunning {
                return
            } else {
                handles.removeValue(forKey: script.id)
            }
        }

        let logStore = logStore(for: script)

        let workingDir = script.effectiveWorkingDirectory

        logStore.append("══════════════════════════════════════")
        logStore.append("Starting: \(script.command)")
        logStore.append("Working directory: \(workingDir)")

        guard FileManager.default.fileExists(atPath: workingDir) else {
            logStore.append("Error: Working directory does not exist", isError: true)
            statuses[script.id] = .crashed(exitCode: -1)
            return
        }

        let path = ShellExecutor.buildPath()
        logStore.append("HOME: \(ShellExecutor.realHomeDirectory)")
        logStore.append("PATH components: \(path.components(separatedBy: ":").count)")

        do {
            let scriptId = script.id
            let handleInstanceId = UUID()
            let handle = try executor.execute(
                command: script.command,
                workingDirectory: workingDir,
                environment: nil,
                instanceId: handleInstanceId,
                outputHandler: { output, isError in
                    logStore.append(output, isError: isError)
                },

                terminationHandler: { [weak self, weak logStore] exitCode in
                    guard let self = self,
                          self.scripts.contains(where: { $0.id == scriptId }),
                          let logStore = logStore else { return }
                    if let currentHandle = self.handles[scriptId],
                       currentHandle.instanceId == handleInstanceId {
                        self.handles.removeValue(forKey: scriptId)
                        self.handleProcessExit(scriptId: scriptId, exitCode: exitCode, logStore: logStore)
                    } else if self.statuses[scriptId] == .running {
                        self.handleProcessExit(scriptId: scriptId, exitCode: exitCode, logStore: logStore)
                    }
                }
            )

            handles[script.id] = handle
            statuses[script.id] = .running
            logStore.append("Process started (PID: \(handle.processIdentifier))")

        } catch {
            logStore.append("Failed to start: \(error.localizedDescription)", isError: true)
            statuses[script.id] = .crashed(exitCode: -1)
        }
    }

    func stopScript(_ script: Script, cancelPendingRestart: Bool = true) {
        if cancelPendingRestart {
            pendingRestartIds.remove(script.id)
        }

        guard let handle = handles[script.id], handle.isRunning else {
            handles.removeValue(forKey: script.id)
            statuses[script.id] = .stopped
            return
        }

        manuallyStoppedIds.insert(script.id)

        if let logStore = logs[script.id] {
            logStore.append("Stopping process (PID: \(handle.processIdentifier))...")
        }

        handle.terminate()
    }

    func restartScript(_ script: Script) {
        let scriptId = script.id
        pendingRestartIds.remove(scriptId)

        guard handles[script.id]?.isRunning == true else {
            startScript(script)
            return
        }

        pendingRestartIds.insert(scriptId)
        stopScript(script, cancelPendingRestart: false)
    }

    func forceKillScript(_ script: Script) {
        guard script.hasKillCommand else { return }
        pendingRestartIds.remove(script.id)

        let logStore = logStore(for: script)
        logStore.append("══════════════════════════════════════")
        logStore.append("Executing force kill command...")
        logStore.append("Command: \(script.killCommand)")

        if let handle = handles[script.id] {
            handle.forceTerminate()
        }

        let workingDir = script.effectiveWorkingDirectory

        do {
            let scriptId = script.id
            let killInstanceId = UUID()
            let killHandle = try executor.execute(
                command: script.killCommand,
                workingDirectory: workingDir,
                environment: nil,
                instanceId: killInstanceId,
                outputHandler: { output, isError in
                    logStore.append(output, isError: isError)
                },

                terminationHandler: { [weak self, weak logStore] exitCode in
                    guard let self = self, let logStore = logStore else { return }

                    if exitCode == 0 {
                        logStore.append("Force kill completed successfully")
                    } else {
                        logStore.append("Force kill exited with code \(exitCode)", isError: true)
                    }

                    if self.handles[scriptId]?.isRunning == true {
                        // A new main process started after the kill command began
                        // don't overwrite its .running status
                    } else {
                        self.statuses[scriptId] = .stopped
                    }

                    self.killHandles.removeValue(forKey: scriptId)
                }
            )

            killHandles[script.id] = killHandle
            logStore.append("Force kill command started")

        } catch {
            logStore.append("Failed to execute kill command: \(error.localizedDescription)", isError: true)
            if self.handles[script.id]?.isRunning != true {
                self.statuses[script.id] = .stopped
            }
        }
    }

    /// Entry point for `SchedulerService`. Lives here because status, handles
    /// and log stores are all owned by the manager.
    @discardableResult
    func runScheduled(_ script: Script, policy: ScheduleOverlapPolicy) -> ScheduledRunOutcome {
        let logStore = logStore(for: script)
        let isRunning = statuses[script.id] == .running || handles[script.id]?.isRunning == true

        if isRunning {
            switch policy {
            case .skip:
                logStore.append("⏰ Scheduled run skipped — script is already running")
                return .skipped
            case .restart:
                logStore.append("⏰ Scheduled run — restarting script")
                restartScript(script)
                return .restarted
            }
        }

        logStore.append("⏰ Scheduled run triggered")
        startScript(script)
        return .started
    }

    func startAllScripts() {
        for script in scripts {
            if statuses[script.id] != .running {
                startScript(script)
            }
        }
    }

    func stopAllScripts() {
        for script in scripts {
            stopScript(script)
        }
    }

    private func handleProcessExit(scriptId: UUID, exitCode: Int32, logStore: LogStore) {
        if manuallyStoppedIds.remove(scriptId) != nil {
            statuses[scriptId] = .stopped
            logStore.append("Process stopped by user")
            return
        }

        if exitCode == 0 {
            statuses[scriptId] = .stopped
            logStore.append("Process exited normally")
        } else {
            statuses[scriptId] = .crashed(exitCode: exitCode)
            logStore.append("Process exited with code \(exitCode)", isError: true)
            if let script = scripts.first(where: { $0.id == scriptId }) {
                sendCrashNotification(script: script, exitCode: exitCode)
            }
        }

        if pendingRestartIds.remove(scriptId) != nil,
           let script = scripts.first(where: { $0.id == scriptId }) {
            startScript(script)
        }
    }

    func terminateAllScriptsForAppExit() {
        let group = DispatchGroup()

        for script in scripts {
            guard statuses[script.id] == .running else { continue }

            if script.hasKillCommand {
                group.enter()
                let workingDir = script.effectiveWorkingDirectory
                let scriptId = script.id
                let killCmd = script.killCommand
                let scriptName = script.name
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    defer { group.leave() }

                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/bin/zsh")

                    let wrappedKillCommand = """
                    [ -f ~/.zshenv ] && source ~/.zshenv 2>/dev/null
                    [ -f ~/.zprofile ] && source ~/.zprofile 2>/dev/null
                    [ -f ~/.zshrc ] && source ~/.zshrc 2>/dev/null
                    \(killCmd)
                    """

                    process.arguments = ["-c", wrappedKillCommand]
                    process.currentDirectoryURL = URL(fileURLWithPath: workingDir)
                    process.environment = ShellExecutor.buildEnvironment()
                    do {
                        try process.run()
                        let timedOut = !Self.waitForProcess(process, timeout: 5)
                        if timedOut {
                            process.terminate()
                            process.waitUntilExit()
                        }

                        guard let self = self else { return }
                        if let handle = self.handles[scriptId] {
                            handle.forceTerminate()
                        }
                    } catch {
                        print("Failed to run kill command for script \(scriptName) on exit: \(error)")
                        guard let self = self else { return }
                        if let handle = self.handles[scriptId] {
                            handle.forceTerminate()
                        }
                    }
                }
            } else {
                if let handle = handles[script.id] {
                    handle.forceTerminate()
                }
            }
        }

        _ = group.wait(timeout: .now() + .seconds(10))
    }

    private static func waitForProcess(_ process: Process, timeout: TimeInterval) -> Bool {
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            process.waitUntilExit()
            group.leave()
        }
        return group.wait(timeout: .now() + .seconds(Int(timeout))) == .success
    }

    func startAutoStartScripts() {
        for script in scripts where script.isAutoStart {
            startScript(script)
        }
    }

    func clearLog(for script: Script) {
        logs[script.id]?.clear()
    }

    func exportConfiguration() -> Data? {
        try? JSONEncoder().encode(scripts)
    }

    func importConfiguration(from data: Data) throws {
        let imported = try JSONDecoder().decode([Script].self, from: data)

        for script in imported {
            if !scripts.contains(where: { $0.id == script.id }) {
                var script = script
                script.schedule = Self.reanchoredSchedule(script.schedule)
                addScript(script)
            }
        }
    }

    private func logStore(for script: Script) -> LogStore {
        if let existing = logs[script.id] { return existing }
        let store = LogStore(logFilePath: logFilePath(for: script))
        logs[script.id] = store
        return store
    }

    private func sendCrashNotification(script: Script, exitCode: Int32) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "Script Crashed"
            content.body = "\(script.name) exited with code \(exitCode)"
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )

            center.add(request) { error in
                guard let error else { return }
                print("Failed to schedule crash notification: \(error.localizedDescription)")
            }
        }
    }
}
