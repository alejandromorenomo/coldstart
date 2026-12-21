import Foundation

public enum Preset: String, CaseIterable, Codable, Identifiable, Sendable {
    case fast
    case balanced
    case deep
    case max

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fast: return "Fast"
        case .balanced: return "Balanced"
        case .deep: return "Deep"
        case .max: return "Max Context"
        }
    }

    public var subtitle: String {
        switch self {
        case .fast: return "Quickest edits & shell scripts"
        case .balanced: return "Daily coding sweet spot"
        case .deep: return "Hard architecture & debugging"
        case .max: return "Huge docs & multi-file context"
        }
    }

    public var spec: String {
        "\(effort.label) · \(contextSize.label) · \(kvType.shortLabel)"
    }

    public var effort: ReasoningEffort {
        switch self {
        case .fast: return .low
        case .balanced: return .medium
        case .deep: return .high
        case .max: return .medium
        }
    }

    public var contextSize: ContextSize {
        switch self {
        case .fast: return .k64
        case .balanced: return .k128
        case .deep: return .k128
        case .max: return .k256
        }
    }

    public var kvType: KVType {
        switch self {
        case .max: return .q4_0
        default: return .q8_0
        }
    }

    public var batchSize: Int {
        self == .fast ? 1024 : 2048
    }

    public var preserveReasoning: Bool {
        self != .fast
    }
}

public enum ReasoningEffort: String, CaseIterable, Codable, Identifiable, Sendable {
    case low
    case medium
    case high
    case xhigh

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "Max"
        }
    }
}

public enum ContextSize: Int, CaseIterable, Codable, Identifiable, Sendable {
    case k32 = 32768
    case k64 = 65536
    case k128 = 131072
    case k256 = 262144
    case k512 = 524288
    case k1024 = 1048576

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .k32: return "32K"
        case .k64: return "64K"
        case .k128: return "128K"
        case .k256: return "256K"
        case .k512: return "512K"
        case .k1024: return "1M"
        }
    }

    /// Context sizes shown in compact segmented pickers based on system RAM.
    public static func options(forRAMGiB ramGiB: Double) -> [ContextSize] {
        if ramGiB >= 46.0 {
            return [.k64, .k128, .k256, .k512, .k1024]
        } else if ramGiB >= 30.0 {
            return [.k64, .k128, .k256, .k512]
        } else {
            return [.k32, .k64, .k128, .k256]
        }
    }
}

public enum KVType: String, CaseIterable, Codable, Identifiable, Sendable {
    case q8_0
    case q4_0

    public var id: String { rawValue }

    public var shortLabel: String { rawValue }

    public var label: String {
        switch self {
        case .q8_0: return "q8_0 (Quality)"
        case .q4_0: return "q4_0 (Compact)"
        }
    }

    public var bytesPerElement: Double {
        switch self {
        case .q8_0: return 1.0625
        case .q4_0: return 0.5625
        }
    }
}

public enum LaunchMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude
    case cli
    case server

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .claude: return "Claude Code"
        case .cli: return "Direct Chat"
        case .server: return "API Server"
        }
    }

    public var detail: String {
        switch self {
        case .claude: return "Offline coding agent (Read / Edit / Bash / Grep)"
        case .cli: return "Instant direct chat with zero system-prompt wait"
        case .server: return "OpenAI & Anthropic local API on :8080 (T3 Code / OpenCode)"
        }
    }
}
