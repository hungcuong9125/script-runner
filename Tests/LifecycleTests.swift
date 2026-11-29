import Foundation

// Integration tests: drive real processes through ScriptManager and assert on
// statuses and log output. Each test cleans up its script and log file.

/// Pumps the main run loop until the predicate holds or the deadline passes.
/// ScriptManager reports process events on the main queue, so the test must
/// yield to it while waiting.
func waitUntil(timeout: TimeInterval, _ predicate: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if predicate() { return true }
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
    return predicate()
}

func pumpMainRunLoop(_ seconds: TimeInterval) {
    _ = waitUntil(timeout: seconds) { false }
}

private func cleanupScript(_ manager: ScriptManager, _ script: Script) {
    manager.stopScript(script)
    _ = waitUntil(timeout: 5) { manager.statuses[script.id] != .running }
    manager.deleteScript(script)
    try? FileManager.default.removeItem(atPath: manager.logFilePath(for: script))
}

private func logMessages(_ manager: ScriptManager, _ script: Script) -> [String] {
    manager.logs[script.id]?.entries.map(\.message) ?? []
}

func testRestartActuallyRestarts() {
    print("  testRestartActuallyRestarts")
    let manager = ScriptManager.shared
    let script = Script(name: "lc-restart-\(UUID().uuidString.prefix(6))", command: "sleep 30")
    manager.addScript(script)
    defer { cleanupScript(manager, script) }

    manager.startScript(script)
    assert(waitUntil(timeout: 5) { manager.statuses[script.id] == .running },
           "script should be running after start")

    // The stop→start transition runs atomically in one main-queue pass, so the
    // intermediate status is unobservable. Assert on its evidence instead: the
    // old process's exit line and a second "Process started".
    manager.restartScript(script)
    assert(waitUntil(timeout: 8) {
        let messages = logMessages(manager, script)
        return messages.contains { $0.contains("stopped for restart") }
            && messages.filter { $0.hasPrefix("Process started") }.count == 2
    }, "restart must stop the old process and start a new one")
    assert(manager.statuses[script.id] == .running,
           "script must be running again after a restart")
}

func testStopIsGracefulAndFast() {
    print("  testStopIsGracefulAndFast")
    let manager = ScriptManager.shared
    // Assembled at runtime so the marker never appears literally in the command —
    // the "Starting:" log line echoes the command and would fake a match.
    let markerSuffix = UUID().uuidString.prefix(6)
    let marker = "GOT-TERM-\(markerSuffix)"
    // The script's own trap proves SIGTERM reached the process tree, not just the shell.
    let command = """
    M="GOT-TERM"
    trap 'echo "$M"-\(markerSuffix); exit 0' TERM INT HUP
    sleep 30
    """
    let script = Script(name: "lc-grace-\(UUID().uuidString.prefix(6))", command: command)
    manager.addScript(script)
    defer { cleanupScript(manager, script) }

    manager.startScript(script)
    assert(waitUntil(timeout: 5) { manager.statuses[script.id] == .running },
           "script should be running after start")

    // Let the shell settle into the foreground sleep; otherwise SIGTERM can land
    // while it is still sourcing rc files, where traps fire immediately.
    pumpMainRunLoop(2)

    let stopStart = Date()
    manager.stopScript(script)
    assert(waitUntil(timeout: 6) { manager.statuses[script.id] == .stopped },
           "stop should finish")
    let elapsed = Date().timeIntervalSince(stopStart)

    assert(waitUntil(timeout: 4) { logMessages(manager, script).contains { $0.contains(marker) } },
           "the script's TERM trap must run on stop — graceful shutdown reaches the process tree")
    assert(elapsed < 2.5,
           "a graceful stop should finish well under the 3s SIGKILL escalation (took \(String(format: "%.2f", elapsed))s)")
}

func testForceKillIsNotReportedAsCrash() {
    print("  testForceKillIsNotReportedAsCrash")
    let manager = ScriptManager.shared
    let script = Script(
        name: "lc-fk-\(UUID().uuidString.prefix(6))",
        command: "sleep 30",
        killCommand: "true"
    )
    manager.addScript(script)
    defer { cleanupScript(manager, script) }

    manager.startScript(script)
    assert(waitUntil(timeout: 5) { manager.statuses[script.id] == .running },
           "script should be running after start")

    manager.forceKillScript(script)
    assert(waitUntil(timeout: 6) { manager.statuses[script.id] == .stopped },
           "force kill should end in stopped")

    pumpMainRunLoop(1)
    let messages = logMessages(manager, script)
    assert(!messages.contains { $0.contains("Process exited with code") },
           "a deliberate force kill must not be logged as a crash")
    assert(messages.contains { $0.contains("Force kill completed successfully") },
           "the kill command should report success")
}

func testRenameMigratesLogFile() {
    print("  testRenameMigratesLogFile")
    let manager = ScriptManager.shared
    // Double slash + double space exercise the collapsing sanitizer, where the
    // legacy-path migration cannot find the current log file.
    let script = Script(name: "probe //  x\(UUID().uuidString.prefix(4))", command: "true")
    manager.addScript(script)

    let oldPath = manager.logFilePath(for: script)
    if let handle = FileHandle(forWritingAtPath: oldPath) {
        handle.seekToEndOfFile()
        handle.write("sentinel\n".data(using: .utf8)!)
        handle.closeFile()
    }

    var renamed = script
    renamed.name = "probe y"
    manager.updateScript(renamed)
    let newPath = manager.logFilePath(for: renamed)

    defer {
        manager.deleteScript(renamed)
        try? FileManager.default.removeItem(atPath: oldPath)
        try? FileManager.default.removeItem(atPath: newPath)
    }

    assert(!FileManager.default.fileExists(atPath: oldPath), "the old log path should be moved away")
    assert(FileManager.default.fileExists(atPath: newPath), "the log must migrate to the renamed script's path")
    let content = try? String(contentsOfFile: newPath)
    assert(content?.contains("sentinel") == true, "the migrated log must keep its content")
}

func runLifecycleTests() {
    print("--- Lifecycle tests ---")
    testRestartActuallyRestarts()
    testStopIsGracefulAndFast()
    testRenameMigratesLogFile()
    // Last: on broken code this one crashes the runner via the crash-notification path.
    testForceKillIsNotReportedAsCrash()
}
