# ScriptRunner

A macOS Menu Bar application to manage and run scripts in the background.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Swift 5](https://img.shields.io/badge/Swift-5-orange)
![SwiftUI](https://img.shields.io/badge/SwiftUI-blue)
![Version](https://img.shields.io/badge/version-0.8.0-green)
[![Build](https://github.com/hungcuong9125/ScriptRunner/actions/workflows/build.yml/badge.svg)](https://github.com/hungcuong9125/ScriptRunner/actions/workflows/build.yml)

![ScriptRunner Screenshot](docs/images/screenshot.png)

## Features

- 🖥️ **Menu Bar App** - Lives in your menu bar, always accessible
- ▶️ **Run Scripts** - Execute shell commands in the background
- 📊 **Status Indicators** - See running/stopped/crashed status at a glance
- 📜 **Real-time Logs** - View stdout/stderr with search, auto-scroll, and copy
- ⚡ **Auto-start** - Automatically run selected scripts when app launches
- ⏰ **Scheduling** - Run scripts every N minutes/hours/days, on chosen weekdays, or on a day of the month
- 🔔 **Notifications** - Get notified when scripts crash or when a scheduled run starts
- 💾 **Export/Import** - Backup and share your script configurations
- 📋 **Duplicate Scripts** - Quick duplicate with one click
- 🗑️ **Force Kill** - Custom kill commands for stubborn processes

## Installation

### Download

Download the latest build from [Releases](https://github.com/hungcuong9125/ScriptRunner/releases).

### macOS Users

The app is not signed with an Apple Developer certificate yet. If macOS blocks the app:

```bash
xattr -cr /Applications/ScriptRunner.app
```

### Build from Source

1. Open `ScriptRunner.xcodeproj` in Xcode 15+
2. Select your development team in Signing & Capabilities
3. Build and run (Cmd+R)
4. Optionally, archive and export for distribution

### Requirements

- macOS 14.0 (Sonoma) or later
- Xcode 15+ for building

## Usage

### Adding a Script

1. Click the terminal icon in the menu bar
2. Click "+ Add Script" button
3. Fill in:
   - **Name**: A friendly name for your script
   - **Command**: The shell command to execute (e.g., `npm run dev`)
   - **Working Directory**: Where to run the command (optional, defaults to Home)
   - **Auto-start**: Enable to run automatically on app launch
   - **Schedule**: Optional recurring run — see below
   - **Kill Command**: Optional custom command to force stop the script
   - **Note**: Optional free-form notes about the script (shown in the detail pane;
     a small note icon on list rows shows the note as a tooltip)

### Scheduling a Script

Turn on **Run on a schedule** in the Add or Edit form, then pick a frequency:

| Frequency | Options |
|-----------|---------|
| Minutes | Every N minutes (1–1440) |
| Hourly | Every N hours (1–24), at a chosen minute |
| Daily | Every N days (1–365), at a chosen time |
| Weekly | On any combination of weekdays, at a chosen time |
| Monthly | On a day of the month or the last day, at a chosen time |

Example — clear a cache every Monday at midnight:

```
Name: Clean Cache
Command: rm -rf ~/Library/Caches/MyApp
Schedule: Run on a schedule → Weekly → Mon → 00:00
```

Two options control the edge cases:

- **If already running** — `Skip this run` (default, safe for long-lived servers) or
  `Restart the script` (for periodic restarts).
- **Run missed schedule at launch** — if the app was closed or the Mac asleep over a
  fire time, the script runs once at the next launch. A long outage still produces a
  single catch-up run, never a backlog.

Scripts with a schedule show a clock badge in the script list and in the menu bar
popup; hover it to see the next run time.

**Schedules only fire while ScriptRunner is running.** There is no launchd agent, so
quitting the app pauses every schedule until it is reopened. Days without the
selected day of month (e.g. day 31 in April) are skipped, and daylight-saving
changes keep the configured wall-clock time.

The scheduler can be paused globally in **Settings → Scheduler**.

### Managing Scripts

- **Start/Stop**: Click the play/stop buttons on each script
- **Restart**: Available for running scripts
- **View Log**: Click the document icon to see output
- **Edit**: Click "Edit" button to modify script settings
- **Duplicate**: Create a copy of an existing script
- **Delete**: Remove scripts you no longer need
- **Reorder**: Move scripts up/down in the list

### Keyboard Shortcuts

| Shortcut | Action |
|----------|--------|
| Cmd+N | Add new script |
| Cmd+Shift+R | Start all scripts |
| Cmd+. | Stop all scripts |
| Cmd+Q | Quit application |

## Example Scripts

### MCP Servers

```
Name: GKG Server
Command: gkg server start
Working Directory: (leave empty)
Auto-start: Yes
```

```
Name: Mail Agent MCP
Command: scripts/run_server_with_token.sh
Working Directory: /Users/yourname/Developer/TOOLS/mcp_agent_mail
Auto-start: Yes
```

### Development Servers

```
Name: Frontend Dev
Command: npm run dev
Working Directory: /path/to/your/frontend
```

```
Name: Backend API
Command: python manage.py runserver
Working Directory: /path/to/your/backend
```

## Configuration

Scripts are stored in UserDefaults and persist between sessions.

### Export/Import

1. Open Settings (right-click menu bar icon > Settings)
2. Go to "Data" tab
3. Use Export to save to JSON file
4. Use Import to restore from JSON file

## Architecture

```
ScriptRunner/
├── ScriptRunnerApp.swift          # App entry point
├── AppDelegate.swift              # Lifecycle & notifications
├── Models/
│   ├── Script.swift               # Script data model
│   ├── ScriptSchedule.swift       # Schedule config, runtime state & outcomes
│   └── LogEntry.swift             # Log entry model & LogStore
├── ViewModels/
│   └── ScriptManager.swift        # Core business logic
├── Services/
│   ├── ShellExecutor.swift        # Shell command execution
│   ├── ScheduleCalculator.swift   # Pure calendar math for next/missed runs
│   ├── SchedulerService.swift     # Single-timer scheduler, catch-up, wake handling
│   └── WindowManager.swift        # Window management
├── Extensions/
│   ├── Cursor.swift               # Custom cursor modifiers
│   └── DateFormatter+ScriptRunner.swift  # Shared date formatter
└── Views/
    ├── MainWindowView.swift       # Main window with all tabs
    ├── ScheduleEditorView.swift   # Shared schedule editor & summary
    └── MenuBarView.swift          # Menu bar popover UI
```

## Running Tests

```bash
./Tests/run-tests.sh
```

Compiles the non-UI sources together with `Tests/*.swift` using `swiftc` and runs the
suite. No Xcode project or test target required.

## Recent Changes (v0.8.0)

### Added

- **Per-script notes** — a free-form Note field on every script, editable in the
  add and edit forms and displayed in the detail pane. Notes survive duplicate,
  export and import, and a small note icon on list rows shows the note as a tooltip.
- Double-clicking the scripts divider resets the detail pane to its default width.

### Fixed

- Dragging the scripts divider was janky. Every drag event wrote the pane width to
  `UserDefaults` (a cfprefsd round trip plus an invalidation of every observer of the
  key) and re-rendered the whole tab — the list rows and the detail pane can never
  compare equal because of their closure properties, so SwiftUI re-diffed everything
  on every mouse event. The drag now keeps its live width in transient state and
  commits once on drop, and both panes are `Equatable` views so a drag only re-runs
  the cheap frame layout, never the pane bodies. Data updates through the script
  manager bypass that equality check, so nothing goes stale.
- Script names in the menu bar popup were always accent blue and read like links;
  they now use the primary text color (black in light mode, white in dark mode).

### Fixed

- Divider drag jittered horizontally. The `DragGesture` measured in its own local
  space while the divider moved under the pointer, so every event's translation
  picked up the divider's own displacement and the width chased a moving frame.
  The drag is now measured in a stable named coordinate space on the container,
  and the pinned pane width is rounded to whole points so the 1pt divider line
  doesn't shimmer across sub-pixel boundaries.

### Changed

- The scrollbars beside the scripts divider are now slim and faint (3pt translucent
  knob, no track, fixed 6pt reserved width) instead of the wide dark system knob.
  Reserving the width unconditionally also stops the content from jumping sideways
  when wrapping changes made the system scrollbar appear and disappear mid-drag.
  Applies to the scripts list and the detail pane.
- The scripts list is a `ScrollView` + `LazyVStack` instead of `List`: NSTableView's
  relayout on every width change was a large part of the divider-drag stutter.
  Rows keep the inset-list look (manual selection background and separators);
  swipe-to-delete is replaced by a right-click Delete on each row.
- The Note field is a textarea-style box (starts ~4 lines tall) in both the add
  and edit forms.
- The main window title follows the app's display name, so renamed copies (test
  builds run side by side with the installed app) are distinguishable.
- Verbose source comments condensed; no behavior change.
- App version bumped to 0.8.0 (build 12).

## Recent Changes (v0.7.0)

### Added

- **Script scheduling** — scripts can now run on a recurring schedule: every N minutes,
  every N hours at a chosen minute, every N days at a chosen time, on selected weekdays,
  or on a day of the month (including "last day of month").
- Per-script overlap policy for when a scheduled run lands on an already-running script:
  skip the run (default) or restart the script.
- Per-script catch-up: a fire time missed while the app was closed or the Mac was asleep
  runs once at launch. A long outage produces a single run, never a backlog.
- Clock badge in the script list and the menu bar popup for scheduled scripts, with the
  next run time in the tooltip; schedule summary, next run and last run in the detail pane.
- `Settings → Scheduler` with a global on/off switch, an optional notification when a
  scheduled run starts, the next scheduled run across all scripts, and a scheduled-script count.
- `Tests/run-tests.sh` plus 90 new assertions covering calendar math (weekday selection,
  DST transitions, months without day 31, leap days, anchored intervals), missed-run
  detection, schedule normalization and backward-compatible persistence.

### Fixed

- Log files deleted from Finder were never recreated — `LogStore` only reopened when its
  file handle was nil, but an externally deleted file leaves the handle valid and pointing
  at an unlinked inode, so every subsequent write succeeded and vanished.
- Notification permission was never requested, so the authorization status stayed
  `.notDetermined` and every crash notification was dropped before delivery.
- `sanitizeFileName()` emitted a separator per unsafe character, turning `test<>file` into
  `test--file`; runs now collapse to a single `-`, and log migration also looks for files
  written under the older naming schemes.
- Duplicating a script silently dropped its schedule.
- Importing a configuration carried stale schedule anchors, which the scheduler read as a
  long list of missed runs and could fire immediately on import; copied and imported
  schedules are now re-anchored.

### Changed

- App version bumped to 0.7.0 (build 11).
- Test harness split into `Tests/TestSupport.swift` so multiple suites share the counters.

## Recent Changes (v0.6.6)

### Fixed

- Manually stopped scripts now correctly show `.stopped` status and log "Process stopped by user" instead of being misclassified as a normal exit or crash.

### Changed

- Removed ZIP artifact creation from the release pipeline — release builds now only produce DMG files.
- Adjusted script name font size in the menu bar from 14 to 13 for better visual balance.
- Script name text in the menu bar popup now uses accent blue color for consistency with active tab styling.
- Hover action buttons now trigger on the entire script row — added `contentShape(Rectangle())` so short script names no longer require precise cursor placement to reveal buttons.

## Recent Changes (v0.6.5)

### Added

- Added Force Kill button to the menu bar popup — appears on hover in the script row for scripts with a custom kill command configured, using a red `xmark.octagon.fill` icon.

### Changed

- Redesigned QuickScriptRow with GeometryReader-based proportional columns (74% leading / 26% trailing) and a ZStack overlay for status/actions — status text fades out on hover while action buttons fade in, reducing visual clutter.
- Increased menu bar popover width from 280 to 400 for improved readability.
- Adjusted script list row height from ~36 to 24px and max height from 250 to 280.
- Increased counter badge font and padding for better visibility.

## Recent Changes (v0.6.4)

### Fixed

- Fixed Scripts tab interactions in release builds by rendering only the active tab view, removing the nested row button pattern, and explicitly enabling edit/select behavior for the custom `NSTextView`-backed inputs.
- Fixed Release builds invoked from `xcodebuild`/CI failing on SwiftUI preview macros by compiling `#Preview` blocks only in `DEBUG`.

### Changed

- Updated the GitHub Actions release pipeline to build and publish separate Apple Silicon and Intel macOS artifacts, using architecture-specific runners and arch-specific DMG/ZIP filenames.
- Added manual workflow dispatch support and workflow concurrency control for release builds.

## Recent Changes (v0.6.3)

### Changed

- Replaced `Image(systemName:)` checkmark with `Text("✓")` in the Logs tab script selection menu for consistency.

### Refactored

- Extracted inline `HStack` for menu item labels into a dedicated `menuItemLabel(for:status:isSelected:)` helper method.

## Recent Changes (v0.6.2)

### Fixed

- Fixed main thread blocking during app exit — kill commands now run on background queues with a 5-second timeout and shell profile sourcing to prevent freeze on quit.
- Fixed orphaned `.running` status when a process crashes before the handle is stored in the `handles` dictionary — termination handler now recovers by checking `statuses`.
- Fixed restart race condition — `pendingRestartId` is now inserted before `stopScript()` to prevent losing a pending restart when the process exits between the two calls.
- Fixed `forceKillScript` dead guard — handle is no longer removed from `handles` before the kill command's termination handler runs, restoring correct `.running` status preservation if a new process starts during force-kill.
- Fixed `LogStore` deallocating between async blocks — when `LogStore` is released between the in-memory and file-writing dispatches, the fallback path now opens and writes to the log file directly.
- Fixed `LogStore` per-instance `DispatchSpecificKey` — switched from a shared static key to instance-unique queue labels, preventing deadlock detection misfire when one instance's deinit runs on another's queue.
- Fixed `forceKillScript` catch block not updating script status on failure — now sets `.stopped` when the kill executor fails and no new main process is running.

### Changed

- Redesigned script selection dropdown in Logs tab — replaced native Picker with a custom Menu, showing a checkmark on the currently selected script and a flat status dot (●) with appropriate colors for each script state. Changed deselection button from "Select a script" to "None".
- Removed redundant `Text("Script")` label from Logs tab toolbar.
- Simplified `statusDotText` from three identical switch branches to a single expression with a color parameter.

### Refactored

- Extracted `handleProcessExit()` helper to eliminate duplicate exit-handling logic across `startScript()` termination handler paths.
- Added `killHandles` dictionary to keep force-kill executor handles alive until their termination handler fires.
- Added `waitForProcess(_:timeout:)` static helper with configurable timeout for kill commands.
- Trimmed ~50 lines of verbose/obvious comments from `ShellExecutor` and `LogEntry` source files.

## Recent Changes (v0.6.1)

- Fixed process leaks on termination — app now synchronously terminates all running scripts and their process groups and executes custom kill commands when the app terminates.
- Redesigned script selection dropdown — replaced native Picker with a custom Menu, utilizing a flat status dot (●) with center vertical alignment and appropriate colors (gray, green, red) for different script states.

## Recent Changes (v0.6.0)

### Fixed

- Fixed orphaned log files when script names contain spaces or special characters — old log files are now automatically migrated to new paths on launch
- Fixed handle leak when deleting a running script — ProcessHandle and Pipe objects were permanently retained in memory
- Fixed double timestamps in log files (`[14:30:00] [14:30:00] Starting:...`) — callers no longer embed timestamps; `LogStore.append()` adds them once
- Fixed `updateScript()` migration passing the updated script (new name) to `migrateLogIfNeeded()` instead of the old script — log files are now correctly located and moved on rename
- Fixed `clear()` not calling `closeFile()` before setting `fileHandle` to nil — prevents dangling file descriptors when the file is externally deleted and recreated
- Fixed pipe drain ordering in `ShellExecutor` — readability handlers are now nilled before draining buffers, closing a race window where incomplete UTF-8 data could be permanently lost
- Fixed `LogStore.deinit` race condition with `fileQueue` — uses `DispatchSpecificKey` to detect if already on fileQueue and avoid deadlock from `sync` on same queue
- Fixed `ProcessHandle.deinit` canceling SIGKILL work item — `deleteScript` could orphan processes that ignore SIGTERM by canceling the force-kill timer before it fires
- Fixed `forceKillScript` termination handler missing instance guard — could overwrite `.running` status of a subsequent run if kill-command process finishes after a new script starts
- Fixed `clear()` silent no-op when file exists but handle is nil (e.g., permissions changed) — now attempts to reopen the handle instead of silently doing nothing

### Security

- Fixed `CharacterSet` in `sanitizeFileName()` accidentally replacing the digit `0` — `\\0` in Swift string literal is backslash + digit 0, not U+0000; digit `0` is now preserved in script names
- Fixed `ProcessHandle.terminate()` capturing `[self]` in `DispatchWorkItem` — now captures `[process]` to avoid extending `ProcessHandle` lifetime and leaking file descriptors
- Fixed `DateFormatter` thread safety — `LogStore.append()` now uses a dedicated `fileTime` formatter for background file I/O, isolated from the main-thread `scriptRunnerTime` formatter

### Changed

- Moved file I/O off main thread — `LogStore.append()` now writes to disk on a dedicated background queue (`com.scriptrunner.logstore.file`), eliminating UI freezes during high-throughput script output
- Removed double async dispatch in output pipeline — `ShellExecutor` no longer wraps `outputHandler` in `DispatchQueue.main.async` since `LogStore.append()` handles its own dispatch
- Added write-failure retry logic — if log file creation fails (disk full, permissions), `LogStore` retries on next `append()` instead of silently dropping all future writes

### Refactored

- Removed dead code: `pendingRestarts` dictionary (never populated), `LogEntryRow` struct (never instantiated), `formattedDate()` helper (no longer needed), `BASH_SILENCE_DEPRECATION_WARNING` env var (only affects bash, shell is zsh)
- Removed ~50 verbose/obvious comments throughout codebase
- Extracted `logStore(for:)` helper to eliminate duplicated fallback pattern in `startScript()` and `forceKillScript()`
- Extracted `sanitizeFileName()` and `legacyLogFilePath()` static helpers for reuse
- Made `logDirectory` a lazy `static let` (was recomputed on every call)
- Hoisted `CharacterSet` to `static let` in `sanitizeFileName()` (was allocated per call)
- Cached `buildPath()` result — eliminates redundant filesystem scans (70+ stat calls) on each script start
- Made `userPaths` and `realHomeDirectory` lazy `static let` (were recomputed on every call)
- Corrected misleading `DateFormatter.fileTime` doc comment — thread safety comes from serial queue, not from having a separate instance

### Tests

- Added unit tests (`Tests/LogStoreTests.swift`) covering LogStore append, file creation, single timestamp, multi-line, file recreation, stale handle clear, max entries, filename sanitization, legacy path migration, and ShellExecutor PATH building
- Added test cases verifying digit preservation in `sanitizeFileName()`

## Recent Changes (v0.5.5)

- Fixed Stop not working — termination handler never cleaned up due to Date() comparison bug (nanosecond precision)
- Fixed Restart race condition — replaced timer-based restart with pendingRestartIds set, restart now triggers from terminationHandler after cleanup
- Added log-to-file — logs are now written to `~/Library/Logs/ScriptRunner/` in real-time
- Added "Open Log File" button in Logs tab footer to open log file in Finder
- App now shows main window (Scripts tab) centered on screen at launch instead of sitting silently in menu bar

## Recent Changes (v0.5.4)

- Fixed clear log button not working
- Fixed restart race condition with DispatchWorkItem cancellation
- Fixed weak memory captures in termination handlers
- Added UTF-8 buffer handling for proper encoding
- Added thread safety with NSLock for buffer operations
- Improved log viewer with search highlighting
- Added copy buttons for script details
- Added clear confirmation dialog
- Fixed NSCursor push/pop imbalance
- Added notification-based navigation from menu bar

## Troubleshooting

### Script won't start
- Check the working directory path exists
- Verify the command works in Terminal
- Check logs for error messages

### Logs not showing
- Ensure the script outputs to stdout/stderr
- Some scripts buffer output - try adding flush statements

### Notifications not working
- Grant notification permission in System Settings > Notifications

## License

MIT License - feel free to use and modify.

## Contributing

Contributions are welcome! Please open an issue or pull request.
