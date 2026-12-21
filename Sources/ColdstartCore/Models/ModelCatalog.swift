import Foundation

public enum ModelQuant: String, CaseIterable, Codable, Identifiable, Sendable {
    case udQ2KXL = "UD-Q2_K_XL"
    case udQ3KXL = "UD-Q3_K_XL"
    case udQ4KXL = "UD-Q4_K_XL"
    case udQ6KXL = "UD-Q6_K_XL"

    public var id: String { rawValue }

    public var filename: String {
        "Muse-Glimmer-1.5-30B-\(rawValue).gguf"
    }

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/main/\(filename)")!
    }

    /// Approximate size in bytes used for pre-download disk checks & RAM estimation when file is not yet on disk.
    public var approxBytes: UInt64 {
        switch self {
        case .udQ2KXL: return 12_440_000_000
        case .udQ3KXL: return 14_120_000_000
        case .udQ4KXL: return 15_686_273_120
        case .udQ6KXL: return 24_200_000_000
        }
    }

    public var approxGiB: Double {
        Double(approxBytes) / (1024.0 * 1024.0 * 1024.0)
    }

    public var summary: String {
        switch self {
        case .udQ2KXL: return "Ultra-compact 2-bit (~11.6 GiB) — emergency fit for 16 GB Macs"
        case .udQ3KXL: return "Compact 3-bit (~13.2 GiB) — extra multitasking headroom on 24 GB"
        case .udQ4KXL: return "QAT-aligned 4-bit (~14.6 GiB) — matches Meta's native INT4 quality"
        case .udQ6KXL: return "High-precision 6-bit (~22.5 GiB) — for 48 GB+ Pro/Max Macs"
        }
    }
}

public enum ModelCatalog {
    public static let repoID = "unsloth/Muse-Glimmer-1.5-30B-GGUF"
    public static let defaultAlias = "muse-glimmer-1.5"
    public static let llamaRepoURL = URL(string: "https://github.com/ggml-org/llama.cpp.git")!

    public static let visionProjectorFilename = "mmproj-Muse-Glimmer-1.5-30B-BF16.gguf"
    public static let visionProjectorURL = URL(string: "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/main/\(visionProjectorFilename)")!
    public static let visionProjectorApproxBytes: UInt64 = 3_850_000_000
}
