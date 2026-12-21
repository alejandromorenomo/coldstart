import Foundation

public enum HarnessBuilderError: Error, LocalizedError, Equatable {
    case claudeNotInstalled

    public var errorDescription: String? {
        "Claude Code CLI (`claude`) was not found on PATH. Install it (e.g., `brew install --cask claude-code` or `npm i -g @anthropic-ai/claude-code`), or switch Coldstart to Direct Chat / API Server mode."
    }
}

public enum HarnessBuilder {
    /// Builds the offline Claude Code execution spec.
    /// - `CLAUDE_CODE_ATTRIBUTION_HEADER=0` preserves llama-server's KV prefix cache across turns.
    /// - All tier aliases (Opus/Sonnet/Haiku/Subagent) are pinned to `config.modelAlias`.
    /// - `CLAUDE_CODE_MAX_CONTEXT_TOKENS` matches `-c` so compaction triggers safely.
    public static func buildClaudeSpec(
        config: AppConfig,
        paths: RuntimePaths,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        extraArgs: [String] = []
    ) throws -> ProcessSpec {
        guard let claudeBin = paths.claudeBinary else {
            throw HarnessBuilderError.claudeNotInstalled
        }

        var env = baseEnvironment
        let baseURL = "http://127.0.0.1:\(config.port)"

        env["ANTHROPIC_BASE_URL"] = baseURL
        env["ANTHROPIC_AUTH_TOKEN"] = "coldstart-offline"
        env["ANTHROPIC_API_KEY"] = ""
        env["ANTHROPIC_MODEL"] = config.modelAlias
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = config.modelAlias
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = config.modelAlias
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = config.modelAlias
        env["CLAUDE_CODE_SUBAGENT_MODEL"] = config.modelAlias
        env["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = String(config.contextSize.rawValue)
        env["CLAUDE_CODE_DISABLE_1M_CONTEXT"] = "1"
        env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        env["CLAUDE_CODE_ATTRIBUTION_HEADER"] = "0"
        env["CLAUDE_CODE_ENABLE_TELEMETRY"] = "0"
        env["DISABLE_AUTOUPDATER"] = "1"
        env["DISABLE_ERROR_REPORTING"] = "1"
        env["DISABLE_BUG_COMMAND"] = "1"

        let settingsPayload: [String: [String: String]] = [
            "env": [
                "CLAUDE_CODE_ATTRIBUTION_HEADER": "0",
                "CLAUDE_CODE_ENABLE_TELEMETRY": "0",
                "CLAUDE_CODE_MAX_CONTEXT_TOKENS": String(config.contextSize.rawValue),
                "CLAUDE_CODE_DISABLE_1M_CONTEXT": "1"
            ]
        ]

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let settingsJSON = (try? encoder.encode(settingsPayload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

        var args = [
            "--model", config.modelAlias,
            "--settings", settingsJSON
        ]
        args.append(contentsOf: extraArgs)

        return ProcessSpec(
            executable: claudeBin,
            arguments: args,
            environment: env,
            workingDirectory: URL(fileURLWithPath: config.projectDir)
        )
    }
}
