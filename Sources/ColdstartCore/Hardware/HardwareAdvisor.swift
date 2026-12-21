import Foundation

public struct HardwareRecommendation: Equatable, Sendable {
    public let quant: ModelQuant
    public let enableVision: Bool
    public let contextSize: ContextSize
    public let kvType: KVType
    public let effort: ReasoningEffort
    public let batchSize: Int
    public let ubatchSize: Int
    public let cpuThreads: Int
    public let batchThreads: Int
    public let recommendMetalBoostMB: Int?
    public let estimatedDecodeTPS: Double
    public let tierLabel: String
    public let rationale: String
    public let warnings: [String]
}

/// Pure, deterministic hardware-aware auto-tuning engine.
/// Maps any Apple Silicon Mac's RAM tier, chip bandwidth, and core layout to the optimal
/// Muse Glimmer 1.5 quantization, vision toggle, KV precision, context window, and thread count.
public enum HardwareAdvisor {
    public static func recommend(for hw: HardwareProfile) -> HardwareRecommendation {
        let pThreads = max(2, min(hw.performanceCores, 8))
        let bThreads = max(pThreads, min(hw.totalCores, 12))
        var warnings: [String] = []

        if hw.totalRAMGiB < 15.0 {
            warnings.append("Less than 16 GB unified memory detected. Muse Glimmer 1.5 (30B) will heavily swap and run very slowly.")
        } else if hw.totalRAMGiB < 23.0 {
            warnings.append("16 GB unified memory is below the 24 GB comfortable floor for a 30B dense model. Using ultra-compact 2-bit quant without vision; close heavy apps.")
        }

        let quant: ModelQuant
        let enableVision: Bool
        let contextSize: ContextSize
        let kvType: KVType
        let effort: ReasoningEffort
        let batchSize: Int
        let boostMB: Int?
        let tierLabel: String
        let rationale: String

        if hw.totalRAMGiB >= 46.0 {
            // 48 GB / 64 GB / 128 GB Macs (M3/M4/M5 Pro, Max, Ultra)
            quant = .udQ4KXL
            enableVision = true
            contextSize = hw.totalRAMGiB >= 62.0 ? .k1024 : .k256
            kvType = .q8_0
            effort = .medium
            batchSize = 2048
            boostMB = nil
            tierLabel = "48 GB+ Workstation Tier"
            rationale = "Full QAT-aligned 4-bit weights (~14.6 GiB) + Vision projector (+3.6 GiB) + high-precision q8_0 KV cache with abundant headroom for IDEs, Docker, and up to 1M context."
        } else if hw.totalRAMGiB >= 30.0 {
            // 32 GB / 36 GB Macs
            quant = .udQ4KXL
            enableVision = true
            contextSize = .k128
            kvType = .q8_0
            effort = .medium
            batchSize = 2048
            boostMB = nil
            tierLabel = "32 GB Sweet-Spot Tier"
            rationale = "QAT-aligned 4-bit weights (~14.6 GiB) + Vision projector (+3.6 GiB) + 128K q8_0 KV cache (~0.8 GiB) fit cleanly inside 32 GB unified memory."
        } else if hw.totalRAMGiB >= 22.0 {
            // 24 GB Macs (e.g., M3/M4/M5 24 GB)
            quant = .udQ4KXL
            enableVision = false
            contextSize = .k128
            kvType = .q8_0
            effort = .medium
            batchSize = 2048
            boostMB = 20480
            tierLabel = "24 GB Tight-Fit Tier"
            rationale = "QAT-aligned 4-bit weights (~14.6 GiB) with vision disabled (--no-mmproj, saving 3.6 GiB) + 128K q8_0 KV cache (~0.8 GiB) fits in 24 GB without swapping."
        } else {
            // 16 GB Macs (emergency fallback)
            quant = .udQ2KXL
            enableVision = false
            contextSize = .k32
            kvType = .q4_0
            effort = .low
            batchSize = 1024
            boostMB = 13312
            tierLabel = "16 GB Emergency Tier"
            rationale = "Ultra-compact 2-bit quant (~11.6 GiB) with text-only mode and q4_0 KV cache to minimize swapping on 16 GB RAM."
        }

        let neededDisk = (enableVision ? quant.approxGiB + 3.6 : quant.approxGiB) + 4.0
        if hw.freeDiskGiB > 0 && hw.freeDiskGiB < neededDisk {
            warnings.append(String(format: "Low disk space: %.1f GiB free, recommend at least %.1f GiB free for model + build.", hw.freeDiskGiB, neededDisk))
        }

        // Empirical decode estimate: ~80% of memory bandwidth divided by model weight size in GB
        let weightGB = Double(quant.approxBytes) / 1_000_000_000.0
        let estTPS = max(2.0, (hw.estimatedBandwidthGBs * 0.80) / weightGB)

        return HardwareRecommendation(
            quant: quant,
            enableVision: enableVision,
            contextSize: contextSize,
            kvType: kvType,
            effort: effort,
            batchSize: batchSize,
            ubatchSize: 512,
            cpuThreads: pThreads,
            batchThreads: bThreads,
            recommendMetalBoostMB: boostMB,
            estimatedDecodeTPS: estTPS,
            tierLabel: tierLabel,
            rationale: rationale,
            warnings: warnings
        )
    }

    public static func defaultConfig(for hw: HardwareProfile, homeDir: String = NSHomeDirectory()) -> AppConfig {
        let rec = recommend(for: hw)
        return AppConfig(
            quant: rec.quant,
            enableVision: rec.enableVision,
            effort: rec.effort,
            contextSize: rec.contextSize,
            kvType: rec.kvType,
            batchSize: rec.batchSize,
            ubatchSize: rec.ubatchSize,
            preserveReasoning: rec.effort != .low,
            projectDir: homeDir,
            pinnedWorkspaces: [homeDir],
            mode: .claude,
            port: 8080,
            modelAlias: ModelCatalog.defaultAlias,
            cpuThreads: rec.cpuThreads,
            batchThreads: rec.batchThreads
        )
    }
}
