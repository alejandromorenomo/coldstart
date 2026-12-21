import Foundation
import CryptoKit
import Darwin

public struct AppConfig: Codable, Equatable, Sendable {
    public static let schemaVersion = 2

    public var version: Int
    public var quant: ModelQuant
    public var enableVision: Bool
    public var customModelPath: String?
    public var effort: ReasoningEffort
    public var contextSize: ContextSize
    public var kvType: KVType
    public var batchSize: Int
    public var ubatchSize: Int
    public var preserveReasoning: Bool
    public var projectDir: String
    public var pinnedWorkspaces: [String]
    public var mode: LaunchMode
    public var port: Int
    public var modelAlias: String
    public var cpuThreads: Int
    public var batchThreads: Int

    public init(
        version: Int = AppConfig.schemaVersion,
        quant: ModelQuant = .udQ4KXL,
        enableVision: Bool = false,
        customModelPath: String? = nil,
        effort: ReasoningEffort = .medium,
        contextSize: ContextSize = .k128,
        kvType: KVType = .q8_0,
        batchSize: Int = 2048,
        ubatchSize: Int = 512,
        preserveReasoning: Bool = true,
        projectDir: String = NSHomeDirectory(),
        pinnedWorkspaces: [String] = [NSHomeDirectory()],
        mode: LaunchMode = .claude,
        port: Int = 8080,
        modelAlias: String = ModelCatalog.defaultAlias,
        cpuThreads: Int = 4,
        batchThreads: Int = 8
    ) {
        self.version = version
        self.quant = quant
        self.enableVision = enableVision
        self.customModelPath = customModelPath
        self.effort = effort
        self.contextSize = contextSize
        self.kvType = kvType
        self.batchSize = batchSize
        self.ubatchSize = ubatchSize
        self.preserveReasoning = preserveReasoning
        self.projectDir = projectDir
        self.pinnedWorkspaces = pinnedWorkspaces.isEmpty ? [projectDir] : pinnedWorkspaces
        self.mode = mode
        self.port = port
        self.modelAlias = modelAlias
        self.cpuThreads = cpuThreads
        self.batchThreads = batchThreads
    }

    public var matchingPreset: Preset? {
        Preset.allCases.first {
            $0.effort == effort &&
            $0.contextSize == contextSize &&
            $0.kvType == kvType &&
            $0.preserveReasoning == preserveReasoning
        }
    }

    public mutating func apply(_ preset: Preset) {
        self.effort = preset.effort
        self.contextSize = preset.contextSize
        self.kvType = preset.kvType
        self.batchSize = preset.batchSize
        self.preserveReasoning = preset.preserveReasoning
    }

    public mutating func pinWorkspace(_ path: String) {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        if !pinnedWorkspaces.contains(normalized) {
            pinnedWorkspaces.append(normalized)
        }
        projectDir = normalized
    }

    public mutating func unpinWorkspace(_ path: String) {
        pinnedWorkspaces.removeAll { $0 == path }
        if pinnedWorkspaces.isEmpty {
            pinnedWorkspaces = [NSHomeDirectory()]
        }
        if projectDir == path {
            projectDir = pinnedWorkspaces[0]
        }
    }

    /// Stable hash of all parameters that affect the running llama-server process.
    public var serverFingerprint: String {
        let canonical = [
            quant.rawValue,
            String(enableVision),
            customModelPath ?? "",
            effort.rawValue,
            String(contextSize.rawValue),
            kvType.rawValue,
            String(batchSize),
            String(ubatchSize),
            String(preserveReasoning),
            String(port),
            modelAlias,
            String(cpuThreads),
            String(batchThreads)
        ].joined(separator: "|")
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// Thread-safe, kernel-atomic JSON config store backed by POSIX `rename(2)`.
public final class ConfigStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load(fallback: () -> AppConfig = { AppConfig() }) -> AppConfig {
        guard let data = try? Data(contentsOf: fileURL) else {
            return fallback()
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(AppConfig.self, from: data)) ?? fallback()
    }

    public func save(_ config: AppConfig) throws {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)

        let tmpURL = dir.appendingPathComponent(".config.\(UUID().uuidString).tmp")
        try data.write(to: tmpURL)
        if Darwin.rename(tmpURL.path, fileURL.path) != 0 {
            let err = POSIXErrorCode(rawValue: errno) ?? .EIO
            try? fm.removeItem(at: tmpURL)
            throw POSIXError(err)
        }
    }
}
