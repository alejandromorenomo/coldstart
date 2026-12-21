import Foundation

/// Memory footprint estimator for Muse Glimmer 1.5 (exact hybrid 39-SWA + 13-Global math)
/// and arbitrary Hugging Face / local GGUF models (actual file size + conservative GQA KV model).
public struct MemoryEstimate: Equatable, Sendable {
    public let weightsGiB: Double
    public let visionGiB: Double
    public let swaCacheGiB: Double
    public let globalCacheGiB: Double
    public let runtimeOverheadGiB: Double

    public var totalGiB: Double {
        weightsGiB + visionGiB + swaCacheGiB + globalCacheGiB + runtimeOverheadGiB
    }
}

public enum MemoryEstimator {
    public static let globalLayers = 13
    public static let swaLayers = 39
    public static let swaWindowTokens = 2048
    public static let kvHeads = 2
    public static let headDim = 128

    public static func estimate(for config: AppConfig, actualModelBytes: UInt64? = nil) -> MemoryEstimate {
        let gib = 1024.0 * 1024.0 * 1024.0
        let active = config.activeModel

        let modelBytes: UInt64
        if let actual = actualModelBytes, actual > 0 {
            modelBytes = actual
        } else if active.approxBytes > 0 {
            modelBytes = active.approxBytes
        } else {
            modelBytes = config.quant.approxBytes
        }

        let weightsGiB = Double(modelBytes) / gib
        let visionGiB = config.enableVision ? Double(ModelCatalog.visionProjectorApproxBytes) / gib : 0.0

        let swaGiB: Double
        let globalGiB: Double

        if active.isMuseGlimmer {
            let swaTokens = Double(swaWindowTokens + config.ubatchSize)
            let swaBytes = Double(swaLayers * kvHeads * headDim * 2) * config.kvType.bytesPerElement * swaTokens
            swaGiB = swaBytes / gib

            let globalBytes = Double(globalLayers * kvHeads * headDim * 2) * config.kvType.bytesPerElement * Double(config.contextSize.rawValue)
            globalGiB = globalBytes / gib
        } else {
            // Generic GQA estimate (~48 layers, 4 KV heads, 128 dim -> ~1.5 GiB per 128K at q8_0)
            swaGiB = 0.0
            let genericBytesPerToken = Double(48 * 4 * 128 * 2) * config.kvType.bytesPerElement
            globalGiB = (genericBytesPerToken * Double(config.contextSize.rawValue)) / gib
        }

        let runtimeOverheadGiB = config.batchSize >= 2048 ? 1.45 : 1.15

        return MemoryEstimate(
            weightsGiB: weightsGiB,
            visionGiB: visionGiB,
            swaCacheGiB: swaGiB,
            globalCacheGiB: globalGiB,
            runtimeOverheadGiB: runtimeOverheadGiB
        )
    }
}
