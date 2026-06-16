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
    private static let queueKey = DispatchSpecificKey<Bool>()
    private let fileQueue: DispatchQueue = {
        let q = DispatchQueue(label: "com.scriptrunner.logstore.file", qos: .utility)
        q.setSpecific(key: queueKey, value: true)
        return q
    }()
    private var setupFailed = false

    init(logFilePath: String? = nil) {
        self.logFilePath = logFilePath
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

        fileQueue.async { [weak self] in
            guard let self = self else { return }
            if let path = self.logFilePath, self.fileHandle == nil, !self.setupFailed {
                self.setupLogFile(at: path)
            }
            if let path = self.logFilePath, self.fileHandle == nil, self.setupFailed {
                if !FileManager.default.fileExists(atPath: path) {
                    self.setupFailed = false
                    self.setupLogFile(at: path)
                }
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
                if !FileManager.default.fileExists(atPath: path) {
                    // File was deleted externally — recreate it
                    self.fileHandle?.closeFile()
                    self.fileHandle = nil
                    self.setupFailed = false
                    self.setupLogFile(at: path)
                } else if self.fileHandle == nil {
                    // File exists but handle is nil (e.g., permissions changed) — try to reopen
                    self.setupFailed = false
                    self.setupLogFile(at: path)
                }
            }
            self.fileHandle?.seek(toFileOffset: 0)
            self.fileHandle?.truncateFile(atOffset: 0)
        }
    }

    deinit {
        // Route closeFile through fileQueue to avoid data race with concurrent writes.
        // If deinit happens to run ON fileQueue (last strong ref released from a
        // fileQueue.async block's `guard let self`), calling sync would deadlock.
        // Detect this with DispatchSpecificKey and call directly if already on queue.
        if DispatchQueue.getSpecific(key: Self.queueKey) == true {
            fileHandle?.closeFile()
        } else {
            fileQueue.sync {
                fileHandle?.closeFile()
            }
        }
    }
}
