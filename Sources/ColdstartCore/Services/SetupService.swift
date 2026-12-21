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

        // Step 3: Save hardware-tuned config (preserving user's existing pinned workspaces & custom models)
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
        let museEntry = ModelEntry.defaultMuse(quant: quant)
        config.upsertModel(museEntry, setActive: true)
        try store.save(config)

        await logger.log(event: "setup_completed", message: "Coldstart setup complete", metadata: ["fp": config.serverFingerprint])
        output("\n[OK] Setup complete! Saved hardware-tuned config to \(paths.configFile.path)")
        return config
    }

    /// Adds ANY model from a Hugging Face URL (`blob` / `resolve` / repo page), `owner/repo[:quant]`, or local `.gguf` file.
    /// Automatically builds `llama.cpp` first if not installed yet, picks the best quant for your Mac's RAM when given a repo URL,
    /// downloads with resume + byte verification, registers it in `config.models`, and sets it active.
    public func addModel(
        source rawSource: String,
        quantOverride: String? = nil,
        enableVision: Bool? = nil,
        output: @Sendable (String) -> Void
    ) async throws -> ModelEntry {
        try paths.ensureDirectories()

        let hw = HardwareProfile.detect(diskCheckURL: paths.stateDir)
        let fm = FileManager.default
        let hasLlama = fm.isExecutableFile(atPath: paths.llamaServerBinary.path) && fm.isExecutableFile(atPath: paths.llamaCLIBinary.path)
        if !hasLlama {
            output("llama.cpp not installed yet — building with Metal first...")
            try buildLlamaCpp(cores: max(hw.totalCores, 4), output: output)
        }

        let spec = try ModelCatalog.parseSource(rawSource)
        let entry: ModelEntry

        switch spec {
        case .localFile(let fileURL):
            guard fm.fileExists(atPath: fileURL.path) else {
                throw SetupError.commandFailed(step: "Model file not found at \(fileURL.path)", status: 1)
            }
            let size = ((try? fm.attributesOfItem(atPath: fileURL.path))?[.size] as? UInt64) ?? 0
            let names = ModelCatalog.deriveNames(from: fileURL.lastPathComponent, repoID: nil)
            entry = ModelEntry(
                id: names.id,
                displayName: names.displayName,
                alias: names.alias,
                filename: fileURL.lastPathComponent,
                repoID: nil,
                downloadURL: nil,
                localPath: fileURL.path,
                mmprojPath: nil,
                approxBytes: size,
                isMuseGlimmer: fileURL.lastPathComponent.lowercased().contains("muse-glimmer")
            )
            output("[OK] Registered local GGUF: \(entry.displayName)")

        case let .directGGUF(repoID, filename, downloadURL):
            let dest = paths.customModelDestination(repoID: repoID, filename: filename)
            output("Source: \(downloadURL.absoluteString)")
            try await ensureDownloaded(
                url: downloadURL,
                destination: dest,
                approxBytes: 0,
                freeDiskGiB: hw.freeDiskGiB,
                output: output
            )
            let size = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? UInt64) ?? 0
            let names = ModelCatalog.deriveNames(from: filename, repoID: repoID)
            entry = ModelEntry(
                id: names.id,
                displayName: names.displayName,
                alias: names.alias,
                filename: filename,
                repoID: repoID,
                downloadURL: downloadURL.absoluteString,
                localPath: dest.path,
                mmprojPath: nil,
                approxBytes: size,
                isMuseGlimmer: filename.lowercased().contains("muse-glimmer")
            )

        case let .huggingFaceRepo(repoID, quantHint):
            let effectiveHint = quantOverride ?? quantHint
            output("Querying Hugging Face repo \(repoID) (tuning for \(String(format: "%.0f", hw.totalRAMGiB)) GiB RAM)...")
            let files = try await ModelCatalog.fetchRepoGGUFFiles(repoID: repoID)
            let selected = try ModelCatalog.selectBestGGUF(
                from: files,
                repoID: repoID,
                ramGiB: hw.totalRAMGiB,
                quantHint: effectiveHint
            )

            let modelURL = URL(string: "https://huggingface.co/\(repoID)/resolve/main/\(selected.model.path)")!
            let dest = paths.customModelDestination(repoID: repoID, filename: selected.model.filename)
            let gib = Double(selected.model.size) / (1024 * 1024 * 1024)
            output("Selected: \(selected.model.filename) (\(String(format: "%.2f", gib)) GiB)")

            try await ensureDownloaded(
                url: modelURL,
                destination: dest,
                approxBytes: selected.model.size,
                freeDiskGiB: hw.freeDiskGiB,
                output: output
            )

            var mmprojLocalPath: String? = nil
            let wantVision = enableVision ?? (hw.totalRAMGiB >= 30.0)
            if wantVision, let mm = selected.mmproj {
                let mmURL = URL(string: "https://huggingface.co/\(repoID)/resolve/main/\(mm.path)")!
                let mmDest = paths.customModelDestination(repoID: repoID, filename: mm.filename)
                output("Companion vision projector found: \(mm.filename)")
                try await ensureDownloaded(
                    url: mmURL,
                    destination: mmDest,
                    approxBytes: mm.size,
                    freeDiskGiB: SystemProbe.freeDiskSpaceGiB(at: paths.stateDir),
                    output: output
                )
                mmprojLocalPath = mmDest.path
            }

            let actualSize = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? UInt64) ?? selected.model.size
            let names = ModelCatalog.deriveNames(from: selected.model.filename, repoID: repoID)
            entry = ModelEntry(
                id: names.id,
                displayName: names.displayName,
                alias: names.alias,
                filename: selected.model.filename,
                repoID: repoID,
                downloadURL: modelURL.absoluteString,
                localPath: dest.path,
                mmprojPath: mmprojLocalPath,
                approxBytes: actualSize,
                isMuseGlimmer: selected.model.filename.lowercased().contains("muse-glimmer")
            )
        }

        var config = store.load(fallback: { HardwareAdvisor.defaultConfig(for: hw, homeDir: paths.homeDir.path) })
        config.upsertModel(entry, setActive: true)
        if entry.mmprojPath != nil {
            config.enableVision = true
        } else if !entry.isMuseGlimmer {
            config.enableVision = false
        }
        try store.save(config)

        await logger.log(
            event: "model_added",
            message: "Added and activated model \(entry.displayName)",
            metadata: ["id": entry.id, "repo": entry.repoID ?? "local", "bytes": "\(entry.approxBytes)"]
        )
        output("\n[OK] Active model switched to: \(entry.displayName) (\(entry.alias))")
        return entry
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
