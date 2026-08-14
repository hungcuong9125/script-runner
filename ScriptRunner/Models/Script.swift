import Foundation

struct Script: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var command: String
    var workingDirectory: String
    var isAutoStart: Bool
    var killCommand: String
    var createdAt: Date
    var updatedAt: Date
    /// Optional on purpose: Swift's synthesized decoder ignores property default
    /// values, so a non-optional field here would make every previously saved
    /// script fail to decode and silently disappear from the list.
    var schedule: ScriptSchedule?

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        workingDirectory: String = "",
        isAutoStart: Bool = false,
        killCommand: String = "",
        schedule: ScriptSchedule? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.isAutoStart = isAutoStart
        self.killCommand = killCommand
        self.createdAt = Date()
        self.updatedAt = Date()
        self.schedule = schedule
    }

    var hasKillCommand: Bool {
        !killCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasActiveSchedule: Bool {
        schedule?.isEnabled == true
    }

    /// The schedule as the scheduler should read it — never nil, always clamped.
    var effectiveSchedule: ScriptSchedule {
        (schedule ?? ScriptSchedule()).normalized()
    }
    
    var effectiveWorkingDirectory: String {
        let home = ShellExecutor.realHomeDirectory
        
        if workingDirectory.isEmpty {
            return home
        }
        
        let path = (workingDirectory as NSString).expandingTildeInPath
        if path.hasPrefix("/") {
            return path
        }
        
        return (home as NSString).appendingPathComponent(path)
    }
}


enum ScriptStatus: Equatable {
    case stopped
    case running
    case crashed(exitCode: Int32)
    
    var displayName: String {
        switch self {
        case .stopped: return "Stopped"
        case .running: return "Running"
        case .crashed(let code): return "Crashed (\(code))"
        }
    }
    
    var icon: String {
        switch self {
        case .stopped: return "circle.fill"
        case .running: return "circle.fill"
        case .crashed: return "exclamationmark.circle.fill"
        }
    }
    
    var color: String {
        switch self {
        case .stopped: return "gray"
        case .running: return "green"
        case .crashed: return "red"
        }
    }
}
