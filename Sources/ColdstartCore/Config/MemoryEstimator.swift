import Foundation

/// Exact memory footprint model for Muse Glimmer 1.5 (30B, hybrid SWA + Global GQA).
///
/// Architecture facts:
/// - 52 total layers: 39 Sliding Window Attention (window = 2,048) + 13 Global Attention
/// - 2 KV heads, head_dim = 128, K and V tensors
/// - Optional BF16 vision projector (mmproj): ~3.59 GiB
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
        let modelBytes = actualModelBytes ?? config.quant.approxBytes
        let weightsGiB = Double(modelBytes) / gib
        let visionGiB = config.enableVision ? Double(ModelCatalog.visionProjectorApproxBytes) / gib : 0.0

        let swaTokens = Double(swaWindowTokens + config.ubatchSize)
        let swaBytes = Double(swaLayers * kvHeads * headDim * 2) * config.kvType.bytesPerElement * swaTokens
        let swaGiB = swaBytes / gib

        let globalBytes = Double(globalLayers * kvHeads * headDim * 2) * config.kvType.bytesPerElement * Double(config.contextSize.rawValue)
        let globalGiB = globalBytes / gib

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
