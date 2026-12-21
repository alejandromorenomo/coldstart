import Foundation
import Darwin

public struct ServerLease: Codable, Equatable, Sendable {
    public let pid: Int32
    public let port: Int
    public let configFingerprint: String
    public let startedAt: Date
    public let executablePath: String
    public let modelPath: String

    public init(
        pid: Int32,
        port: Int,
        configFingerprint: String,
        startedAt: Date = Date(),
        executablePath: String,
        modelPath: String
    ) {
        self.pid = pid
        self.port = port
        self.configFingerprint = configFingerprint
        self.startedAt = startedAt
        self.executablePath = executablePath
        self.modelPath = modelPath
    }
}

public enum ServerState: Equatable, Sendable {
    case stopped
    case starting
    case running(ServerLease)
    case failed(String)
}

public enum ProcessControllerError: Error, LocalizedError, Equatable {
    case portOccupiedByForeignProcess(port: Int, pid: Int32, command: String)
    case binaryNotExecutable(String)
    case modelNotFound(String)
    case serverExitedEarly(status: Int32, logTail: String)
    case healthTimeout(seconds: Int, logTail: String)

    public var errorDescription: String? {
        switch self {
        case let .portOccupiedByForeignProcess(port, pid, cmd):
            return "Port \(port) is already used by another process (PID \(pid): \(cmd)). Stop it or change port."
        case let .binaryNotExecutable(path):
            return "Executable not found or not executable: \(path). Run `coldstart setup`."
        case let .modelNotFound(path):
            return "Model weights not found: \(path). Run `coldstart setup`."
        case let .serverExitedEarly(status, logTail):
            return "llama-server exited early (code \(status)).\n\(logTail)"
        case let .healthTimeout(seconds, logTail):
            return "llama-server did not become healthy within \(seconds)s.\n\(logTail)"
        }
    }
}

