import Foundation

public enum CheckSeverity: String, Codable, Equatable, Sendable {
    case ok
    case warn
    case fail
}

public struct PreflightCheck: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let severity: CheckSeverity
    public let detail: String

    public init(id: String, name: String, severity: CheckSeverity, detail: String) {
        self.id = id
        self.name = name
        self.severity = severity
        self.detail = detail
    }
}

public struct SystemSnapshot: Equatable, Sendable {
    public let hardware: HardwareProfile
    public let recommendation: HardwareRecommendation
    public let checks: [PreflightCheck]

    public var hasFailures: Bool {
        checks.contains { $0.severity == .fail }
    }

    public var needsSetup: Bool {
        checks.contains { ($0.id == "model" || $0.id == "llama-server" || $0.id == "mmproj") && $0.severity == .fail }
    }
}

public enum SystemProbe {
    public static func runPreflight(paths: RuntimePaths, config: AppConfig) -> SystemSnapshot {
        let fm = FileManager.default
        let hw = HardwareProfile.detect(diskCheckURL: paths.stateDir)
        let rec = HardwareAdvisor.recommend(for: hw)
        var checks: [PreflightCheck] = []

        // 1. Model file check
        let activeModel = config.activeModel
        let modelURL = paths.resolveActiveModelFile(for: config)
        var actualModelBytes: UInt64? = nil
        if let attrs = try? fm.attributesOfItem(atPath: modelURL.path),
           let size = attrs[.size] as? UInt64,
           size > 50_000_000 {
            actualModelBytes = size
            let gib = Double(size) / (1024 * 1024 * 1024)
            checks.append(PreflightCheck(
                id: "model",
                name: "Model Weights",
                severity: .ok,
                detail: String(format: "%@ (%.2f GiB)", modelURL.lastPathComponent, gib)
            ))
        } else {
            let hint = activeModel.isMuseGlimmer ? "run `coldstart setup`" : "run `coldstart add <hf-url>`"
            checks.append(PreflightCheck(
                id: "model",
                name: "Model Weights",
                severity: .fail,
                detail: "Not downloaded yet (\(activeModel.filename)) — \(hint)"
            ))
        }

        // 2. Vision projector check (if enabled and configured)
        if let mmprojURL = paths.resolveVisionProjectorFile(for: config) {
            if let attrs = try? fm.attributesOfItem(atPath: mmprojURL.path),
               let size = attrs[.size] as? UInt64,
               size > 50_000_000 {
                let gib = Double(size) / (1024 * 1024 * 1024)
                checks.append(PreflightCheck(
                    id: "mmproj",
                    name: "Vision Projector",
                    severity: .ok,
                    detail: String(format: "%@ (%.2f GiB)", mmprojURL.lastPathComponent, gib)
                ))
            } else {
                checks.append(PreflightCheck(
                    id: "mmproj",
                    name: "Vision Projector",
                    severity: .fail,
                    detail: "Vision enabled but \(mmprojURL.lastPathComponent) missing — run `coldstart setup`"
                ))
            }
        }

        // 3. llama-server binary
        if fm.isExecutableFile(atPath: paths.llamaServerBinary.path) {
            checks.append(PreflightCheck(
                id: "llama-server",
                name: "llama-server",
                severity: .ok,
                detail: paths.llamaServerBinary.path
            ))
        } else {
            checks.append(PreflightCheck(
                id: "llama-server",
                name: "llama-server",
                severity: .fail,
                detail: "Not built yet — run `coldstart setup`"
            ))
        }

        // 4. llama-cli binary
        if fm.isExecutableFile(atPath: paths.llamaCLIBinary.path) {
            checks.append(PreflightCheck(
                id: "llama-cli",
                name: "llama-cli",
                severity: .ok,
                detail: paths.llamaCLIBinary.path
            ))
        } else {
            checks.append(PreflightCheck(
                id: "llama-cli",
                name: "llama-cli",
                severity: config.mode == .cli ? .fail : .warn,
                detail: "Missing (Direct Chat mode requires it)"
            ))
        }

        // 5. Claude Code CLI
        if let claudeURL = paths.claudeBinary, fm.isExecutableFile(atPath: claudeURL.path) {
            checks.append(PreflightCheck(
                id: "claude",
                name: "Claude Code CLI",
                severity: .ok,
                detail: claudeURL.path
            ))
        } else {
            checks.append(PreflightCheck(
                id: "claude",
                name: "Claude Code CLI",
                severity: config.mode == .claude ? .warn : .ok,
                detail: "Not found on PATH (Direct Chat & API Server still work)"
            ))
        }

        // 6. Memory headroom
        let est = MemoryEstimator.estimate(for: config, actualModelBytes: actualModelBytes)
        if est.totalGiB > hw.totalRAMGiB - 2.0 {
            checks.append(PreflightCheck(
                id: "memory",
                name: "Memory Headroom",
                severity: .warn,
                detail: String(format: "Est %.1f GiB on %.0f GiB RAM — tight, close heavy apps", est.totalGiB, hw.totalRAMGiB)
            ))
        } else {
            let metalStr = hw.metalWiredLimitMB >= 20480 ? "Metal boosted" : "Metal default"
            checks.append(PreflightCheck(
                id: "memory",
                name: "Memory Headroom",
                severity: .ok,
                detail: String(format: "Est %.1f / %.0f GiB (%@)", est.totalGiB, hw.totalRAMGiB, metalStr)
            ))
        }

        // 7. Workspace folder
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: config.projectDir, isDirectory: &isDir), isDir.boolValue {
            checks.append(PreflightCheck(
                id: "project",
                name: "Workspace Folder",
                severity: .ok,
                detail: config.projectDir
            ))
        } else {
            checks.append(PreflightCheck(
                id: "project",
                name: "Workspace Folder",
                severity: .warn,
                detail: "Not found: \(config.projectDir)"
            ))
        }

