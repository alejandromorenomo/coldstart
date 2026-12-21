import Foundation
import Darwin
import ColdstartCore

private var activeServerPID: Int32 = 0
private var shouldKeepServerAlive: Bool = false

private func handleSignal(_ sig: Int32) {
    if !shouldKeepServerAlive && activeServerPID > 1 {
        _ = Darwin.kill(activeServerPID, SIGTERM)
    }
    _exit(128 + sig)
}

private func installSignalHandlers() {
    signal(SIGINT, handleSignal)
    signal(SIGTERM, handleSignal)
    signal(SIGHUP, handleSignal)
}

@main
struct ColdstartCLI {
    static func main() async {
        installSignalHandlers()

        let paths = RuntimePaths.default()
        let store = ConfigStore(fileURL: paths.configFile)
        let logger = TelemetryLogger(eventsFile: paths.eventsLogFile)
        let controller = ProcessController(paths: paths, logger: logger)

        var args = Array(CommandLine.arguments.dropFirst())
        if args.isEmpty {
            printUsage()
            exit(0)
        }

        let cmd = args.removeFirst()

        switch cmd {
        case "-h", "--help", "help":
            printUsage()

        case "hardware":
            let hw = HardwareProfile.detect(diskCheckURL: paths.stateDir)
            let rec = HardwareAdvisor.recommend(for: hw)
            print("Coldstart Hardware Auto-Tuning")
            print(String(repeating: "─", count: 72))
            print("Chip:               \(hw.chipName) (\(hw.performanceCores)P + \(hw.efficiencyCores)E cores)")
            print(String(format: "Unified Memory:     %.1f GiB (Metal wired limit: %@)", hw.totalRAMGiB, hw.metalWiredLimitMB > 0 ? "\(hw.metalWiredLimitMB) MB" : "default"))
            print(String(format: "Est. Bandwidth:     %.1f GB/s", hw.estimatedBandwidthGBs))
            print(String(format: "Free Disk Space:    %.1f GiB", hw.freeDiskGiB))
            print("")
            print("Recommended Tier:   \(rec.tierLabel)")
            print("Quantization:       \(rec.quant.rawValue) (\(rec.quant.summary))")
            print("Vision Projector:   \(rec.enableVision ? "Enabled (mmproj +3.6 GiB)" : "Disabled (--no-mmproj to save 3.6 GiB)")")
            print("Default Context:    \(rec.contextSize.label) · KV: \(rec.kvType.rawValue) · Effort: \(rec.effort.rawValue)")
            print("Threads:            -t \(rec.cpuThreads) -tb \(rec.batchThreads)")
            print(String(format: "Est. Decode Speed:  ~%.0f tok/s (raw) · ~%.0f–%.0f tok/s (w/ DFlash-2)", rec.estimatedDecodeTPS, rec.estimatedDecodeTPS * 1.5, rec.estimatedDecodeTPS * 1.8))
            print("Rationale:          \(rec.rationale)")
            if let boost = rec.recommendMetalBoostMB {
                print("Optional Boost:     sudo sysctl iogpu.wired_limit_mb=\(boost)")
            }
            for w in rec.warnings {
                print("\u{001B}[33m[WARN]\u{001B}[0m \(w)")
            }

        case "add":
            guard !args.isEmpty else {
                fputs("Usage: coldstart add <huggingface-url | owner/repo[:quant] | /path/to/model.gguf> [--quant Q4_K_M] [--vision|--no-vision]\n", stderr)
                exit(1)
            }
            let source = args.removeFirst()
            var quantOverride: String? = nil
            var visionOverride: Bool? = nil
            var i = 0
            while i < args.count {
                switch args[i] {
                case "--quant":
                    i += 1
                    if i < args.count { quantOverride = args[i] }
                case "--vision":
                    visionOverride = true
                case "--no-vision":
                    visionOverride = false
                default:
                    break
                }
                i += 1
            }
            let setup = SetupService(paths: paths, store: store, logger: logger)
            do {
                _ = try await setup.addModel(source: source, quantOverride: quantOverride, enableVision: visionOverride, output: { print($0) })
            } catch {
                fputs("\u{001B}[31mFailed to add model:\u{001B}[0m \(error.localizedDescription)\n", stderr)
                exit(1)
            }

        case "models":
            let config = loadOrAutoConfig(store: store, paths: paths)
            print("Installed / Configured Models")
            print(String(repeating: "─", count: 72))
            for m in config.models {
                let marker = (m.id == config.activeModel.id) ? "\u{001B}[32m●\u{001B}[0m" : " "
                var probeCfg = config
                _ = probeCfg.selectModel(id: m.id)
                let fileURL = paths.resolveActiveModelFile(for: probeCfg)
                let exists = FileManager.default.fileExists(atPath: fileURL.path)
                let sizeGiB = Double(m.approxBytes) / (1024 * 1024 * 1024)
                let status = exists ? String(format: "%.2f GiB", sizeGiB) : "not downloaded"
                print(" \(marker) \(m.displayName)  [\(m.id)]  (\(status))")
            }

        case "use":
            guard let target = args.first else {
                fputs("Usage: coldstart use <model-id>\n", stderr)
                exit(1)
            }
            var config = loadOrAutoConfig(store: store, paths: paths)
            guard config.selectModel(id: target) else {
                fputs("Model '\(target)' not found. Run `coldstart models` to list available models.\n", stderr)
                exit(1)
            }
            try? store.save(config)
            print("Active model set to: \(config.activeModel.displayName) (\(config.effectiveAlias))")

        case "remove":
            guard let target = args.first else {
                fputs("Usage: coldstart remove <model-id> [--delete-file]\n", stderr)
                exit(1)
            }
            let deleteFile = args.contains("--delete-file")
            var config = loadOrAutoConfig(store: store, paths: paths)
            var tmpCfg = config
            let fileToDelete: URL? = tmpCfg.selectModel(id: target) ? paths.resolveActiveModelFile(for: tmpCfg) : nil
            guard let removed = config.removeModel(id: target) else {
                fputs("Model '\(target)' not found.\n", stderr)
                exit(1)
            }
            try? store.save(config)
            if deleteFile, let url = fileToDelete, FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
                print("Removed '\(removed.displayName)' and deleted \(url.path).")
            } else {
                print("Removed '\(removed.displayName)' from registry. Active model: \(config.activeModel.displayName)")
            }

        case "setup":
            var quantOverride: ModelQuant? = nil
            var visionOverride: Bool? = nil
            var rebuildLlama = false
            var skipModel = false

            var i = 0
            while i < args.count {
                switch args[i] {
                case "--quant":
                    i += 1
                    if i < args.count { quantOverride = ModelQuant(rawValue: args[i]) }
                case "--vision":
                    visionOverride = true
                case "--no-vision":
                    visionOverride = false
                case "--rebuild-llama":
                    rebuildLlama = true
                case "--skip-model":
                    skipModel = true
                default:
                    break
                }
                i += 1
            }

            let setup = SetupService(paths: paths, store: store, logger: logger)
            do {
                _ = try await setup.run(
                    options: SetupOptions(
                        quantOverride: quantOverride,
                        visionOverride: visionOverride,
                        rebuildLlama: rebuildLlama,
                        skipModelDownload: skipModel
                    ),
                    output: { print($0) }
                )
            } catch {
                fputs("\u{001B}[31mSetup failed:\u{001B}[0m \(error.localizedDescription)\n", stderr)
                exit(1)
            }

        case "doctor":
            let config = loadOrAutoConfig(store: store, paths: paths)
            let report = SystemProbe.runPreflight(paths: paths, config: config)
            print("Coldstart Preflight Doctor — \(report.hardware.chipName) (\(String(format: "%.0f", report.hardware.totalRAMGiB)) GiB RAM)")
            print(String(repeating: "─", count: 72))
            for check in report.checks {
                let badge: String
                switch check.severity {
                case .ok: badge = "\u{001B}[32m[OK]\u{001B}[0m  "
                case .warn: badge = "\u{001B}[33m[WARN]\u{001B}[0m"
                case .fail: badge = "\u{001B}[31m[FAIL]\u{001B}[0m"
                }
                print("\(badge) \(check.name): \(check.detail)")
            }
            exit(report.hasFailures ? 1 : 0)

        case "status":
            let state = await controller.currentState()
            switch state {
            case .stopped:
                print("Status: stopped")
            case .starting:
                print("Status: starting")
            case .failed(let msg):
                print("Status: failed — \(msg)")
            case .running(let lease):
                print("Status: running (PID \(lease.pid), port \(lease.port), config \(lease.configFingerprint))")
                if let snap = await LlamaMetricsParser.fetchLive(port: lease.port, pid: lease.pid) {
                    print("  Health:   OK")
                    print(String(format: "  Prefill:  %.1f tok/s (%.0f tokens total)", snap.promptTokensPerSecond, snap.promptTokensTotal))
                    print(String(format: "  Decode:   %.1f tok/s (%.0f tokens total)", snap.predictedTokensPerSecond, snap.predictedTokensTotal))
                    if let rss = snap.rssGiB {
                        print(String(format: "  Memory:   %.2f GiB RSS", rss))
                    }
                    if let kv = snap.kvCacheUsageRatio {
                        print(String(format: "  KV Cache: %.1f%% used", kv * 100.0))
                    }
                } else {
                    print("  Health:   not yet responding")
                }
            }

        case "stop":
            await controller.stop()
            print("Stopped local llama-server.")

        case "diag":
            let config = loadOrAutoConfig(store: store, paths: paths)
            let report = await DiagnosticsExporter.generateReport(
                paths: paths,
                config: config,
                controller: controller,
                logger: logger
            )
            print(report)

        case "logs":
            let lines = TelemetryLogger.tailFile(paths.serverLogFile, maxLines: 60)
            if lines.isEmpty {
                print("No server logs yet at \(paths.serverLogFile.path)")
            } else {
                print(lines.joined(separator: "\n"))
            }

        case "run", "fast", "balanced", "deep", "max", "server", "raw", "cli", "claude":
            var config = loadOrAutoConfig(store: store, paths: paths)
            var forceRestart = false
            var keepAlive = false

            if let preset = Preset(rawValue: cmd) {
                config.apply(preset)
            } else if cmd == "server" {
                config.mode = .server
            } else if cmd == "raw" || cmd == "cli" {
                config.mode = .cli
            } else if cmd == "claude" {
                config.mode = .claude
            }

            var idx = 0
            while idx < args.count {
                let arg = args[idx]
                switch arg {
                case "--profile":
                    idx += 1
                    if idx < args.count, let p = Preset(rawValue: args[idx]) { config.apply(p) }
                case "--mode":
                    idx += 1
                    if idx < args.count, let m = LaunchMode(rawValue: args[idx]) { config.mode = m }
                case "--dir":
                    idx += 1
                    if idx < args.count { config.projectDir = URL(fileURLWithPath: args[idx]).standardizedFileURL.path }
                case "--restart":
                    forceRestart = true
                case "--keep-alive":
                    keepAlive = true
                default:
                    if FileManager.default.fileExists(atPath: arg) {
                        config.projectDir = URL(fileURLWithPath: arg).standardizedFileURL.path
                    }
                }
                idx += 1
            }

            shouldKeepServerAlive = keepAlive
            try? store.save(config)
            await runSession(config: config, paths: paths, controller: controller, logger: logger, forceRestart: forceRestart, keepAlive: keepAlive)

        default:
            fputs("Unknown command: \(cmd)\n", stderr)
            printUsage()
            exit(1)
        }
    }

    static func loadOrAutoConfig(store: ConfigStore, paths: RuntimePaths) -> AppConfig {
        store.load(fallback: {
            let hw = HardwareProfile.detect(diskCheckURL: paths.stateDir)
            return HardwareAdvisor.defaultConfig(for: hw, homeDir: paths.homeDir.path)
        })
    }

    static func runSession(
        config: AppConfig,
        paths: RuntimePaths,
        controller: ProcessController,
        logger: TelemetryLogger,
        forceRestart: Bool,
        keepAlive: Bool
    ) async {
        print("\u{001B}[2J\u{001B}[H", terminator: "")
        let folderName = URL(fileURLWithPath: config.projectDir).lastPathComponent
        print("\u{001B}]0;Coldstart · \(folderName) · \(config.matchingPreset?.title ?? "Custom") (\(config.contextSize.label))\u{0007}", terminator: "")
        fflush(stdout)

        let preflight = SystemProbe.runPreflight(paths: paths, config: config)
        if preflight.hasFailures {
            print("\u{001B}[31mPreflight check failed:\u{001B}[0m")
            for check in preflight.checks where check.severity == .fail {
                print("  • \(check.name): \(check.detail)")
            }
            print("\nRun `coldstart setup` to download the model and build llama.cpp automatically.")
            await logger.log(level: "error", event: "preflight_failed", message: "Aborting session launch due to preflight failure")
            exit(1)
        }

        let est = MemoryEstimator.estimate(for: config)
        let presetLabel = config.matchingPreset?.title ?? "Custom"
        print("\u{001B}[1mCOLDSTART\u{001B}[0m \u{001B}[31m●\u{001B}[0m \(config.activeModel.displayName) · \(preflight.hardware.chipName) · Offline")
        print("\u{001B}[2mPreset: \(presetLabel) | Effort: \(config.effort.rawValue) | Context: \(config.contextSize.label) | KV: \(config.kvType.rawValue) | Est RAM: \(String(format: "%.1f", est.totalGiB)) GiB\u{001B}[0m")
        print("")

        if config.mode == .cli {
            await logger.log(event: "session_started", message: "Launching direct llama-cli chat", metadata: ["dir": config.projectDir])
            let spec = ServerCommandBuilder.buildDirectCLISpec(config: config, paths: paths)
            let code = runForegroundProcess(spec)
            await logger.log(event: "session_ended", message: "Direct llama-cli chat exited", metadata: ["exit_code": "\(code)"])
            exit(code)
        }

        let spinner = ["|", "/", "-", "\\"]

        let lease: ServerLease
        do {
            lease = try await controller.ensureRunning(
                config: config,
                forceRestart: forceRestart,
                timeoutSeconds: 90,
                onProgress: { elapsed in
                    let ch = spinner[elapsed % spinner.count]
                    let modelGiB = max(Double(config.activeModel.approxBytes) / (1024 * 1024 * 1024), 1.0)
                    print("\r\u{001B}[36m\(ch)\u{001B}[0m Loading \(String(format: "%.1f", modelGiB)) GiB into unified memory... (\(elapsed)s)", terminator: "")
                    fflush(stdout)
                }
            )
            activeServerPID = lease.pid
            print("\r\u{001B}[32m● Model ready\u{001B}[0m (PID \(lease.pid) · http://127.0.0.1:\(lease.port) · KV prefix cache active)          ")
        } catch {
            print("\n\u{001B}[31mFailed to start llama-server:\u{001B}[0m\n\(error.localizedDescription)")
            print("\nRun `coldstart diag` or open Diagnostics in Coldstart.app for full details.")
            exit(1)
        }

        if config.mode == .server {
            print("\nAPI endpoints live (100% offline):")
            print("  OpenAI API:     http://127.0.0.1:\(config.port)/v1")
            print("  Anthropic API:  http://127.0.0.1:\(config.port)")
            print("  Metrics:        http://127.0.0.1:\(config.port)/metrics")
            print("  Model ID:       \(config.effectiveAlias)\n")
            print("\u{001B}[2mStreaming llama-server.log (Ctrl+C to stop server cleanly)...\u{001B}[0m\n")
            let tailSpec = ProcessSpec(
                executable: URL(fileURLWithPath: "/usr/bin/tail"),
                arguments: ["-n", "25", "-f", paths.serverLogFile.path]
            )
            _ = runForegroundProcess(tailSpec)
            if !keepAlive {
                await controller.stop()
                activeServerPID = 0
            }
            exit(0)
        }

        let claudeSpec: ProcessSpec
        do {
            claudeSpec = try HarnessBuilder.buildClaudeSpec(config: config, paths: paths)
        } catch {
            print("\n\u{001B}[31m\(error.localizedDescription)\u{001B}[0m")
            if !keepAlive {
                await controller.stop()
                activeServerPID = 0
            }
            exit(1)
        }

        print("\u{001B}[2mWorkspace: \(config.projectDir) · Attribution header disabled (KV cache preserved)\u{001B}[0m\n")
        await logger.log(event: "session_started", message: "Launching offline Claude Code", metadata: ["dir": config.projectDir, "pid": "\(lease.pid)"])

        let exitCode = runForegroundProcess(claudeSpec)
        await logger.log(event: "session_ended", message: "Claude Code exited", metadata: ["exit_code": "\(exitCode)"])

        if !keepAlive {
            print("\n\u{001B}[2mShutting down local llama-server (PID \(lease.pid)) to free RAM...\u{001B}[0m")
            await controller.stop()
            activeServerPID = 0
        }

        exit(exitCode)
    }

    static func runForegroundProcess(_ spec: ProcessSpec) -> Int32 {
        let proc = Process()
        proc.executableURL = spec.executable
        proc.arguments = spec.arguments
        if !spec.environment.isEmpty {
            proc.environment = spec.environment
        }
        if let dir = spec.workingDirectory, FileManager.default.fileExists(atPath: dir.path) {
            proc.currentDirectoryURL = dir
        }
        proc.standardInput = FileHandle.standardInput
        proc.standardOutput = FileHandle.standardOutput
        proc.standardError = FileHandle.standardError

        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            fputs("Failed to launch \(spec.executable.path): \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func printUsage() {
        print("""
        coldstart — Bare-metal offline AI coding workstation for Apple Silicon

        Usage:
          coldstart setup [--quant UD-Q4_K_XL] [--vision|--no-vision] [--rebuild-llama]
          coldstart add <hf-url | owner/repo[:quant] | /path/to/model.gguf> [--quant Q4_K_M] [--vision]
          coldstart models      List installed/configured models
          coldstart use <id>    Switch active model
          coldstart remove <id> [--delete-file]
          coldstart hardware    Show detected Apple Silicon specs & recommended setup
          coldstart run [--profile fast|balanced|deep|max] [--mode claude|cli|server] [--dir PATH] [--restart] [--keep-alive]
          coldstart fast|balanced|deep|max [PATH]
          coldstart server|raw|claude [PATH]
          coldstart status      Show live server metrics (tok/s, RSS, KV cache)
          coldstart doctor      Run preflight hardware & binary health checks
          coldstart stop        Gracefully stop managed llama-server
          coldstart logs        Show recent llama-server logs
          coldstart diag        Print full diagnostic report
        """)
    }
}
