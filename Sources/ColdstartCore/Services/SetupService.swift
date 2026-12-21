import Foundation

public enum SetupError: Error, LocalizedError {
    case missingTool(name: String, hint: String)
    case insufficientDiskSpace(availableGiB: Double, requiredGiB: Double)
    case commandFailed(step: String, status: Int32)
    case downloadVerificationFailed(file: String, expected: UInt64, actual: UInt64)

    public var errorDescription: String? {
        switch self {
        case let .missingTool(name, hint):
            return "Missing required build tool `\(name)`. \(hint)"
        case let .insufficientDiskSpace(avail, req):
            return String(format: "Not enough free disk space (%.1f GiB free, need at least %.1f GiB).", avail, req)
        case let .commandFailed(step, status):
            return "\(step) failed with exit code \(status)."
        case let .downloadVerificationFailed(file, expected, actual):
            return "Download size mismatch for \(file): expected \(expected) bytes, got \(actual) bytes. Re-run `coldstart setup` to resume."
        }
    }
}

public struct SetupOptions: Sendable {
    public let quantOverride: ModelQuant?
    public let visionOverride: Bool?
    public let rebuildLlama: Bool
    public let skipModelDownload: Bool

    public init(
        quantOverride: ModelQuant? = nil,
        visionOverride: Bool? = nil,
        rebuildLlama: Bool = false,
        skipModelDownload: Bool = false
    ) {
        self.quantOverride = quantOverride
        self.visionOverride = visionOverride
        self.rebuildLlama = rebuildLlama
        self.skipModelDownload = skipModelDownload
    }
}

/// Automated end-to-end provisioner:
/// 1. Detects Apple Silicon hardware & computes optimal Muse Glimmer 1.5 configuration.
/// 2. Builds `llama.cpp` HEAD with Metal if not already installed.
/// 3. Downloads matched Muse Glimmer 1.5 GGUF (and optional mmproj) with resume + byte verification.
/// 4. Persists hardware-tuned `config.json`.
public final class SetupService: Sendable {
    private let paths: RuntimePaths
    private let store: ConfigStore
    private let logger: TelemetryLogger

    public init(paths: RuntimePaths, store: ConfigStore, logger: TelemetryLogger) {
        self.paths = paths
        self.store = store
        self.logger = logger
    }

    public func run(options: SetupOptions = SetupOptions(), output: @Sendable (String) -> Void) async throws -> AppConfig {
        try paths.ensureDirectories()

        let hw = HardwareProfile.detect(diskCheckURL: paths.stateDir)
        let rec = HardwareAdvisor.recommend(for: hw)
        let quant = options.quantOverride ?? rec.quant
        let enableVision = options.visionOverride ?? rec.enableVision

        output("Detected Hardware: \(hw.chipName) · \(String(format: "%.0f", hw.totalRAMGiB)) GiB RAM · \(hw.performanceCores)P+\(hw.efficiencyCores)E cores · ~\(String(format: "%.0f", hw.estimatedBandwidthGBs)) GB/s")
        output("Hardware Tier:     \(rec.tierLabel)")
        output("Selected Model:    \(quant.filename) (~\(String(format: "%.1f", quant.approxGiB)) GiB) · Vision: \(enableVision ? "ON (+3.6 GiB)" : "OFF (--no-mmproj)")")
        output("Estimated Speed:   ~\(String(format: "%.0f", rec.estimatedDecodeTPS)) tok/s raw decode")
        output("Rationale:         \(rec.rationale)")
        for w in rec.warnings {
            output("[WARN] \(w)")
        }
        output("")

        await logger.log(
            event: "setup_started",
            message: "Starting hardware-tuned Coldstart setup",
            metadata: ["chip": hw.chipName, "ram_gib": String(format: "%.0f", hw.totalRAMGiB), "quant": quant.rawValue, "vision": "\(enableVision)"]
        )

        // Step 1: Ensure llama.cpp (llama-server & llama-cli) is built with Metal
        let fm = FileManager.default
        let hasLlama = fm.isExecutableFile(atPath: paths.llamaServerBinary.path) && fm.isExecutableFile(atPath: paths.llamaCLIBinary.path)
        if !hasLlama || options.rebuildLlama {
            try buildLlamaCpp(cores: max(hw.totalCores, 4), output: output)
        } else {
            output("[OK] llama.cpp already installed at \(paths.llamaServerBinary.path)")
        }

        // Step 2: Download model weights (reusing existing files if complete)
        if !options.skipModelDownload {
            let modelDest = paths.resolveModelFile(filename: quant.filename)
            try await ensureDownloaded(
                url: quant.downloadURL,
                destination: modelDest,
                approxBytes: quant.approxBytes,
                freeDiskGiB: hw.freeDiskGiB,
                output: output
            )

            if enableVision {
                let mmprojDest = paths.resolveModelFile(filename: ModelCatalog.visionProjectorFilename)
                try await ensureDownloaded(
                    url: ModelCatalog.visionProjectorURL,
                    destination: mmprojDest,
                    approxBytes: ModelCatalog.visionProjectorApproxBytes,
                    freeDiskGiB: SystemProbe.freeDiskSpaceGiB(at: paths.stateDir),
                    output: output
                )
            }
        }

        // Step 3: Save hardware-tuned config (preserving user's existing pinned workspaces if present)
        var config = store.load(fallback: { HardwareAdvisor.defaultConfig(for: hw, homeDir: paths.homeDir.path) })
        config.quant = quant
        config.enableVision = enableVision
        config.contextSize = rec.contextSize
        config.kvType = rec.kvType
        config.effort = rec.effort
        config.batchSize = rec.batchSize
        config.ubatchSize = rec.ubatchSize
        config.cpuThreads = rec.cpuThreads
        config.batchThreads = rec.batchThreads
        try store.save(config)

        await logger.log(event: "setup_completed", message: "Coldstart setup complete", metadata: ["fp": config.serverFingerprint])
        output("\n[OK] Setup complete! Saved hardware-tuned config to \(paths.configFile.path)")
        return config
    }

