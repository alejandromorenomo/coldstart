import XCTest
@testable import ColdstartCore

final class MetricsAndTelemetryTests: XCTestCase {
    func testHealthAndPrometheusParsers() {
        XCTAssertTrue(LlamaMetricsParser.isHealthy(healthData: Data("{\"status\":\"ok\"}".utf8)))
        XCTAssertFalse(LlamaMetricsParser.isHealthy(healthData: Data("{\"status\":\"loading model\"}".utf8)))

        let sample = """
        # HELP llamacpp:prompt_tokens_total Counter
        llamacpp:prompt_tokens_total 12112
        llamacpp:tokens_predicted_total 148
        llamacpp:prompt_tokens_seconds 146.60
        llamacpp:predicted_tokens_seconds 7.40
        llamacpp:requests_processing 1
        llamacpp:kv_cache_usage_ratio{slot="0"} 0.185
        """

        let snap = LlamaMetricsParser.parsePrometheus(sample, rssGiB: 16.42)
        XCTAssertTrue(snap.healthy)
        XCTAssertEqual(snap.promptTokensPerSecond, 146.60, accuracy: 0.01)
        XCTAssertEqual(snap.predictedTokensPerSecond, 7.40, accuracy: 0.01)
        XCTAssertEqual(snap.kvCacheUsageRatio ?? -1, 0.185, accuracy: 0.001)
        XCTAssertEqual(snap.rssGiB ?? -1, 16.42, accuracy: 0.01)
    }

    func testTelemetryLoggerConcurrencyAndRotation() async {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("coldstart-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let eventsFile = tmpDir.appendingPathComponent("events.jsonl")
        let logger = TelemetryLogger(eventsFile: eventsFile, maxBytes: 1500)

        await withTaskGroup(of: Void.self) { group in
            for i in 0..<25 {
                group.addTask {
                    await logger.log(event: "test_event", message: "Payload \(i)", metadata: ["idx": "\(i)"])
                }
            }
        }

        let recent = await logger.recentEvents(limit: 50)
        XCTAssertFalse(recent.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: eventsFile.appendingPathExtension("1").path))
    }
}