        // 8. Free disk space
        checks.append(PreflightCheck(
            id: "disk",
            name: "Free Disk Space",
            severity: hw.freeDiskGiB < 5.0 ? .warn : .ok,
            detail: String(format: "%.1f GiB available", hw.freeDiskGiB)
        ))

        return SystemSnapshot(hardware: hw, recommendation: rec, checks: checks)
    }

    public static func sysctlString(_ name: String) -> String? {
        runCapture("/usr/sbin/sysctl", args: ["-n", name])?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func sysctlInt(_ name: String) -> Int {
        guard let str = sysctlString(name) else { return 0 }
        return Int(str) ?? 0
    }

    public static func freeDiskSpaceGiB(at url: URL) -> Double {
        let path = FileManager.default.fileExists(atPath: url.path) ? url.path : NSHomeDirectory()
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let freeBytes = attrs[.systemFreeSize] as? UInt64
        else { return 0 }
        return Double(freeBytes) / (1024 * 1024 * 1024)
    }

    public static func processCommand(pid: Int32) -> String? {
        runCapture("/bin/ps", args: ["-p", String(pid), "-o", "comm="])?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func processRSSGiB(pid: Int32) -> Double? {
        guard let str = runCapture("/bin/ps", args: ["-p", String(pid), "-o", "rss="])?.trimmingCharacters(in: .whitespacesAndNewlines),
              let kb = Double(str)
        else { return nil }
        return kb / (1024.0 * 1024.0)
    }

    public static func listeningPIDs(port: Int) -> [Int32] {
        guard let out = runCapture("/usr/sbin/lsof", args: ["-tiTCP:\(port)", "-sTCP:LISTEN"]) else {
            return []
        }
        return out
            .split(whereSeparator: \.isNewline)
            .compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }

    private static func runCapture(_ executable: String, args: [String]) -> String? {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        guard (try? proc.run()) != nil else { return nil }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}
