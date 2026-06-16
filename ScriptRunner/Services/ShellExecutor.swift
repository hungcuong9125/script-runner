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

    private static var userPaths: [String] {
        let home = realHomeDirectory
        return [
            "\(home)/.local/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.nvm/versions/node/*/bin",
            "/Library/Frameworks/Python.framework/Versions/Current/bin"
        ]
    }

    static var realHomeDirectory: String {
        let home = NSHomeDirectory()
        if home.contains("/Library/Containers/") {
            return home.components(separatedBy: "/Library/Containers/").first ?? home
        }
        return home
    }

    static func buildPath(additionalPaths: [String]? = nil) -> String {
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
        return paths.sorted().joined(separator: ":")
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
        # Source shell profiles for PATH
        [ -f ~/.zshenv ] && source ~/.zshenv 2>/dev/null
        [ -f ~/.zprofile ] && source ~/.zprofile 2>/dev/null
        [ -f ~/.zshrc ] && source ~/.zshrc 2>/dev/null

        # Handle termination signals gracefully
        cleanup() {
            # Send SIGTERM to all child processes in our process group
            pkill -TERM -P $$ 2>/dev/null
            exit 0
        }
        trap cleanup SIGTERM SIGINT SIGHUP

        # Execute the command
        \(command)
        """

        process.arguments = ["-c", wrappedCommand]
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)

        var env = Self.buildEnvironment(additionalEnv: environment)
        env["TERM"] = "xterm-256color"
        env["BASH_SILENCE_DEPRECATION_WARNING"] = "1"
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
            guard !data.isEmpty else { return }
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
            guard !data.isEmpty else { return }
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

            outputPipe.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil

            try? inputPipe.fileHandleForWriting.close()

            DispatchQueue.main.async {
                let status = proc.terminationStatus
                if status == 15 || status == 0 {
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
        sendSignal(SIGTERM)
        let processId = process.processIdentifier
        let workItem = DispatchWorkItem { [self] in
            guard self.process.isRunning else { return }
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
        terminationWorkItem?.cancel()
    }
}
