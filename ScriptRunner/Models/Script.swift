import Foundation

struct Script: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var command: String
    var workingDirectory: String
    var isAutoStart: Bool
    var killCommand: String
    var note: String
    var createdAt: Date
    var updatedAt: Date
    /// Optional because synthesized decoding ignores defaults; older saved scripts would fail to decode.
    var schedule: ScriptSchedule?

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        workingDirectory: String = "",
        isAutoStart: Bool = false,
        killCommand: String = "",
        note: String = "",
        schedule: ScriptSchedule? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.isAutoStart = isAutoStart
        self.killCommand = killCommand
        self.note = note
        self.createdAt = Date()
        self.updatedAt = Date()
        self.schedule = schedule
    }

    /// Decoded explicitly so keys missing from older data fall back to defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        command = try container.decode(String.self, forKey: .command)
        workingDirectory = try container.decode(String.self, forKey: .workingDirectory)
        isAutoStart = try container.decode(Bool.self, forKey: .isAutoStart)
        killCommand = try container.decode(String.self, forKey: .killCommand)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        schedule = try container.decodeIfPresent(ScriptSchedule.self, forKey: .schedule)
    }

    var hasKillCommand: Bool {
        !killCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasNote: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
