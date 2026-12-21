import Foundation
import AppKit
import ColdstartCore

@MainActor
final class LauncherViewModel: ObservableObject {
    @Published var config: AppConfig
    @Published var systemSnapshot: SystemSnapshot
    @Published var serverState: ServerState = .stopped
    @Published var liveMetrics: ServerMetricsSnapshot? = nil
    @Published var recentEvents: [TelemetryEvent] = []
    @Published var serverLogTail: [String] = []
    @Published var statusBanner: String? = nil
    @Published var hoveredPreset: Preset? = nil
    @Published var selectedTab: AppTab = .launcher
    @Published var showingAddModel: Bool = false
    @Published var huggingFaceInput: String = ""

    enum AppTab: String, CaseIterable, Identifiable {
        case launcher = "Launcher"
        case diagnostics = "Diagnostics"
        var id: String { rawValue }
    }

    let paths: RuntimePaths
    let store: ConfigStore
    let logger: TelemetryLogger
    let controller: ProcessController
    private var pollTask: Task<Void, Never>?
    private var lastConfigMTime: Date?

    init(paths: RuntimePaths = .default()) {
        self.paths = paths
        self.store = ConfigStore(fileURL: paths.configFile)
        self.logger = TelemetryLogger(eventsFile: paths.eventsLogFile)
        self.controller = ProcessController(paths: paths, logger: logger)

        let hw = HardwareProfile.detect(diskCheckURL: paths.stateDir)
        let loaded = store.load(fallback: { HardwareAdvisor.defaultConfig(for: hw, homeDir: paths.homeDir.path) })
        self.config = loaded
        self.lastConfigMTime = (try? FileManager.default.attributesOfItem(atPath: paths.configFile.path))?[.modificationDate] as? Date
        self.systemSnapshot = SystemProbe.runPreflight(paths: paths, config: loaded)

        startPolling()
    }

    deinit {
        pollTask?.cancel()
    }

    var memoryEstimate: MemoryEstimate {
        MemoryEstimator.estimate(for: config)
    }

    var contextOptions: [ContextSize] {
        var opts = ContextSize.options(forRAMGiB: systemSnapshot.hardware.totalRAMGiB)
        if !opts.contains(config.contextSize) {
            opts.append(config.contextSize)
            opts.sort { $0.rawValue < $1.rawValue }
        }
        return opts
    }

    var isServerRunning: Bool {
        if case .running = serverState { return true }
        return false
    }

    func selectPreset(_ preset: Preset) {
        config.apply(preset)
        persistConfig()
    }

    func applyHardwareRecommended() {
        let rec = systemSnapshot.recommendation
        config.quant = rec.quant
        config.enableVision = rec.enableVision
        config.contextSize = rec.contextSize
        config.kvType = rec.kvType
        config.effort = rec.effort
        config.batchSize = rec.batchSize
        config.cpuThreads = rec.cpuThreads
        config.batchThreads = rec.batchThreads
        persistConfig()
        statusBanner = "Applied optimal settings for \(systemSnapshot.hardware.chipName) (\(rec.tierLabel))"
    }

    func persistConfig() {
        do {
            try store.save(config)
            lastConfigMTime = (try? FileManager.default.attributesOfItem(atPath: paths.configFile.path))?[.modificationDate] as? Date
            systemSnapshot = SystemProbe.runPreflight(paths: paths, config: config)
        } catch {
            statusBanner = "Failed to save config: \(error.localizedDescription)"
        }
    }

