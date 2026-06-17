import Foundation
import Combine
import UserNotifications

class ScriptManager: ObservableObject {
    static let shared = ScriptManager()

    @Published private(set) var scripts: [Script] = []
    @Published private(set) var statuses: [UUID: ScriptStatus] = [:]
    @Published private(set) var logs: [UUID: LogStore] = [:]

    private var handles: [UUID: ExecutorHandle] = [:]
    private let executor: CommandExecutor = ShellExecutor()
    private let storageKey = "ScriptRunner.scripts"
    private var pendingRestartIds: Set<UUID> = []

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
        return name.components(separatedBy: unsafeFileNameChars).joined(separator: "-")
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
        let oldPath = Self.legacyLogFilePath(for: script)
        guard oldPath != newPath else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: oldPath), !fm.fileExists(atPath: newPath) else { return }
        let dir = (newPath as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? fm.moveItem(atPath: oldPath, toPath: newPath)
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

    func duplicateScript(_ script: Script) -> Script {
        let duplicated = Script(
            name: "\(script.name) Copy",
            command: script.command,
            workingDirectory: script.workingDirectory,
            isAutoStart: script.isAutoStart,
            killCommand: script.killCommand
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

                        if exitCode == 0 {
                            self.statuses[scriptId] = .stopped
                            logStore.append("Process exited normally")
                        } else {
                            self.statuses[scriptId] = .crashed(exitCode: exitCode)
                            logStore.append("Process exited with code \(exitCode)", isError: true)
                            if let script = self.scripts.first(where: { $0.id == scriptId }) {
                                self.sendCrashNotification(script: script, exitCode: exitCode)
                            }
                        }

                        if self.pendingRestartIds.remove(scriptId) != nil,
                           let script = self.scripts.first(where: { $0.id == scriptId }) {
                            self.startScript(script)
                        }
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

        stopScript(script, cancelPendingRestart: false)
        pendingRestartIds.insert(scriptId)
    }

    func forceKillScript(_ script: Script) {
        guard script.hasKillCommand else { return }

        let logStore = logStore(for: script)

        logStore.append("══════════════════════════════════════")
        logStore.append("Executing force kill command...")
        logStore.append("Command: \(script.killCommand)")

        if let handle = handles[script.id] {
            handle.forceTerminate()
            handles.removeValue(forKey: script.id)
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

                    // Guard: if a new main process started after the kill-command began,
                    // don't overwrite its .running status.
                    let hasNewMainProcess = self.handles[scriptId]?.isRunning == true
                    if !hasNewMainProcess {
                        self.statuses[scriptId] = .stopped
                    }
                }
            )

            // Keep kill handle alive until it terminates (don't discard)
            _ = killHandle

            logStore.append("Force kill command started")

        } catch {
            logStore.append("Failed to execute kill command: \(error.localizedDescription)", isError: true)
            statuses[script.id] = .stopped
        }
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

    func terminateAllScriptsForAppExit() {
        for script in scripts {
            guard statuses[script.id] == .running else { continue }
            
            if script.hasKillCommand {
                let workingDir = script.effectiveWorkingDirectory
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", script.killCommand]
                process.currentDirectoryURL = URL(fileURLWithPath: workingDir)
                process.environment = ShellExecutor.buildEnvironment()
                do {
                    try process.run()
                    process.waitUntilExit()
                } catch {
                    print("Failed to run kill command for script \(script.name) on exit: \(error)")
                }
            }
            
            if let handle = handles[script.id] {
                handle.forceTerminate()
            }
        }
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
