import Foundation
import CryptoKit
import Darwin

public struct AppConfig: Codable, Equatable, Sendable {
    public static let schemaVersion = 3

    public var version: Int
    public var quant: ModelQuant
    public var enableVision: Bool
    public var customModelPath: String?
    public var activeModelID: String
    public var models: [ModelEntry]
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
        activeModelID: String = ModelCatalog.defaultModelID,
        models: [ModelEntry]? = nil,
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
        self.activeModelID = activeModelID
        let initialModels = models ?? [ModelEntry.defaultMuse(quant: quant)]
        self.models = initialModels.isEmpty ? [ModelEntry.defaultMuse(quant: quant)] : initialModels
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? AppConfig.schemaVersion
        self.quant = try c.decodeIfPresent(ModelQuant.self, forKey: .quant) ?? .udQ4KXL
        self.enableVision = try c.decodeIfPresent(Bool.self, forKey: .enableVision) ?? false
        self.customModelPath = try c.decodeIfPresent(String.self, forKey: .customModelPath)
        self.activeModelID = try c.decodeIfPresent(String.self, forKey: .activeModelID) ?? ModelCatalog.defaultModelID
        let decodedModels = try c.decodeIfPresent([ModelEntry].self, forKey: .models)
        self.models = (decodedModels?.isEmpty == false ? decodedModels! : [ModelEntry.defaultMuse(quant: self.quant)])
        self.effort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .effort) ?? .medium
        self.contextSize = try c.decodeIfPresent(ContextSize.self, forKey: .contextSize) ?? .k128
        self.kvType = try c.decodeIfPresent(KVType.self, forKey: .kvType) ?? .q8_0
        self.batchSize = try c.decodeIfPresent(Int.self, forKey: .batchSize) ?? 2048
        self.ubatchSize = try c.decodeIfPresent(Int.self, forKey: .ubatchSize) ?? 512
        self.preserveReasoning = try c.decodeIfPresent(Bool.self, forKey: .preserveReasoning) ?? true
        self.projectDir = try c.decodeIfPresent(String.self, forKey: .projectDir) ?? NSHomeDirectory()
        let pins = try c.decodeIfPresent([String].self, forKey: .pinnedWorkspaces) ?? [self.projectDir]
        self.pinnedWorkspaces = pins.isEmpty ? [self.projectDir] : pins
        self.mode = try c.decodeIfPresent(LaunchMode.self, forKey: .mode) ?? .claude
        self.port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 8080
        self.modelAlias = try c.decodeIfPresent(String.self, forKey: .modelAlias) ?? ModelCatalog.defaultAlias
        self.cpuThreads = try c.decodeIfPresent(Int.self, forKey: .cpuThreads) ?? 4
        self.batchThreads = try c.decodeIfPresent(Int.self, forKey: .batchThreads) ?? 8
    }

    public var activeModel: ModelEntry {
        if let found = models.first(where: { $0.id == activeModelID }) {
            return found
        }
        return models.first ?? ModelEntry.defaultMuse(quant: quant)
    }

    public var effectiveAlias: String {
        activeModel.alias.isEmpty ? modelAlias : activeModel.alias
    }

    public mutating func upsertModel(_ entry: ModelEntry, setActive: Bool = true) {
        if let idx = models.firstIndex(where: { $0.id == entry.id }) {
            models[idx] = entry
        } else {
            models.append(entry)
        }
        if setActive {
            activeModelID = entry.id
            modelAlias = entry.alias
            customModelPath = entry.localPath
        }
    }

    public mutating func selectModel(id: String) -> Bool {
        guard let found = models.first(where: { $0.id == id || $0.alias.lowercased() == id.lowercased() }) else {
            return false
        }
        activeModelID = found.id
        modelAlias = found.alias
        customModelPath = found.localPath
        return true
    }

    public mutating func removeModel(id: String) -> ModelEntry? {
        guard let idx = models.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = models.remove(at: idx)
        if models.isEmpty {
            models = [ModelEntry.defaultMuse(quant: quant)]
        }
        if activeModelID == removed.id {
            let next = models[0]
            activeModelID = next.id
            modelAlias = next.alias
            customModelPath = next.localPath
        }
        return removed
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
        let active = activeModel
        let canonical = [
            active.id,
            active.filename,
            active.localPath ?? "",
            active.mmprojPath ?? "",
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
            effectiveAlias,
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