    func chooseAndPinFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: config.projectDir)
        panel.prompt = "Select Workspace"
        if panel.runModal() == .OK, let url = panel.url {
            config.pinWorkspace(url.path)
            persistConfig()
        }
    }

    func selectWorkspace(_ path: String) {
        config.projectDir = path
        persistConfig()
    }

    func unpinWorkspace(_ path: String) {
        config.unpinWorkspace(path)
        persistConfig()
    }

    func boostMetalLimit() {
        let targetMB = systemSnapshot.recommendation.recommendMetalBoostMB ?? 20480
        let script = """
        do shell script "sysctl iogpu.wired_limit_mb=\(targetMB)" with administrator privileges
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        do {
            try proc.run()
            proc.waitUntilExit()
            Task {
                await refreshTelemetry()
                if systemSnapshot.hardware.metalWiredLimitMB >= targetMB {
                    await logger.log(event: "metal_boost", message: "Raised iogpu.wired_limit_mb to \(targetMB) MB")
                    statusBanner = "Metal GPU wired limit boosted to \(targetMB / 1024) GB (resets on reboot)"
                }
            }
        } catch {
            statusBanner = "Metal boost cancelled or failed"
        }
    }

    func stopServer() {
        Task {
            await controller.stop()
            await refreshTelemetry()
            statusBanner = "Stopped local llama-server and freed RAM"
        }
    }

    func selectModel(id: String) {
        if config.selectModel(id: id) {
            persistConfig()
            statusBanner = "Active model: \(config.activeModel.displayName)"
        }
    }

    func addModelFromHuggingFace() {
        let raw = huggingFaceInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            statusBanner = "Paste a Hugging Face URL or owner/repo first"
            return
        }
        do {
            _ = try ModelCatalog.parseSource(raw)
        } catch {
            statusBanner = error.localizedDescription
            return
        }
        let escaped = raw.replacingOccurrences(of: "'", with: "'\\''")
        showingAddModel = false
        huggingFaceInput = ""
        openInTerminal(arguments: "add '\(escaped)'", eventName: "gui_add_hf_model")
        statusBanner = "Downloading model in Terminal..."
    }

    func chooseLocalGGUF() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add GGUF Model"
        if panel.runModal() == .OK, let url = panel.url {
            guard url.pathExtension.lowercased() == "gguf" else {
                statusBanner = "Please select a .gguf model file"
                return
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64) ?? 0
            let names = ModelCatalog.deriveNames(from: url.lastPathComponent, repoID: nil)
            let entry = ModelEntry(
                id: names.id,
                displayName: names.displayName,
                alias: names.alias,
                filename: url.lastPathComponent,
                repoID: nil,
                downloadURL: nil,
                localPath: url.path,
                mmprojPath: nil,
                approxBytes: size,
                isMuseGlimmer: url.lastPathComponent.lowercased().contains("muse-glimmer")
            )
            config.upsertModel(entry, setActive: true)
            persistConfig()
            showingAddModel = false
            statusBanner = "Added local model: \(entry.displayName)"
        }
    }

    func runAutoSetupInTerminal() {
        openInTerminal(arguments: "setup", eventName: "gui_launch_setup")
        statusBanner = "Opened Terminal to run hardware-tuned auto-setup"
    }

    func launchInTerminal() {
        persistConfig()
        openInTerminal(arguments: "run", eventName: "gui_launch_terminal")
        statusBanner = "Launched \(config.mode.label) in Terminal"
    }

    private func openInTerminal(arguments: String, eventName: String) {
        do {
            try paths.ensureDirectories()
            let script = """
            #!/usr/bin/env bash
            exec "\(paths.cliBinary.path)" \(arguments)
            """
            try script.write(to: paths.launchCommandFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.launchCommandFile.path)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", "Terminal", paths.launchCommandFile.path]
            try proc.run()

            Task {
                await logger.log(
                    event: eventName,
                    message: "Launched Terminal from Coldstart.app",
                    metadata: ["args": arguments, "dir": config.projectDir, "fp": config.serverFingerprint]
                )
            }
        } catch {
            statusBanner = "Launch failed: \(error.localizedDescription)"
        }
    }

    func copyDiagnosticsToClipboard() {
        Task {
            let report = await DiagnosticsExporter.generateReport(
                paths: paths,
                config: config,
                controller: controller,
                logger: logger
            )
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            statusBanner = "Copied full diagnostic report to clipboard"
        }
    }

    func openLogsFolder() {
        try? paths.ensureDirectories()
        NSWorkspace.shared.open(paths.logsDir)
    }

    func refreshTelemetry() async {
        if let mtime = (try? FileManager.default.attributesOfItem(atPath: paths.configFile.path))?[.modificationDate] as? Date,
           lastConfigMTime != mtime {
            lastConfigMTime = mtime
            let reloaded = store.load(fallback: { self.config })
            if reloaded != config {
                config = reloaded
            }
        }

        systemSnapshot = SystemProbe.runPreflight(paths: paths, config: config)
        let state = await controller.currentState()
        serverState = state

        if case .running(let lease) = state {
            liveMetrics = await LlamaMetricsParser.fetchLive(port: lease.port, pid: lease.pid)
        } else {
            liveMetrics = nil
        }

        recentEvents = await logger.recentEvents(limit: 25)
        serverLogTail = TelemetryLogger.tailFile(paths.serverLogFile, maxLines: 50)
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshTelemetry()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}
