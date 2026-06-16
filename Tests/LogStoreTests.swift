import Foundation

// MARK: - Test Runner

private var passed = 0
private var failed = 0

private func assert(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failed += 1
        print("  FAIL: \(message) (\(file):\(line))")
    }
}

private func assertEqual<T: Equatable>(_ a: T, _ b: T, _ message: String, file: String = #file, line: Int = #line) {
    if a == b {
        passed += 1
    } else {
        failed += 1
        print("  FAIL: \(message) — expected \(b), got \(a) (\(file):\(line))")
    }
}

// MARK: - LogStore Tests

func testLogStoreBasicAppend() {
    print("  testLogStoreBasicAppend")
    let path = NSTemporaryDirectory() + "test-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: path) }

    let store = LogStore(logFilePath: path)
    store.append("hello world")

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        assertEqual(store.count, 1, "entries count should be 1")
        assertEqual(store.entries.first?.message, "hello world", "message should match")
        exp.fulfill()
    }
    wait(for: exp, timeout: 2)
}

func testLogStoreFileCreation() {
    print("  testLogStoreFileCreation")
    let path = NSTemporaryDirectory() + "test-file-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: path) }

    let store = LogStore(logFilePath: path)
    store.append("test line")

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        assert(FileManager.default.fileExists(atPath: path), "log file should be created on disk")
        let content = try? String(contentsOfFile: path)
        assert(content?.contains("test line") == true, "file should contain the log line")
        exp.fulfill()
    }
    wait(for: exp, timeout: 2)
}

func testLogStoreSingleTimestamp() {
    print("  testLogStoreSingleTimestamp")
    let path = NSTemporaryDirectory() + "test-ts-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: path) }

    let store = LogStore(logFilePath: path)
    store.append("Starting: mycommand")

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        let content = try? String(contentsOfFile: path)
        guard let line = content?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            assert(false, "file should have content")
            exp.fulfill()
            return
        }
        // Should have exactly one timestamp prefix: [HH:mm:ss] message
        assert(line.hasPrefix("["), "line should start with timestamp bracket")
        let bracketEnd = line.firstIndex(of: "]")!
        let afterBracket = line[line.index(after: bracketEnd)...]
        assert(!afterBracket.hasPrefix("["), "should NOT have double timestamp")
        assert(afterBracket.contains("Starting: mycommand"), "should contain the message")
        exp.fulfill()
    }
    wait(for: exp, timeout: 2)
}

func testLogStoreMultiLineAppend() {
    print("  testLogStoreMultiLineAppend")
    let path = NSTemporaryDirectory() + "test-multi-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: path) }

    let store = LogStore(logFilePath: path)
    store.append("line1\nline2\nline3")

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        assertEqual(store.count, 3, "should have 3 entries for 3 lines")
        let content = try? String(contentsOfFile: path)
        let lines = content?.components(separatedBy: "\n").filter { !$0.isEmpty } ?? []
        assertEqual(lines.count, 3, "file should have 3 log lines")
        exp.fulfill()
    }
    wait(for: exp, timeout: 2)
}

func testLogStoreFileRecreation() {
    print("  testLogStoreFileRecreation")
    let path = NSTemporaryDirectory() + "test-recreate-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: path) }

    let store = LogStore(logFilePath: path)
    store.append("before delete")

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        // Delete the file externally
        try? FileManager.default.removeItem(atPath: path)
        assert(!FileManager.default.fileExists(atPath: path), "file should be deleted")

        store.append("after delete")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            assert(FileManager.default.fileExists(atPath: path), "file should be recreated")
            let content = try? String(contentsOfFile: path)
            assert(content?.contains("after delete") == true, "new content should be written")
            exp.fulfill()
        }
    }
    wait(for: exp, timeout: 3)
}

func testLogStoreClearWithStaleHandle() {
    print("  testLogStoreClearWithStaleHandle")
    let path = NSTemporaryDirectory() + "test-clear-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: path) }

    let store = LogStore(logFilePath: path)
    store.append("some data")

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        // Delete file to make handle stale
        try? FileManager.default.removeItem(atPath: path)
        store.clear()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            assert(store.count == 0, "in-memory entries should be cleared")
            exp.fulfill()
        }
    }
    wait(for: exp, timeout: 3)
}

func testLogStoreMaxEntries() {
    print("  testLogStoreMaxEntries")
    let store = LogStore(logFilePath: nil)
    for i in 0..<1050 {
        store.append("line \(i)")
    }

    let exp = expectation()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        assert(store.count <= 1000, "entries should not exceed maxEntries (1000), got \(store.count)")
        assert(store.entries.last?.message == "line 1049", "last entry should be the most recent")
        exp.fulfill()
    }
    wait(for: exp, timeout: 3)
}

// MARK: - ScriptManager Tests

