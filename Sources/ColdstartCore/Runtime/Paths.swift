import Foundation

/// Single source of truth for all Coldstart runtime paths.
/// Zero hardcoded usernames or personal directories — everything resolves dynamically
/// from the active user's home directory, PATH, or explicit config overrides.
public struct RuntimePaths: Sendable, Equatable {
    public let homeDir: URL
    public let stateDir: URL
    public let binDir: URL
    public let logsDir: URL
    public let runDir: URL
    public let runtimeDir: URL
    public let modelsDir: URL
    public let llamaRepoDir: URL
    public let llamaServerBinary: URL
    public let llamaCLIBinary: URL
    public let claudeBinary: URL?
    public let cliBinary: URL

    public var configFile: URL { stateDir.appendingPathComponent("config.json") }
    public var serverLockFile: URL { runDir.appendingPathComponent("server.json") }
    public var serverLogFile: URL { logsDir.appendingPathComponent("llama-server.log") }
    public var eventsLogFile: URL { logsDir.appendingPathComponent("events.jsonl") }
    public var setupLogFile: URL { logsDir.appendingPathComponent("setup.log") }
    public var launchCommandFile: URL { runDir.appendingPathComponent("launch-session.command") }

    public init(
        homeDir: URL,
        stateDir: URL,
        modelsDir: URL,
        llamaRepoDir: URL,
        llamaServerBinary: URL,
        llamaCLIBinary: URL,
        claudeBinary: URL?,
        cliBinary: URL
    ) {
        self.homeDir = homeDir
        self.stateDir = stateDir
        self.binDir = stateDir.appendingPathComponent("bin", isDirectory: true)
        self.logsDir = stateDir.appendingPathComponent("logs", isDirectory: true)
        self.runDir = stateDir.appendingPathComponent("run", isDirectory: true)
        self.runtimeDir = stateDir.appendingPathComponent("runtime", isDirectory: true)
        self.modelsDir = modelsDir
        self.llamaRepoDir = llamaRepoDir
        self.llamaServerBinary = llamaServerBinary
        self.llamaCLIBinary = llamaCLIBinary
        self.claudeBinary = claudeBinary
        self.cliBinary = cliBinary
    }

    /// Resolves the model file path for a given quant, checking both Coldstart's managed
    /// models directory and standard ~/models/ so existing downloads are reused automatically.
    public func resolveModelFile(filename: String, explicitOverride: String? = nil) -> URL {
        let fm = FileManager.default
        if let override = explicitOverride, !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        let managed = modelsDir.appendingPathComponent(filename)
        if fm.fileExists(atPath: managed.path) {
            return managed
        }
        let legacyHomeModels = homeDir
            .appendingPathComponent("models/Muse-Glimmer-1.5-30B-GGUF", isDirectory: true)
            .appendingPathComponent(filename)
        if fm.fileExists(atPath: legacyHomeModels.path) {
            return legacyHomeModels
        }
        return managed
    }

    public func resolveActiveModelFile(for config: AppConfig) -> URL {
        let active = config.activeModel
        if let path = active.localPath, !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        if active.isMuseGlimmer {
            return resolveModelFile(filename: active.filename, explicitOverride: config.customModelPath)
        }
        let repoFolder = (active.repoID ?? "custom").replacingOccurrences(of: "/", with: "--")
        return stateDir
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(repoFolder, isDirectory: true)
            .appendingPathComponent(active.filename)
    }

    public func resolveVisionProjectorFile(for config: AppConfig) -> URL? {
        guard config.enableVision else { return nil }
        let active = config.activeModel
        if let mm = active.mmprojPath, !mm.isEmpty {
            return URL(fileURLWithPath: (mm as NSString).expandingTildeInPath)
        }
        if active.isMuseGlimmer {
            return resolveModelFile(filename: ModelCatalog.visionProjectorFilename)
        }
        return nil
    }

    public func customModelDestination(repoID: String?, filename: String) -> URL {
        let folder = (repoID ?? "custom").replacingOccurrences(of: "/", with: "--")
        return stateDir
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(filename)
    }

    public static func `default`(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> RuntimePaths {
        let state = home.appendingPathComponent(".coldstart", isDirectory: true)
        let runtime = state.appendingPathComponent("runtime", isDirectory: true)
        let managedLlamaRepo = runtime.appendingPathComponent("llama.cpp", isDirectory: true)
        let legacyLlamaRepo = home.appendingPathComponent("llama.cpp", isDirectory: true)
        let models = state.appendingPathComponent("models/Muse-Glimmer-1.5-30B-GGUF", isDirectory: true)

        let llamaServer = resolveExecutable(
            named: "llama-server",
            preferred: [
                managedLlamaRepo.appendingPathComponent("build/bin/llama-server"),
                legacyLlamaRepo.appendingPathComponent("build/bin/llama-server")
            ],
            environment: environment
        ) ?? managedLlamaRepo.appendingPathComponent("build/bin/llama-server")

        let llamaCLI = resolveExecutable(
            named: "llama-cli",
            preferred: [
                managedLlamaRepo.appendingPathComponent("build/bin/llama-cli"),
                legacyLlamaRepo.appendingPathComponent("build/bin/llama-cli")
            ],
            environment: environment
        ) ?? managedLlamaRepo.appendingPathComponent("build/bin/llama-cli")

        let claude = resolveExecutable(
            named: "claude",
            preferred: [
                URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
                URL(fileURLWithPath: "/usr/local/bin/claude"),
                home.appendingPathComponent(".local/bin/claude"),
                home.appendingPathComponent(".npm-global/bin/claude")
            ],
            environment: environment
        )

        let cli = state.appendingPathComponent("bin/coldstart")

        return RuntimePaths(
            homeDir: home,
            stateDir: state,
            modelsDir: models,
            llamaRepoDir: FileManager.default.fileExists(atPath: managedLlamaRepo.path) ? managedLlamaRepo : (FileManager.default.fileExists(atPath: legacyLlamaRepo.path) ? legacyLlamaRepo : managedLlamaRepo),
            llamaServerBinary: llamaServer,
            llamaCLIBinary: llamaCLI,
            claudeBinary: claude,
            cliBinary: cli
        )
    }

    public static func resolveExecutable(
        named name: String,
        preferred: [URL] = [],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let fm = FileManager.default
        for url in preferred {
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        var searchDirs: [String] = []
        if let pathEnv = environment["PATH"] {
            searchDirs.append(contentsOf: pathEnv.split(separator: ":").map(String.init))
        }
        searchDirs.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])

        for dir in searchDirs {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: runDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)
    }
}