    private func buildLlamaCpp(cores: Int, output: @Sendable (String) -> Void) throws {
        guard let git = RuntimePaths.resolveExecutable(named: "git") else {
            throw SetupError.missingTool(name: "git", hint: "Run `xcode-select --install`.")
        }
        guard let cmake = RuntimePaths.resolveExecutable(named: "cmake") else {
            throw SetupError.missingTool(name: "cmake", hint: "Install with `brew install cmake` or download from cmake.org.")
        }

        let repoDir = paths.llamaRepoDir
        let buildDir = repoDir.appendingPathComponent("build", isDirectory: true)
        let fm = FileManager.default

        if !fm.fileExists(atPath: repoDir.appendingPathComponent(".git").path) {
            output("==> Cloning llama.cpp HEAD into \(repoDir.path)...")
            try fm.createDirectory(at: repoDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            let code = runStreaming(git, args: ["clone", "--depth", "1", ModelCatalog.llamaRepoURL.absoluteString, repoDir.path])
            guard code == 0 else { throw SetupError.commandFailed(step: "git clone llama.cpp", status: code) }
        } else {
            output("==> Updating llama.cpp HEAD in \(repoDir.path)...")
            _ = runStreaming(git, args: ["-C", repoDir.path, "pull", "--ff-only"])
        }

        output("==> Configuring llama.cpp with Metal + Apple Silicon native optimizations...")
        let cfgCode = runStreaming(cmake, args: [
            "-S", repoDir.path,
            "-B", buildDir.path,
            "-DGGML_METAL=ON",
            "-DCMAKE_BUILD_TYPE=Release",
            "-DLLAMA_BUILD_TESTS=OFF"
        ])
        guard cfgCode == 0 else { throw SetupError.commandFailed(step: "cmake configure llama.cpp", status: cfgCode) }

        output("==> Compiling llama-server & llama-cli across \(cores) cores...")
        let buildCode = runStreaming(cmake, args: [
            "--build", buildDir.path,
            "--target", "llama-cli", "llama-server",
            "-j", String(cores)
        ])
        guard buildCode == 0 else { throw SetupError.commandFailed(step: "cmake build llama.cpp", status: buildCode) }
        output("[OK] Built llama-server & llama-cli with Metal.")
    }

    private func ensureDownloaded(
        url: URL,
        destination: URL,
        approxBytes: UInt64,
        freeDiskGiB: Double,
        output: @Sendable (String) -> Void
    ) async throws {
        let fm = FileManager.default
        let expectedRemoteBytes = await fetchRemoteContentLength(url: url)

        if let attrs = try? fm.attributesOfItem(atPath: destination.path),
           let localSize = attrs[.size] as? UInt64 {
            if let remote = expectedRemoteBytes, localSize == remote {
                output("[OK] \(destination.lastPathComponent) already downloaded & verified (\(localSize) bytes)")
                return
            } else if expectedRemoteBytes == nil && localSize >= UInt64(Double(approxBytes) * 0.95) {
                output("[OK] \(destination.lastPathComponent) already present (\(localSize) bytes; offline mode)")
                return
            }
        }

        let targetBytes = expectedRemoteBytes ?? approxBytes
        let existingBytes = ((try? fm.attributesOfItem(atPath: destination.path))?[.size] as? UInt64) ?? 0
        let remainingGiB = Double(targetBytes > existingBytes ? (targetBytes - existingBytes) : 0) / (1024 * 1024 * 1024)
        if freeDiskGiB > 0 && freeDiskGiB < remainingGiB + 2.0 {
            throw SetupError.insufficientDiskSpace(availableGiB: freeDiskGiB, requiredGiB: remainingGiB + 2.0)
        }

        guard let curl = RuntimePaths.resolveExecutable(named: "curl") else {
            throw SetupError.missingTool(name: "curl", hint: "macOS system curl was not found.")
        }

        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        output("==> Downloading \(destination.lastPathComponent) (resumable)...")
        let code = runStreaming(curl, args: ["-fL", "-C", "-", "-o", destination.path, url.absoluteString])
        guard code == 0 else { throw SetupError.commandFailed(step: "Download \(destination.lastPathComponent)", status: code) }

        if let expected = expectedRemoteBytes,
           let attrs = try? fm.attributesOfItem(atPath: destination.path),
           let actual = attrs[.size] as? UInt64,
           actual != expected {
            throw SetupError.downloadVerificationFailed(file: destination.lastPathComponent, expected: expected, actual: actual)
        }
        output("[OK] Verified \(destination.lastPathComponent)")
    }

    private func fetchRemoteContentLength(url: URL) async -> UInt64? {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 10
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<400).contains(http.statusCode)
        else { return nil }
        if http.expectedContentLength > 0 {
            return UInt64(http.expectedContentLength)
        }
        return nil
    }

    private func runStreaming(_ executable: URL, args: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        proc.standardInput = FileHandle.standardInput
        proc.standardOutput = FileHandle.standardOutput
        proc.standardError = FileHandle.standardError
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return 1
        }
    }
}
