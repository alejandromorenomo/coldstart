import Foundation

public enum AppleSiliconTier: String, Codable, Equatable, Sendable {
    case base
    case pro
    case max
    case ultra
    case unknown
}

public struct HardwareProfile: Codable, Equatable, Sendable {
    public let chipName: String
    public let generation: Int // e.g., 1, 2, 3, 4, 5 (0 if unknown)
    public let tier: AppleSiliconTier
    public let totalRAMGiB: Double
    public let performanceCores: Int
    public let efficiencyCores: Int
    public let totalCores: Int
    public let estimatedBandwidthGBs: Double
    public let metalWiredLimitMB: Int
    public let freeDiskGiB: Double

    public init(
        chipName: String,
        generation: Int,
        tier: AppleSiliconTier,
        totalRAMGiB: Double,
        performanceCores: Int,
        efficiencyCores: Int,
        totalCores: Int,
        estimatedBandwidthGBs: Double,
        metalWiredLimitMB: Int,
        freeDiskGiB: Double
    ) {
        self.chipName = chipName
        self.generation = generation
        self.tier = tier
        self.totalRAMGiB = totalRAMGiB
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.totalCores = totalCores
        self.estimatedBandwidthGBs = estimatedBandwidthGBs
        self.metalWiredLimitMB = metalWiredLimitMB
        self.freeDiskGiB = freeDiskGiB
    }

    public static func detect(diskCheckURL: URL = FileManager.default.homeDirectoryForCurrentUser) -> HardwareProfile {
        let chip = SystemProbe.sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let totalRAMGiB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        let totalCores = max(SystemProbe.sysctlInt("hw.ncpu"), ProcessInfo.processInfo.processorCount)
        let pCores = max(SystemProbe.sysctlInt("hw.perflevel0.physicalcpu"), min(totalCores, 4))
        let eCores = max(SystemProbe.sysctlInt("hw.perflevel1.physicalcpu"), max(totalCores - pCores, 0))
        let metalLimit = SystemProbe.sysctlInt("iogpu.wired_limit_mb")
        let freeDisk = SystemProbe.freeDiskSpaceGiB(at: diskCheckURL)

        let parsed = parseChip(chipName: chip, totalRAMGiB: totalRAMGiB)

        return HardwareProfile(
            chipName: chip,
            generation: parsed.generation,
            tier: parsed.tier,
            totalRAMGiB: totalRAMGiB,
            performanceCores: pCores,
            efficiencyCores: eCores,
            totalCores: totalCores,
            estimatedBandwidthGBs: parsed.bandwidthGBs,
            metalWiredLimitMB: metalLimit,
            freeDiskGiB: freeDisk
        )
    }

    public static func parseChip(chipName: String, totalRAMGiB: Double) -> (generation: Int, tier: AppleSiliconTier, bandwidthGBs: Double) {
        let lower = chipName.lowercased()

        // Extract M-series generation number (M1..M9)
        var gen = 0
        if let range = lower.range(of: #"m([0-9]+)"#, options: .regularExpression) {
            let digits = lower[range].dropFirst()
            gen = Int(digits) ?? 0
        }

        let tier: AppleSiliconTier
        if lower.contains("ultra") {
            tier = .ultra
        } else if lower.contains("max") {
            tier = .max
        } else if lower.contains("pro") {
            tier = .pro
        } else if gen > 0 {
            tier = .base
        } else {
            tier = .unknown
        }

        let bw: Double
        switch (gen, tier) {
        case (5, .base):  bw = 153.6
        case (5, .pro):   bw = 307.0
        case (5, .max):   bw = totalRAMGiB >= 48.0 ? 614.0 : 460.0
        case (5, .ultra): bw = 1228.0
        case (4, .base):  bw = 120.0
        case (4, .pro):   bw = 273.0
        case (4, .max):   bw = totalRAMGiB >= 48.0 ? 546.0 : 410.0
        case (4, .ultra): bw = 819.0
        case (3, .base):  bw = 100.0
        case (3, .pro):   bw = 150.0
        case (3, .max):   bw = totalRAMGiB >= 48.0 ? 400.0 : 300.0
        case (3, .ultra): bw = 800.0
        case (2, .base):  bw = 100.0
        case (2, .pro):   bw = 200.0
        case (2, .max):   bw = 400.0
        case (2, .ultra): bw = 800.0
        case (1, .base):  bw = 68.0
        case (1, .pro):   bw = 200.0
        case (1, .max):   bw = 400.0
        case (1, .ultra): bw = 800.0
        default:          bw = 150.0
        }

        return (gen, tier, bw)
    }
}
