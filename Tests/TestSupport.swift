import Foundation

// Shared assertion harness. Deliberately not `private` so every test file in
// this directory reports into the same counters.

var passed = 0
var failed = 0

func assert(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failed += 1
        print("  FAIL: \(message) (\(file):\(line))")
    }
}

func assertEqual<T: Equatable>(_ a: T, _ b: T, _ message: String, file: String = #file, line: Int = #line) {
    if a == b {
        passed += 1
    } else {
        failed += 1
        print("  FAIL: \(message) — expected \(b), got \(a) (\(file):\(line))")
    }
}

func assertNil<T>(_ value: T?, _ message: String, file: String = #file, line: Int = #line) {
    if value == nil {
        passed += 1
    } else {
        failed += 1
        print("  FAIL: \(message) — expected nil, got \(value!) (\(file):\(line))")
    }
}

func assertNotNil<T>(_ value: T?, _ message: String, file: String = #file, line: Int = #line) {
    if value != nil {
        passed += 1
    } else {
        failed += 1
        print("  FAIL: \(message) — expected non-nil (\(file):\(line))")
    }
}

// MARK: - Async helpers

class Expectation {
    var isFulfilled = false
    let description: String

    init(description: String) {
        self.description = description
    }

    func fulfill() {
        isFulfilled = true
    }
}

func expectation(description: String = "") -> Expectation {
    return Expectation(description: description)
}

func wait(for exp: Expectation, timeout: TimeInterval) {
    let deadline = Date().addingTimeInterval(timeout)
    while !exp.isFulfilled && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    if !exp.isFulfilled {
        failed += 1
        print("  FAIL: Timeout waiting for expectation: \(exp.description)")
    }
}