/// Race-free actor managing the local llama-server lifecycle.
public actor ProcessController {
    private let paths: RuntimePaths
    private let logger: TelemetryLogger
    private var managedProcess: Process?

    public init(paths: RuntimePaths, logger: TelemetryLogger) {
        self.paths = paths
        self.logger = logger
    }

    public func readLease() -> ServerLease? {
        guard let data = try? Data(contentsOf: paths.serverLockFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ServerLease.self, from: data)
    }

    public func currentState() -> ServerState {
        guard let lease = readLease() else { return .stopped }
        if isManagedServerAlive(pid: lease.pid) {
            return .running(lease)
        }
        removeLease()
        return .stopped
    }

    @discardableResult
    public func ensureRunning(
        config: AppConfig,
        forceRestart: Bool = false,
        timeoutSeconds: Int = 90,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> ServerLease {
        try paths.ensureDirectories()

        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: paths.llamaServerBinary.path) else {
            throw ProcessControllerError.binaryNotExecutable(paths.llamaServerBinary.path)
        }
        let modelURL = paths.resolveModelFile(filename: config.quant.filename, explicitOverride: config.customModelPath)
        guard fm.fileExists(atPath: modelURL.path) else {
            throw ProcessControllerError.modelNotFound(modelURL.path)
        }

        if let existing = readLease(), isManagedServerAlive(pid: existing.pid) {
            if !forceRestart && existing.configFingerprint == config.serverFingerprint && existing.port == config.port {
                if let snap = await LlamaMetricsParser.fetchLive(port: existing.port, pid: existing.pid), snap.healthy {
                    await logger.log(
                        event: "server_reused",
                        message: "Reusing healthy llama-server with matching config",
                        metadata: ["pid": "\(existing.pid)", "fingerprint": existing.configFingerprint]
                    )
                    return existing
                }
            }
            await logger.log(
                event: "server_restarting",
                message: "Restarting llama-server for updated config",
                metadata: ["old_pid": "\(existing.pid)", "new_fp": config.serverFingerprint]
            )
            await stop()
        } else {
            removeLease()
        }

        for pid in SystemProbe.listeningPIDs(port: config.port) {
            let cmd = SystemProbe.processCommand(pid: pid) ?? "unknown"
            if cmd.localizedCaseInsensitiveContains("llama-server") {
                await logger.log(
                    level: "warn",
                    event: "orphan_server_cleanup",
                    message: "Terminating orphaned llama-server on port \(config.port)",
                    metadata: ["pid": "\(pid)"]
                )
                await terminatePID(pid)
            } else {
                await logger.log(
                    level: "error",
                    event: "port_conflict",
                    message: "Port \(config.port) occupied by foreign process \(cmd) (PID \(pid))",
                    metadata: ["port": "\(config.port)", "pid": "\(pid)", "command": cmd]
                )
                throw ProcessControllerError.portOccupiedByForeignProcess(port: config.port, pid: pid, command: cmd)
            }
        }

        try? fm.removeItem(at: paths.serverLogFile)
        fm.createFile(atPath: paths.serverLogFile.path, contents: nil)
        let logHandle = try FileHandle(forWritingTo: paths.serverLogFile)

        let spec = ServerCommandBuilder.buildServerSpec(config: config, paths: paths)
        let proc = Process()
        proc.executableURL = spec.executable
        proc.arguments = spec.arguments
        proc.currentDirectoryURL = spec.workingDirectory
        proc.standardOutput = logHandle
        proc.standardError = logHandle

        await logger.log(
            event: "server_starting",
            message: "Spawning llama-server",
            metadata: [
                "port": "\(config.port)",
                "quant": config.quant.rawValue,
                "vision": "\(config.enableVision)",
                "ctx": "\(config.contextSize.rawValue)",
                "kv": config.kvType.rawValue,
                "effort": config.effort.rawValue,
                "fingerprint": config.serverFingerprint
            ]
        )

        try proc.run()
        try? logHandle.close()
        managedProcess = proc

        let lease = ServerLease(
            pid: proc.processIdentifier,
            port: config.port,
            configFingerprint: config.serverFingerprint,
            startedAt: Date(),
            executablePath: spec.executable.path,
            modelPath: modelURL.path
        )
        try writeLease(lease)

        let startTime = Date()
        while Date().timeIntervalSince(startTime) < Double(timeoutSeconds) {
            let elapsed = Int(Date().timeIntervalSince(startTime))
            onProgress?(elapsed)

            if !proc.isRunning {
                let tail = TelemetryLogger.tailFile(paths.serverLogFile, maxLines: 25).joined(separator: "\n")
                removeLease()
                managedProcess = nil
                await logger.log(
                    level: "error",
                    event: "server_failed",
                    message: "llama-server exited early with status \(proc.terminationStatus)",
                    metadata: ["exit_code": "\(proc.terminationStatus)"]
                )
                throw ProcessControllerError.serverExitedEarly(status: proc.terminationStatus, logTail: tail)
            }

            if let snap = await LlamaMetricsParser.fetchLive(port: config.port, pid: lease.pid), snap.healthy {
                await logger.log(
                    event: "server_ready",
                    message: "llama-server healthy and ready",
                    metadata: ["pid": "\(lease.pid)", "boot_seconds": "\(elapsed)"]
                )
                return lease
            }

            try await Task.sleep(nanoseconds: 250_000_000)
        }

        let tail = TelemetryLogger.tailFile(paths.serverLogFile, maxLines: 25).joined(separator: "\n")
        await stop()
        await logger.log(
            level: "error",
            event: "server_timeout",
            message: "llama-server failed health check within \(timeoutSeconds)s",
            metadata: ["timeout": "\(timeoutSeconds)"]
        )
        throw ProcessControllerError.healthTimeout(seconds: timeoutSeconds, logTail: tail)
    }

    public func stop() async {
        let targetPID: Int32?
        if let proc = managedProcess, proc.isRunning {
            targetPID = proc.processIdentifier
        } else if let lease = readLease(), isManagedServerAlive(pid: lease.pid) {
            targetPID = lease.pid
        } else {
            targetPID = nil
        }

        if let pid = targetPID {
            await terminatePID(pid)
            await logger.log(
                event: "server_stopped",
                message: "Stopped llama-server cleanly",
                metadata: ["pid": "\(pid)"]
            )
        }

        managedProcess = nil
        removeLease()
    }

    private func isManagedServerAlive(pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        if Darwin.kill(pid, 0) != 0 && errno != EPERM {
            return false
        }
        guard let cmd = SystemProbe.processCommand(pid: pid) else { return false }
        return cmd.localizedCaseInsensitiveContains("llama-server")
    }

    private func terminatePID(_ pid: Int32) async {
        guard pid > 1 else { return }
        _ = Darwin.kill(pid, SIGTERM)

        for _ in 0..<20 {
            if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
                return
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        if isManagedServerAlive(pid: pid) {
            _ = Darwin.kill(pid, SIGKILL)
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func writeLease(_ lease: ServerLease) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(lease)

        let tmp = paths.runDir.appendingPathComponent(".server.\(UUID().uuidString).tmp")
        try data.write(to: tmp)
        if Darwin.rename(tmp.path, paths.serverLockFile.path) != 0 {
            let err = POSIXErrorCode(rawValue: errno) ?? .EIO
            try? FileManager.default.removeItem(at: tmp)
            throw POSIXError(err)
        }
    }

    private func removeLease() {
        try? FileManager.default.removeItem(at: paths.serverLockFile)
    }
}
