import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var scriptManager: ScriptManager
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        VStack(spacing: 0) {
            headerView
            
            Divider()
            
            if scriptManager.scripts.isEmpty {
                emptyStateView
            } else {
                scriptListView
            }
            
            Divider()
            
            footerView
        }
        .frame(width: 400)
    }
    
    private var headerView: some View {
        HStack {
            Image(systemName: "terminal.fill")
                .font(.title3)
                .foregroundColor(.accentColor)
            Text("ScriptRunner")
                .font(.title3.weight(.semibold))
            Spacer()
            Text("\(scriptManager.runningCount)/\(scriptManager.scripts.count)")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(scriptManager.runningCount > 0 ? Color.green.opacity(0.2) : Color.gray.opacity(0.2))
                .cornerRadius(4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.badge.plus")
                .font(.title)
                .foregroundColor(.secondary)
            Text("No scripts")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button("Add Script") {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    WindowManager.shared.openMainWindow(
                        tab: .scripts,
                        action: .addScript,
                        scriptManager: scriptManager
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .pointingHandCursor()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
    
    private var scriptListView: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(scriptManager.scripts) { script in
                    QuickScriptRow(
                        script: script,
                        status: scriptManager.statuses[script.id] ?? .stopped,
                        onStart: { scriptManager.startScript(script) },
                        onStop: { scriptManager.stopScript(script) },
                        onForceKill: { scriptManager.forceKillScript(script) },
                        onEdit: {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                WindowManager.shared.openMainWindow(
                                    tab: .scripts,
                                    action: .editScript(script),
                                    scriptManager: scriptManager
                                )
                            }
                        },
                        onViewLog: {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                WindowManager.shared.openMainWindow(
                                    tab: .logs,
                                    action: .viewLog(script),
                                    scriptManager: scriptManager
                                )
                            }
                        }
                    )
                    .pointingHandCursor()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .frame(minHeight: min(CGFloat(scriptManager.scripts.count) * 32, 280), maxHeight: 280)
    }
    
    private var footerView: some View {
        HStack(spacing: 12) {
            Button(action: {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    WindowManager.shared.openMainWindow(
                        tab: .scripts,
                        action: .addScript,
                        scriptManager: scriptManager
                    )
                }
            }) {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("n", modifiers: .command)
            .pointingHandCursor()
            
            Divider()
                .frame(height: 16)
            
            Button(action: {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    WindowManager.shared.openMainWindow(
                        tab: .settings,
                        action: .none,
                        scriptManager: scriptManager
                    )
                }
            }) {
                Label("Settings", systemImage: "gear")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(",", modifiers: .command)
            .pointingHandCursor()
            
            Spacer()
            
            if !scriptManager.scripts.isEmpty {
                HStack(spacing: 12) {
                    Button(action: { scriptManager.startAllScripts() }) {
                        Image(systemName: "play.fill")
                    }
                    .buttonStyle(.borderless)
                    .help("Start All")
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .pointingHandCursor()

                    Button(action: { scriptManager.stopAllScripts() }) {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.borderless)
                    .help("Stop All")
                    .keyboardShortcut(".", modifiers: .command)
                    .pointingHandCursor()
                }
            }
            
            Divider()
                .frame(height: 16)
            
            Button(action: { NSApplication.shared.terminate(nil) }) {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("Quit")
            .keyboardShortcut("q", modifiers: .command)
            .pointingHandCursor()
        }
        .font(.body)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

struct QuickScriptRow: View {
    let script: Script
    let status: ScriptStatus
    let onStart: () -> Void
    let onStop: () -> Void
    let onForceKill: () -> Void
    let onEdit: () -> Void
    let onViewLog: () -> Void
    
    @ObservedObject private var scheduler = SchedulerService.shared
    @State private var isHovering = false

    var body: some View {
        GeometryReader { geometry in
            let columnGap: CGFloat = 12
            let availableWidth = geometry.size.width - columnGap
            let leadingWidth = availableWidth * 0.74
            let trailingWidth = availableWidth - leadingWidth

            HStack(spacing: columnGap) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)

                    Text(script.name)
                        .font(.system(size: 13))
                        .foregroundColor(.accentColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if script.isAutoStart {
                        Image(systemName: "bolt.fill")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }

                    if script.hasActiveSchedule {
                        Image(systemName: "clock.fill")
                            .font(.caption2)
                            .foregroundColor(scheduler.isEnabled ? .blue : .secondary)
                            .help(scheduleTooltip)
                    }
                }
                .frame(width: leadingWidth, alignment: .leading)

                ZStack(alignment: .trailing) {
                    Text(status.displayName)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .opacity(isHovering ? 0 : 1)

                    HStack(spacing: 6) {
                        if status == .running {
                            Button(action: onStop) {
                                Image(systemName: "stop.fill")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.borderless)
                            .pointingHandCursor()
                        } else {
                            Button(action: onStart) {
                                Image(systemName: "play.fill")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.borderless)
                            .pointingHandCursor()
                        }

                        Button(action: onEdit) {
                            Image(systemName: "square.and.pencil")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                        .pointingHandCursor()

                        Button(action: onViewLog) {
                            Image(systemName: "doc.text")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                        .pointingHandCursor()

                        if script.hasKillCommand {
                            Button(action: onForceKill) {
                                Image(systemName: "xmark.octagon.fill")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.borderless)
                            .foregroundColor(.red)
                            .help("Force Kill")
                            .pointingHandCursor()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .opacity(isHovering ? 1 : 0)
                    .allowsHitTesting(isHovering)
                }
                .frame(width: trailingWidth, alignment: .trailing)
            }
            .frame(height: geometry.size.height)
        }
        .frame(height: 24)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isHovering ? Color.gray.opacity(0.1) : Color.clear)
        .contentShape(Rectangle())
        .cornerRadius(6)
        .onHover { isHovering = $0 }
    }

    
    private var statusColor: Color {
        switch status {
        case .stopped: return .gray
        case .running: return .green
        case .crashed: return .red
        }
    }

    private var scheduleTooltip: String {
        let summary = ScheduleCalculator.summary(for: script.effectiveSchedule)
        guard scheduler.isEnabled else {
            return "\(summary)\nScheduler is turned off in Settings"
        }
        guard let next = scheduler.nextRunDate(for: script.id) else { return summary }
        return "\(summary)\nNext run: \(DateFormatter.scheduleRunDate.string(from: next))"
    }
}

#if DEBUG
#Preview {
    MenuBarView()
        .environmentObject(ScriptManager.shared)
}
#endif
