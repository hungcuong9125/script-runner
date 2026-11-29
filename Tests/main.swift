import Foundation

// swiftc only allows top-level code in a file named main.swift, so the entry
// point lives here and each suite is a plain function in its own file.

print("\n=== ScriptRunner Unit Tests ===\n")

runScriptTests()

runLogStoreTests()

print("")
runScheduleTests()

print("")
runAppearanceTests()

print("")
runLifecycleTests()

print("\n=== Results: \(passed) passed, \(failed) failed ===\n")

if failed > 0 {
    exit(1)
}
