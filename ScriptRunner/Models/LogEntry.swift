import Foundation

struct LogEntry: Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let message: String
    let isError: Bool

    init(message: String, isError: Bool = false) {
        self.id = UUID()
        self.timestamp = Date()
        self.message = message
        self.isError = isError
    }

    var formattedTimestamp: String {
        DateFormatter.scriptRunnerTime.string(from: timestamp)
    }
}

class LogStore: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []
    var count: Int { entries.count }
    private let maxEntries = 1000
    private let logFilePath: String?
    private var fileHandle: FileHandle?
    private static let queueKey = DispatchSpecificKey<String>()
    private let queueLabel: String
    private let fileQueue: DispatchQueue
    private var setupFailed = false

    init(logFilePath: String? = nil) {
        self.logFilePath = logFilePath
        let label = "com.scriptrunner.logstore.file.\(UUID().uuidString.prefix(8))"
        self.queueLabel = label
        let q = DispatchQueue(label: label, qos: .utility)
        q.setSpecific(key: Self.queueKey, value: label)
        self.fileQueue = q
        if let path = logFilePath {
            setupLogFile(at: path)
        }
    }

    private func setupLogFile(at path: String) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        fileHandle = FileHandle(forWritingAtPath: path)
        fileHandle?.seekToEndOfFile()
        setupFailed = (fileHandle == nil)
    }

    /// Must be called on `fileQueue` before writing.
    ///
    /// Deleting the log file from Finder leaves `fileHandle` perfectly valid but
    /// pointing at an unlinked inode: every subsequent write succeeds and every
    /// byte is invisible. Checking only for `fileHandle == nil` never notices,
    /// so existence of the path is what decides whether to reopen.
    private func ensureFileHandle(at path: String) {
        let exists = FileManager.default.fileExists(atPath: path)

        if fileHandle != nil {
            if exists { return }
            fileHandle?.closeFile()
            fileHandle = nil
            setupFailed = false
        } else if setupFailed {
            // A failed open (permissions, disk full) is only retried once the
            // file is gone, so a broken path does not re-stat on every append.
            guard !exists else { return }
            setupFailed = false
        }

        setupLogFile(at: path)
    }

    func append(_ message: String, isError: Bool = false) {
        let lines = message.components(separatedBy: .newlines)
        let entriesToAdd: [(String, Bool)] = lines.compactMap { line in
            line.isEmpty ? nil : (line, isError)
        }
        guard !entriesToAdd.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            for (line, isErr) in entriesToAdd {
                self.entries.append(LogEntry(message: line, isError: isErr))
            }
            if self.entries.count > self.maxEntries {
                self.entries.removeFirst(self.entries.count - self.maxEntries)
            }
        }

        let logPath = logFilePath
        fileQueue.async { [weak self, entriesToAdd, logPath] in
            guard let self = self else {
                for (line, _) in entriesToAdd {
                    guard let path = logPath else { continue }
                    let timestamp = DateFormatter.fileTime.string(from: Date())
                    let logLine = "[\(timestamp)] \(line)\n"
                    if let data = logLine.data(using: .utf8),
                       let handle = FileHandle(forWritingAtPath: path) {
                        handle.seekToEndOfFile()
                        handle.write(data)
                        handle.closeFile()
                    }
                }
                return
            }
            if let path = self.logFilePath {
                self.ensureFileHandle(at: path)
            }
            guard let fileHandle = self.fileHandle else { return }
            for (line, _) in entriesToAdd {
                let timestamp = DateFormatter.fileTime.string(from: Date())
                let logLine = "[\(timestamp)] \(line)\n"
                if let data = logLine.data(using: .utf8) {
                    fileHandle.write(data)
                }
            }
        }
    }

    func clear() {
        DispatchQueue.main.async { [weak self] in
            self?.entries.removeAll()
        }
        fileQueue.async { [weak self] in
            guard let self = self else { return }
            if let path = self.logFilePath {
                // A nil handle here means a previous open failed; clearing is an
                // explicit user action, so retry it even if the file still exists.
                self.setupFailed = false
                self.ensureFileHandle(at: path)
            }
            self.fileHandle?.seek(toFileOffset: 0)
            self.fileHandle?.truncateFile(atOffset: 0)
        }
    }

    deinit {
        if DispatchQueue.getSpecific(key: Self.queueKey) == queueLabel {
            fileHandle?.closeFile()
        } else {
            fileQueue.sync {
                fileHandle?.closeFile()
            }
        }
    }
}
