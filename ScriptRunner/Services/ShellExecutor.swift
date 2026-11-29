import Foundation

protocol CommandExecutor {
    func execute(
        command: String,
        workingDirectory: String,
        environment: [String: String]?,
        instanceId: UUID,
        outputHandler: @escaping (String, Bool) -> Void,
        terminationHandler: @escaping (Int32) -> Void
    ) throws -> ExecutorHandle
}

protocol ExecutorHandle {
    var processIdentifier: Int32 { get }
    var isRunning: Bool { get }
    var instanceId: UUID { get }
    func terminate()
    func forceTerminate()
    func sendSignal(_ signal: Int32)
}

final class ShellExecutor: CommandExecutor {

    private static let systemPaths = [
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
        "/opt/homebrew/bin",
        "/opt/homebrew/sbin"
    ]

    private static let userPaths: [String] = {
        let home = realHomeDirectory
        return [
            "\(home)/.local/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.nvm/versions/node/*/bin",
            "/Library/Frameworks/Python.framework/Versions/Current/bin"
        ]
    }()

    static let realHomeDirectory: String = {
        let home = NSHomeDirectory()
        if home.contains("/Library/Containers/") {
            return home.components(separatedBy: "/Library/Containers/").first ?? home
        }
        return home
    }()

    private static var cachedBuildPath: String?

    static func buildPath(additionalPaths: [String]? = nil) -> String {
        if additionalPaths == nil, let cached = cachedBuildPath {
            return cached
        }

        var paths = Set<String>()

        if let existingPath = ProcessInfo.processInfo.environment["PATH"] {
            existingPath.components(separatedBy: ":").forEach { paths.insert($0) }
        }

        systemPaths.forEach { paths.insert($0) }

        let fm = FileManager.default
        for pattern in userPaths {
            if pattern.contains("*") {
                let basePath = (pattern as NSString).deletingLastPathComponent
                let baseBase = (basePath as NSString).deletingLastPathComponent
                if fm.fileExists(atPath: baseBase) {
                    if let contents = try? fm.contentsOfDirectory(atPath: baseBase) {
                        for item in contents {
                            let fullPath = (baseBase as NSString).appendingPathComponent(item)
                            let binPath = (fullPath as NSString).appendingPathComponent("bin")
                            if fm.fileExists(atPath: binPath) {
                                paths.insert(binPath)
                            }
                        }
                    }
                }
            } else if fm.fileExists(atPath: pattern) {
                paths.insert(pattern)
            }
        }

        additionalPaths?.forEach { paths.insert($0) }
        let result = paths.sorted().joined(separator: ":")
        if additionalPaths == nil {
            cachedBuildPath = result
        }
        return result
    }

    static func buildEnvironment(additionalEnv: [String: String]? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment

        env["HOME"] = realHomeDirectory
        env["PATH"] = buildPath()

        if env["SHELL"] == nil {
            env["SHELL"] = "/bin/zsh"
        }

        additionalEnv?.forEach { env[$0.key] = $0.value }

        return env
    }

    func execute(
        command: String,
        workingDirectory: String,
        environment: [String: String]?,
        instanceId: UUID = UUID(),
        outputHandler: @escaping (String, Bool) -> Void,
        terminationHandler: @escaping (Int32) -> Void
    ) throws -> ExecutorHandle {

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")

        let wrappedCommand = """
        [ -f ~/.zshenv ] && source ~/.zshenv 2>/dev/null
        [ -f ~/.zprofile ] && source ~/.zprofile 2>/dev/null
        [ -f ~/.zshrc ] && source ~/.zshrc 2>/dev/null

        cleanup() {
            pkill -TERM -P $$ 2>/dev/null
            exit 0
        }
        trap cleanup SIGTERM SIGINT SIGHUP

        \(command)
        """

        process.arguments = ["-c", wrappedCommand]
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)