func testSanitizeFileName() {
    print("  testSanitizeFileName")
    assertEqual(ScriptManager.sanitizeFileName("hello"), "hello", "simple name unchanged")
    assertEqual(ScriptManager.sanitizeFileName("my script"), "my-script", "spaces replaced")
    assertEqual(ScriptManager.sanitizeFileName("test/cmd"), "test-cmd", "slash replaced")
    assertEqual(ScriptManager.sanitizeFileName("a:b?c*d"), "a-b-c-d", "multiple unsafe chars replaced")
    assertEqual(ScriptManager.sanitizeFileName("test<>file"), "test-file", "angle brackets replaced")
    assertEqual(ScriptManager.sanitizeFileName("normal-name"), "normal-name", "hyphens preserved")
    assertEqual(ScriptManager.sanitizeFileName(""), "", "empty string unchanged")
    assertEqual(ScriptManager.sanitizeFileName("backup_2024"), "backup_2024", "digits preserved")
    assertEqual(ScriptManager.sanitizeFileName("v2.0-prod"), "v2.0-prod", "digit 0 preserved")
}

func testLegacyLogFilePath() {
    print("  testLegacyLogFilePath")
    let script = Script(name: "My Test Script", command: "echo hi")
    let legacy = ScriptManager.legacyLogFilePath(for: script)
    assert(legacy.contains("My Test Script"), "legacy path should contain original name with spaces")
    assert(!legacy.contains("My-Test-Script"), "legacy path should NOT have dashes for spaces")
}

func testLogFilePathDiffersFromLegacy() {
    print("  testLogFilePathDiffersFromLegacy")
    let script = Script(name: "My Test Script", command: "echo hi")
    let current = ScriptManager.shared.logFilePath(for: script)
    let legacy = ScriptManager.legacyLogFilePath(for: script)
    assert(current != legacy, "current path should differ from legacy for names with spaces")
    assert(current.contains("My-Test-Script"), "current path should have dashes")
}

// MARK: - LogEntry Tests

func testLogEntryProperties() {
    print("  testLogEntryProperties")
    let entry = LogEntry(message: "test", isError: true)
    assert(entry.isError == true, "isError should be true")
    assert(entry.message == "test", "message should be 'test'")
    assert(!entry.formattedTimestamp.isEmpty, "formattedTimestamp should not be empty")
    assert(entry.formattedTimestamp.contains(":"), "timestamp should contain colon separator")
}

func testLogEntryEquality() {
    print("  testLogEntryEquality")
    let entry1 = LogEntry(message: "test")
    let entry2 = LogEntry(message: "test")
    assert(entry1 != entry2, "different entries should not be equal (different UUIDs)")
}

// MARK: - ShellExecutor Tests

func testRealHomeDirectory() {
    print("  testRealHomeDirectory")
    let home = ShellExecutor.realHomeDirectory
    assert(!home.isEmpty, "home directory should not be empty")
    assert(home.hasPrefix("/Users/") || home.hasPrefix("/var/") || home.hasPrefix("/private/"),
           "home should be a valid path, got: \(home)")
}

func testBuildPath() {
    print("  testBuildPath")
    let path = ShellExecutor.buildPath()
    assert(!path.isEmpty, "PATH should not be empty")
    assert(path.contains("/usr/bin") || path.contains("/usr/local/bin"),
           "PATH should contain standard system paths")
}

// MARK: - Test Helpers

private class Expectation {
    var isFulfilled = false
    let description: String

    init(description: String) {
        self.description = description
    }

    func fulfill() {
        isFulfilled = true
    }
}

private func expectation(description: String = "") -> Expectation {
    return Expectation(description: description)
}

private func wait(for exp: Expectation, timeout: TimeInterval) {
    let deadline = Date().addingTimeInterval(timeout)
    while !exp.isFulfilled && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    if !exp.isFulfilled {
        failed += 1
        print("  FAIL: Timeout waiting for expectation: \(exp.description)")
    }
}

// MARK: - Run All Tests

func runAllTests() {
    print("\n=== ScriptRunner Unit Tests ===\n")

    print("[LogStore Tests]")
    testLogStoreBasicAppend()
    testLogStoreFileCreation()
    testLogStoreSingleTimestamp()
    testLogStoreMultiLineAppend()
    testLogStoreFileRecreation()
    testLogStoreClearWithStaleHandle()
    testLogStoreMaxEntries()

    print("\n[ScriptManager Tests]")
    testSanitizeFileName()
    testLegacyLogFilePath()
    testLogFilePathDiffersFromLegacy()

    print("\n[LogEntry Tests]")
    testLogEntryProperties()
    testLogEntryEquality()

    print("\n[ShellExecutor Tests]")
    testRealHomeDirectory()
    testBuildPath()

    print("\n=== Results: \(passed) passed, \(failed) failed ===\n")
    if failed > 0 {
        exit(1)
    }
}

// Entry point
runAllTests()
