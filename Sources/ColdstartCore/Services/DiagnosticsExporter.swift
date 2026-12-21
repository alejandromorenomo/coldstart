import Foundation

public enum DiagnosticsExporter {
    public static func generateReport(
        paths: RuntimePaths,
        config: AppConfig,
        controller: ProcessController,
        logger: TelemetryLogger
    ) async -> String {
        let sys = SystemProbe.runPreflight(paths: paths, config: config)
        let hw = sys.hardware
        let rec = sys.recommendation
        let state = await controller.currentState()
        let events = await logger.recentEvents(limit: 20)
        let logTail = TelemetryLogger.tailFile(paths.serverLogFile, maxLines: 40)

        var lines: [String] = []
        lines.append("=== Coldstart Diagnostic Report ===")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("Hardware: \(hw.chipName) (\(hw.performanceCores)P + \(hw.efficiencyCores)E cores) | Est BW: \(String(format: "%.1f", hw.estimatedBandwidthGBs)) GB/s")
        lines.append(String(format: "RAM: %.1f GiB | Metal wired limit: %d MB | Free disk: %.1f GiB", hw.totalRAMGiB, hw.metalWiredLimitMB, hw.freeDiskGiB))
        lines.append("Recommended Tier: \(rec.tierLabel) (\(rec.quant.rawValue), vision=\(rec.enableVision), ctx=\(rec.contextSize.label), est ~\(String(format: "%.0f", rec.estimatedDecodeTPS)) tok/s)")
        lines.append("")

        lines.append("--- Active Configuration ---")
        lines.append("Model: \(config.activeModel.displayName) (\(config.effectiveAlias)) | Vision: \(config.enableVision) | Fingerprint: \(config.serverFingerprint)")
        lines.append("Preset: \(config.matchingPreset?.rawValue ?? "custom") | Mode: \(config.mode.rawValue) | Effort: \(config.effort.rawValue) | Context: \(config.contextSize.label) | KV: \(config.kvType.rawValue)")
        lines.append("Threads: -t \(config.cpuThreads) -tb \(config.batchThreads) | Workspace: \(config.projectDir) | Port: \(config.port)")
        let est = MemoryEstimator.estimate(for: config)
        lines.append(String(format: "Est. RAM: %.2f GiB (weights %.2f + vision %.2f + SWA %.2f + Global KV %.2f + Runtime %.2f)", est.totalGiB, est.weightsGiB, est.visionGiB, est.swaCacheGiB, est.globalCacheGiB, est.runtimeOverheadGiB))
        lines.append("")

        lines.append("--- Preflight Checks ---")
        for check in sys.checks {
            lines.append("[\(check.severity.rawValue.uppercased())] \(check.name): \(check.detail)")
        }
        lines.append("")

        lines.append("--- Server State & Live Telemetry ---")
        switch state {
        case .stopped:
            lines.append("State: stopped")
        case .starting:
            lines.append("State: starting")
        case .failed(let reason):
            lines.append("State: failed (\(reason))")
        case .running(let lease):
            lines.append("State: running (PID \(lease.pid), port \(lease.port), fp \(lease.configFingerprint))")
            if let snap = await LlamaMetricsParser.fetchLive(port: lease.port, pid: lease.pid) {
                lines.append(String(format: "Health: OK | Prompt: %.1f tok/s (%.0f tok) | Decode: %.1f tok/s (%.0f tok)", snap.promptTokensPerSecond, snap.promptTokensTotal, snap.predictedTokensPerSecond, snap.predictedTokensTotal))
                if let rss = snap.rssGiB {
                    lines.append(String(format: "RSS: %.2f GiB | Active reqs: %d | Deferred: %d", rss, snap.requestsProcessing, snap.requestsDeferred))
                }
                if let kv = snap.kvCacheUsageRatio {
                    lines.append(String(format: "KV Cache Usage: %.1f%%", kv * 100.0))
                }
            } else {
                lines.append("Health: unreachable")
            }
        }
        lines.append("")

        lines.append("--- Recent Telemetry Events (last \(events.count)) ---")
        for ev in events {
            let meta = ev.metadata.isEmpty ? "" : " " + ev.metadata.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            lines.append("\(ev.timestamp) [\(ev.level.uppercased())] \(ev.event): \(ev.message)\(meta)")
        }
        lines.append("")

        lines.append("--- llama-server.log (last \(logTail.count) lines) ---")
        lines.append(contentsOf: logTail)

        return lines.joined(separator: "\n")
    }
}
