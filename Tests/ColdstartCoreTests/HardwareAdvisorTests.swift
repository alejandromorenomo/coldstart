import XCTest
@testable import ColdstartCore

final class HardwareAdvisorTests: XCTestCase {
    func testChipParsingCoversM1ThroughM5Tiers() {
        let m5Base = HardwareProfile.parseChip(chipName: "Apple M5", totalRAMGiB: 24)
        XCTAssertEqual(m5Base.generation, 5)
        XCTAssertEqual(m5Base.tier, .base)
        XCTAssertEqual(m5Base.bandwidthGBs, 153.6, accuracy: 0.1)

        let m4Max48 = HardwareProfile.parseChip(chipName: "Apple M4 Max", totalRAMGiB: 48)
        XCTAssertEqual(m4Max48.generation, 4)
        XCTAssertEqual(m4Max48.tier, .max)
        XCTAssertEqual(m4Max48.bandwidthGBs, 546.0, accuracy: 0.1)

        let m5Pro32 = HardwareProfile.parseChip(chipName: "Apple M5 Pro", totalRAMGiB: 32)
        XCTAssertEqual(m5Pro32.generation, 5)
        XCTAssertEqual(m5Pro32.tier, .pro)
        XCTAssertEqual(m5Pro32.bandwidthGBs, 307.0, accuracy: 0.1)
    }

    func testRecommendationsAdaptByMemoryTier() {
        // 16 GB emergency tier
        let hw16 = HardwareProfile(chipName: "Apple M4", generation: 4, tier: .base, totalRAMGiB: 16, performanceCores: 4, efficiencyCores: 6, totalCores: 10, estimatedBandwidthGBs: 120, metalWiredLimitMB: 0, freeDiskGiB: 80)
        let rec16 = HardwareAdvisor.recommend(for: hw16)
        XCTAssertEqual(rec16.quant, .udQ2KXL)
        XCTAssertFalse(rec16.enableVision)
        XCTAssertEqual(rec16.kvType, .q4_0)
        XCTAssertFalse(rec16.warnings.isEmpty)

        // 24 GB tight-fit tier (e.g. Apple M5 24 GB)
        let hw24 = HardwareProfile(chipName: "Apple M5", generation: 5, tier: .base, totalRAMGiB: 24, performanceCores: 4, efficiencyCores: 6, totalCores: 10, estimatedBandwidthGBs: 153.6, metalWiredLimitMB: 0, freeDiskGiB: 80)
        let rec24 = HardwareAdvisor.recommend(for: hw24)
        XCTAssertEqual(rec24.quant, .udQ4KXL)
        XCTAssertFalse(rec24.enableVision)
        XCTAssertEqual(rec24.contextSize, .k128)
        XCTAssertEqual(rec24.recommendMetalBoostMB, 20480)
        XCTAssertEqual(rec24.estimatedDecodeTPS, 7.8, accuracy: 1.0)

        // 32 GB sweet-spot tier
        let hw32 = HardwareProfile(chipName: "Apple M5 Pro", generation: 5, tier: .pro, totalRAMGiB: 32, performanceCores: 8, efficiencyCores: 4, totalCores: 12, estimatedBandwidthGBs: 307, metalWiredLimitMB: 0, freeDiskGiB: 200)
        let rec32 = HardwareAdvisor.recommend(for: hw32)
        XCTAssertEqual(rec32.quant, .udQ4KXL)
        XCTAssertTrue(rec32.enableVision)
        XCTAssertNil(rec32.recommendMetalBoostMB)
        XCTAssertGreaterThan(rec32.estimatedDecodeTPS, 14.0)

        // 48 GB M4 Max workstation tier
        let hw48 = HardwareProfile(chipName: "Apple M4 Max", generation: 4, tier: .max, totalRAMGiB: 48, performanceCores: 12, efficiencyCores: 4, totalCores: 16, estimatedBandwidthGBs: 546, metalWiredLimitMB: 0, freeDiskGiB: 300)
        let rec48 = HardwareAdvisor.recommend(for: hw48)
        XCTAssertEqual(rec48.quant, .udQ4KXL)
        XCTAssertTrue(rec48.enableVision)
        XCTAssertEqual(rec48.contextSize, .k256)
        XCTAssertGreaterThan(rec48.estimatedDecodeTPS, 26.0)
    }
}
