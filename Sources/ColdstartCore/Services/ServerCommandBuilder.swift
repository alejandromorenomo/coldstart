import Foundation

public struct ProcessSpec: Equatable, Sendable {
    public let executable: URL
    public let arguments: [String]
    public let environment: [String: String]
    public let workingDirectory: URL?

    public init(
        executable: URL,
        arguments: [String],
        environment: [String: String] = [:],
        workingDirectory: URL? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
    }
}

public enum ServerCommandBuilder {
    public static func buildServerSpec(config: AppConfig, paths: RuntimePaths) -> ProcessSpec {
        let modelURL = paths.resolveModelFile(filename: config.quant.filename, explicitOverride: config.customModelPath)

        var args: [String] = [
            "--model", modelURL.path,
            "--alias", config.modelAlias
        ]

        if config.enableVision {
            let mmprojURL = paths.resolveModelFile(filename: ModelCatalog.visionProjectorFilename)
            args.append(contentsOf: ["--mmproj", mmprojURL.path])
        } else {
            args.append("--no-mmproj")
        }

        args.append(contentsOf: [
            "--no-ui",
            "--metrics",
            "--host", "127.0.0.1",
            "--port", String(config.port),
            "--parallel", "1",
            "-ngl", "999",
            "-c", String(config.contextSize.rawValue),
            "-b", String(config.batchSize),
            "-ub", String(config.ubatchSize),
            "-t", String(config.cpuThreads),
            "-tb", String(config.batchThreads),
            "-fa", "on",
            "--cache-type-k", config.kvType.rawValue,
            "--cache-type-v", config.kvType.rawValue,
            "--cache-prompt",
            "--ctx-checkpoints", "32",
            "--jinja",
            "--reasoning-effort", config.effort.rawValue,
            "--temp", "1.0",
            "--top-p", "0.95",
            "--top-k", "64"
        ])

        if !config.preserveReasoning {
            args.append("--no-reasoning-preserve")
        }

        return ProcessSpec(
            executable: paths.llamaServerBinary,
            arguments: args,
            workingDirectory: paths.stateDir
        )
    }

    public static func buildDirectCLISpec(config: AppConfig, paths: RuntimePaths) -> ProcessSpec {
        let modelURL = paths.resolveModelFile(filename: config.quant.filename, explicitOverride: config.customModelPath)

        var args: [String] = [
            "--model", modelURL.path
        ]

        if config.enableVision {
            let mmprojURL = paths.resolveModelFile(filename: ModelCatalog.visionProjectorFilename)
            args.append(contentsOf: ["--mmproj", mmprojURL.path])
        } else {
            args.append("--no-mmproj")
        }

        args.append(contentsOf: [
            "-ngl", "999",
            "-c", String(config.contextSize.rawValue),
            "-b", String(config.batchSize),
            "-ub", String(config.ubatchSize),
            "-t", String(config.cpuThreads),
            "-tb", String(config.batchThreads),
            "-fa", "on",
            "--cache-type-k", config.kvType.rawValue,
            "--cache-type-v", config.kvType.rawValue,
            "--reasoning-effort", config.effort.rawValue,
            "--temp", "1.0",
            "--top-p", "0.95",
            "--top-k", "64"
        ])

        if !config.preserveReasoning {
            args.append("--no-reasoning-preserve")
        }

        return ProcessSpec(
            executable: paths.llamaCLIBinary,
            arguments: args,
            workingDirectory: URL(fileURLWithPath: config.projectDir)
        )
    }
}