        var env = Self.buildEnvironment(additionalEnv: environment)
        env["TERM"] = "xterm-256color"
        process.environment = env
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        let inputPipe = Pipe()
        process.standardInput = inputPipe
        var pendingStdout = Data()
        var pendingStderr = Data()
        let stdoutLock = NSLock()
        let stderrLock = NSLock()

        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                // EOF: every writer is gone, nothing more can arrive.
                handle.readabilityHandler = nil
                return
            }
            stdoutLock.lock()
            pendingStdout.append(data)
            if let output = String(data: pendingStdout, encoding: .utf8) {
                pendingStdout = Data()
                stdoutLock.unlock()
                outputHandler(output, false)
            } else {
                stdoutLock.unlock()
            }
        }

        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            stderrLock.lock()
            pendingStderr.append(data)
            if let output = String(data: pendingStderr, encoding: .utf8) {
                pendingStderr = Data()
                stderrLock.unlock()
                outputHandler(output, true)
            } else {
                stderrLock.unlock()
            }
        }

        process.terminationHandler = { proc in
            // Keep the readability handlers alive past termination: output written
            // just before exit is still in flight, and clearing them here drops it.
            // They retire themselves at EOF.

            stdoutLock.lock()
            let remainingStdout = pendingStdout
            pendingStdout = Data()
            stdoutLock.unlock()
            if !remainingStdout.isEmpty, let output = String(data: remainingStdout, encoding: .utf8), !output.isEmpty {
                outputHandler(output, false)
            }

            stderrLock.lock()
            let remainingStderr = pendingStderr
            pendingStderr = Data()
            stderrLock.unlock()
            if !remainingStderr.isEmpty, let output = String(data: remainingStderr, encoding: .utf8), !output.isEmpty {
                outputHandler(output, true)
            }

            try? inputPipe.fileHandleForWriting.close()

            DispatchQueue.main.async {
                let status = proc.terminationStatus
                // An uncaught SIGTERM means the stop reached the process: clean.
                // Literal exit codes pass through unchanged — `exit 15` is a crash,
                // not a signal.
                if proc.terminationReason == .uncaughtSignal, status == SIGTERM {
                    terminationHandler(0)
                } else {
                    terminationHandler(status)
                }
            }
        }

        try process.run()

        return ProcessHandle(
            process: process,
            inputPipe: inputPipe,
            outputPipe: outputPipe,
            errorPipe: errorPipe,
            instanceId: instanceId
        )
    }
}

final class ProcessHandle: ExecutorHandle {
    private let process: Process
    private let inputPipe: Pipe
    private let outputPipe: Pipe
    private let errorPipe: Pipe
    private var terminationWorkItem: DispatchWorkItem?

    let instanceId: UUID

    var processIdentifier: Int32 {
        process.processIdentifier
    }

    var isRunning: Bool {
        process.isRunning
    }

    init(process: Process, inputPipe: Pipe, outputPipe: Pipe, errorPipe: Pipe, instanceId: UUID = UUID()) {
        self.process = process
        self.inputPipe = inputPipe
        self.outputPipe = outputPipe
        self.errorPipe = errorPipe
        self.instanceId = instanceId
    }

    func sendSignal(_ signal: Int32) {
        guard process.isRunning else { return }
        kill(process.processIdentifier, signal)
    }

    func terminate() {
        guard process.isRunning else { return }
        terminationWorkItem?.cancel()
        let processId = process.processIdentifier
        // Signal the whole process group, not just the shell: zsh defers traps
        // while a foreground command runs, so signaling only the shell leaves the
        // real process untouched until the SIGKILL escalation below.
        let pgid = getpgid(processId)
        if pgid > 0 {
            kill(-pgid, SIGTERM)
        } else {
            kill(processId, SIGTERM)
        }
        let workItem = DispatchWorkItem { [process] in
            guard process.isRunning else { return }
            let pgid = getpgid(processId)
            if pgid > 0 {
                kill(-pgid, SIGKILL)
            }
            kill(processId, SIGKILL)
        }
        terminationWorkItem = workItem
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: workItem)
    }

    func forceTerminate() {
        guard process.isRunning else { return }
        terminationWorkItem?.cancel()
        terminationWorkItem = nil
        let pgid = getpgid(process.processIdentifier)
        if pgid > 0 {
            kill(-pgid, SIGKILL)
        }

        sendSignal(SIGKILL)
    }

    func sendInput(_ input: String) {
        guard process.isRunning else { return }
        if let data = input.data(using: .utf8) {
            inputPipe.fileHandleForWriting.write(data)
        }
    }

    deinit {
        // Don't cancel terminationWorkItem — it captures [process] directly and runs independently.
    }
}
