import XCTest
@testable import ColdstartCore

final class CommandAndHarnessTests: XCTestCase {
    private func makePaths(withClaude: Bool = true) -> RuntimePaths {
        let base = URL(fileURLWithPath: "/tmp/coldstart-test")
        return RuntimePaths(
            homeDir: base,
            stateDir: base,
            modelsDir: base.appendingPathComponent("models"),
            llamaRepoDir: base.appendingPathComponent("llama.cpp"),
            llamaServerBinary: base.appendingPathComponent("llama-server"),
            llamaCLIBinary: base.appendingPathComponent("llama-cli"),
            claudeBinary: withClaude ? base.appendingPathComponent("claude") : nil,
            cliBinary: base.appendingPathComponent("coldstart")
        )
    }

    func testServerCommandBuilderHandlesVisionAndFastPreset() {
        var cfg = AppConfig()
        cfg.apply(.balanced)
        cfg.enableVision = false
        let textSpec = ServerCommandBuilder.buildServerSpec(config: cfg, paths: makePaths())

        XCTAssertTrue(textSpec.arguments.contains("--metrics"))
        XCTAssertTrue(textSpec.arguments.contains("--no-mmproj"))
        XCTAssertFalse(textSpec.arguments.contains("--mmproj"))
        XCTAssertFalse(textSpec.arguments.contains("--no-reasoning-preserve"))

        cfg.enableVision = true
        cfg.apply(.fast)
        let visionFastSpec = ServerCommandBuilder.buildServerSpec(config: cfg, paths: makePaths())
        XCTAssertTrue(visionFastSpec.arguments.contains("--mmproj"))
        XCTAssertFalse(visionFastSpec.arguments.contains("--no-mmproj"))
        XCTAssertTrue(visionFastSpec.arguments.contains("--no-reasoning-preserve"))
    }

    func testHarnessBuilderDisablesAttributionHeaderAndFailsWhenClaudeMissing() throws {
        var cfg = AppConfig()
        cfg.apply(.max)
        cfg.port = 9090

        let spec = try HarnessBuilder.buildClaudeSpec(config: cfg, paths: makePaths(withClaude: true), baseEnvironment: [:])
        XCTAssertEqual(spec.environment["ANTHROPIC_BASE_URL"], "http://127.0.0.1:9090")
        XCTAssertEqual(spec.environment["CLAUDE_CODE_ATTRIBUTION_HEADER"], "0")
        XCTAssertEqual(spec.environment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"], "262144")
        XCTAssertEqual(spec.environment["CLAUDE_CODE_DISABLE_1M_CONTEXT"], "1")

        XCTAssertThrowsError(try HarnessBuilder.buildClaudeSpec(config: cfg, paths: makePaths(withClaude: false))) { err in
            XCTAssertEqual(err as? HarnessBuilderError, .claudeNotInstalled)
        }
    }
}
