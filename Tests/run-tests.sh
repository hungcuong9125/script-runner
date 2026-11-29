#!/bin/bash
# Runs the unit test suite without Xcode.
#
#   ./Tests/run-tests.sh
#
# Only the non-UI sources are compiled: the suite covers models, services and
# calendar math, none of which need AppKit or a running NSApplication.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

SOURCES=(
  "$ROOT/ScriptRunner/Models/Script.swift"
  "$ROOT/ScriptRunner/Models/ScriptSchedule.swift"
  "$ROOT/ScriptRunner/Models/LogEntry.swift"
  "$ROOT/ScriptRunner/Models/AppAppearance.swift"
  "$ROOT/ScriptRunner/Services/ShellExecutor.swift"
  "$ROOT/ScriptRunner/Services/ScheduleCalculator.swift"
  "$ROOT/ScriptRunner/ViewModels/ScriptManager.swift"
  "$ROOT/ScriptRunner/Extensions/DateFormatter+ScriptRunner.swift"
)

TESTS=(
  "$ROOT/Tests/main.swift"
  "$ROOT/Tests/TestSupport.swift"
  "$ROOT/Tests/ScriptTests.swift"
  "$ROOT/Tests/LogStoreTests.swift"
  "$ROOT/Tests/ScheduleTests.swift"
  "$ROOT/Tests/AppearanceTests.swift"
  "$ROOT/Tests/LifecycleTests.swift"
)

echo "Compiling test binary…"
swiftc -o "$BUILD_DIR/ScriptRunnerTests" \
  -target "$(uname -m)-apple-macos14.0" \
  "${TESTS[@]}" "${SOURCES[@]}"

"$BUILD_DIR/ScriptRunnerTests"
