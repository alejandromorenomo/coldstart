import XCTest
@testable import ColdstartCore

final class ProcessControllerTests: XCTestCase {
    private func makeIsolatedEnv() throws -> (URL, RuntimePaths, TelemetryLogger, ProcessController) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("coldstart-proc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let paths = RuntimePaths(
            homeDir: tmp,
            stateDir: tmp,
            modelsDir: tmp.appendingPathComponent("models"),
            llamaRepoDir: tmp.appendingPathComponent("llama.cpp"),
            llamaServerBinary: tmp.appendingPathComponent("llama-server"),
            llamaCLIBinary: tmp.appendingPathComponent("llama-cli"),
            claudeBinary: nil,
            cliBinary: tmp.appendingPathComponent("coldstart")
        )
        let logger = TelemetryLogger(eventsFile: paths.eventsLogFile)
        let ctrl = ProcessController(paths: paths, logger: logger)
        return (tmp, paths, logger, ctrl)
    }

    func testFailsCleanlyWhenBinaryMissing() async throws {
        let (tmp, _, _, ctrl) = try makeIsolatedEnv()
        defer { try? FileManager.default.removeItem(at: tmp) }

        do {
            _ = try await ctrl.ensureRunning(config: AppConfig())
            XCTFail("Expected binaryNotExecutable error")
        } catch let err as ProcessControllerError {
            if case .binaryNotExecutable = err { } else { XCTFail("Unexpected error: \(err)") }
        }
    }

    func testEarlyExitDetectedImmediatelyWithStderrCapture() async throws {
        let (tmp, paths, _, ctrl) = try makeIsolatedEnv()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try paths.ensureDirectories()

        let modelURL = paths.resolveModelFile(filename: ModelQuant.udQ4KXL.filename)
        FileManager.default.createFile(atPath: modelURL.path, contents: Data("fake".utf8))
        let script = "#!/bin/sh\necho 'simulated metal init error' >&2\nexit 42\n"
        try script.write(to: paths.llamaServerBinary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.llamaServerBinary.path)

        var cfg = AppConfig()
        cfg.port = 18999

        do {
            _ = try await ctrl.ensureRunning(config: cfg, timeoutSeconds: 10)
            XCTFail("Expected serverExitedEarly error")
        } catch let err as ProcessControllerError {
            if case let .serverExitedEarly(status, logTail) = err {
                XCTAssertEqual(status, 42)
                XCTAssertTrue(logTail.contains("simulated metal init error"))
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }

        let state = await ctrl.currentState()
        XCTAssertEqual(state, .stopped)
    }

    func testStaleLeaseIsCleanedUpSafely() async throws {
        let (tmp, paths, _, ctrl) = try makeIsolatedEnv()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try paths.ensureDirectories()

        let stale = ServerLease(
            pid: 999_999,
            port: 18998,
            configFingerprint: "deadbeef",
            executablePath: paths.llamaServerBinary.path,
            modelPath: paths.modelsDir.path
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(stale).write(to: paths.serverLockFile)

        let state = await ctrl.currentState()
        XCTAssertEqual(state, .stopped)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.serverLockFile.path))
    }
}
