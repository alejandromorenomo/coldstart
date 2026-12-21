import XCTest
@testable import ColdstartCore

final class ConfigAndMemoryTests: XCTestCase {
    func testPresetApplyAndWorkspacePinning() {
        var cfg = AppConfig()
        XCTAssertEqual(cfg.matchingPreset, .balanced)

        cfg.apply(.fast)
        XCTAssertEqual(cfg.matchingPreset, .fast)
        XCTAssertFalse(cfg.preserveReasoning)

        cfg.pinWorkspace("/tmp/project-a")
        XCTAssertTrue(cfg.pinnedWorkspaces.contains("/tmp/project-a"))
        XCTAssertEqual(cfg.projectDir, "/tmp/project-a")

        cfg.unpinWorkspace("/tmp/project-a")
        XCTAssertFalse(cfg.pinnedWorkspaces.contains("/tmp/project-a"))
        XCTAssertFalse(cfg.pinnedWorkspaces.isEmpty)
    }

    func testFingerprintChangesWithServerParametersOnly() {
        let a = AppConfig()
        var b = AppConfig()
        XCTAssertEqual(a.serverFingerprint, b.serverFingerprint)

        b.projectDir = "/tmp/other"
        b.mode = .server
        XCTAssertEqual(a.serverFingerprint, b.serverFingerprint)

        b.enableVision = true
        XCTAssertNotEqual(a.serverFingerprint, b.serverFingerprint)
    }

    func testConfigStoreAtomicSaveAndConcurrentWrites() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("coldstart-cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = ConfigStore(fileURL: tmpDir.appendingPathComponent("config.json"))

        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<16 {
                group.addTask {
                    var cfg = AppConfig()
                    cfg.port = 8080 + i
                    cfg.apply(Preset.allCases[i % Preset.allCases.count])
                    try store.save(cfg)
                }
            }
            try await group.waitForAll()
        }

        let loaded = store.load()
        XCTAssertTrue((8080..<8096).contains(loaded.port))
    }

    func testMemoryEstimatorIncludesVisionAndHybridKV() {
        var textOnly = AppConfig()
        textOnly.apply(.balanced)
        textOnly.enableVision = false
        let estText = MemoryEstimator.estimate(for: textOnly)

        var withVision = textOnly
        withVision.enableVision = true
        let estVision = MemoryEstimator.estimate(for: withVision)

        XCTAssertEqual(estText.visionGiB, 0.0, accuracy: 0.001)
        XCTAssertGreaterThan(estVision.visionGiB, 3.5)
        XCTAssertEqual(estVision.totalGiB - estText.totalGiB, estVision.visionGiB, accuracy: 0.01)
    }
}
