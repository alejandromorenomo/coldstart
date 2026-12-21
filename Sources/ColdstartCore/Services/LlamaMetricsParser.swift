import Foundation

public struct ServerMetricsSnapshot: Equatable, Sendable {
    public let healthy: Bool
    public let promptTokensTotal: Double
    public let predictedTokensTotal: Double
    public let promptTokensPerSecond: Double
    public let predictedTokensPerSecond: Double
    public let requestsProcessing: Int
    public let requestsDeferred: Int
    public let kvCacheUsageRatio: Double?
    public let rssGiB: Double?
    public let capturedAt: Date

    public init(
        healthy: Bool,
        promptTokensTotal: Double = 0,
        predictedTokensTotal: Double = 0,
        promptTokensPerSecond: Double = 0,
        predictedTokensPerSecond: Double = 0,
        requestsProcessing: Int = 0,
        requestsDeferred: Int = 0,
        kvCacheUsageRatio: Double? = nil,
        rssGiB: Double? = nil,
        capturedAt: Date = Date()
    ) {
        self.healthy = healthy
        self.promptTokensTotal = promptTokensTotal
        self.predictedTokensTotal = predictedTokensTotal
        self.promptTokensPerSecond = promptTokensPerSecond
        self.predictedTokensPerSecond = predictedTokensPerSecond
        self.requestsProcessing = requestsProcessing
        self.requestsDeferred = requestsDeferred
        self.kvCacheUsageRatio = kvCacheUsageRatio
        self.rssGiB = rssGiB
        self.capturedAt = capturedAt
    }
}

public enum LlamaMetricsParser {
    public static func isHealthy(healthData: Data) -> Bool {
        guard
            let obj = try? JSONSerialization.jsonObject(with: healthData) as? [String: Any],
            let status = obj["status"] as? String
        else { return false }
        return status == "ok"
    }

    public static func parsePrometheus(_ text: String, rssGiB: Double? = nil, now: Date = Date()) -> ServerMetricsSnapshot {
        var values: [String: Double] = [:]

        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }

            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, let num = Double(parts[1]) else { continue }

            let rawKey = String(parts[0])
            let key = rawKey.split(separator: "{", maxSplits: 1).first.map(String.init) ?? rawKey
            values[key] = num
        }

        let promptTokens = values["llamacpp:prompt_tokens_total"] ?? 0
        let predictedTokens = values["llamacpp:tokens_predicted_total"] ?? 0
        let promptSec = values["llamacpp:prompt_seconds_total"] ?? 0
        let predictedSec = values["llamacpp:tokens_predicted_seconds_total"] ?? 0

        let promptTPS = values["llamacpp:prompt_tokens_seconds"]
            ?? (promptSec > 0 ? promptTokens / promptSec : 0)
        let predictedTPS = values["llamacpp:predicted_tokens_seconds"]
            ?? (predictedSec > 0 ? predictedTokens / predictedSec : 0)

        let processing = Int(values["llamacpp:requests_processing"] ?? 0)
        let deferred = Int(values["llamacpp:requests_deferred"] ?? 0)
        let kvRatio = values["llamacpp:kv_cache_usage_ratio"]

        return ServerMetricsSnapshot(
            healthy: true,
            promptTokensTotal: promptTokens,
            predictedTokensTotal: predictedTokens,
            promptTokensPerSecond: promptTPS,
            predictedTokensPerSecond: predictedTPS,
            requestsProcessing: processing,
            requestsDeferred: deferred,
            kvCacheUsageRatio: kvRatio,
            rssGiB: rssGiB,
            capturedAt: now
        )
    }

    public static func fetchLive(port: Int, pid: Int32? = nil) async -> ServerMetricsSnapshot? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.5
        cfg.timeoutIntervalForResource = 2.0
        let session = URLSession(configuration: cfg)

        guard let healthURL = URL(string: "http://127.0.0.1:\(port)/health") else { return nil }
        guard let (healthData, healthResp) = try? await session.data(from: healthURL),
              let http = healthResp as? HTTPURLResponse,
              http.statusCode == 200,
              isHealthy(healthData: healthData)
        else { return nil }

        let rss = pid.flatMap { SystemProbe.processRSSGiB(pid: $0) }

        guard let metricsURL = URL(string: "http://127.0.0.1:\(port)/metrics"),
              let (metricsData, metricsResp) = try? await session.data(from: metricsURL),
              let mHttp = metricsResp as? HTTPURLResponse,
              mHttp.statusCode == 200,
              let text = String(data: metricsData, encoding: .utf8)
        else {
            return ServerMetricsSnapshot(healthy: true, rssGiB: rss)
        }

        return parsePrometheus(text, rssGiB: rss)
    }
}
