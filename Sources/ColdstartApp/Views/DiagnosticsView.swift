import SwiftUI
import ColdstartCore

struct DiagnosticsView: View {
    @ObservedObject var vm: LauncherViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Hardware Auto-Tuning Summary
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("DETECTED HARDWARE & RECOMMENDATION")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                        .tracking(0.8)
                    Spacer()
                    Button("Auto-Tune") { vm.applyHardwareRecommended() }
                        .controlSize(.small)
                    Button("Run Setup") { vm.runAutoSetupInTerminal() }
                        .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    let hw = vm.systemSnapshot.hardware
                    let rec = vm.systemSnapshot.recommendation
                    Text("\(hw.chipName) · \(String(format: "%.0f", hw.totalRAMGiB)) GiB RAM · \(hw.performanceCores)P+\(hw.efficiencyCores)E · ~\(String(format: "%.0f", hw.estimatedBandwidthGBs)) GB/s")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                    Text("\(rec.tierLabel): \(rec.quant.rawValue) · Vision \(rec.enableVision ? "ON" : "OFF") · ~\(String(format: "%.0f", rec.estimatedDecodeTPS)) tok/s raw")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.cyan.opacity(0.9))
                    Text(rec.rationale)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
            }

            // Live Server Telemetry Grid
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("LIVE SERVER TELEMETRY")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                        .tracking(0.8)
                    Spacer()
                    if case .running(let lease) = vm.serverState {
                        Text("PID \(lease.pid) · :\(lease.port) · \(lease.configFingerprint)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.green)
                    } else {
                        Text("Idle")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }

                HStack(spacing: 8) {
                    MetricTile(
                        label: "PREFILL",
                        value: vm.liveMetrics.map { String(format: "%.1f t/s", $0.promptTokensPerSecond) } ?? "--",
                        accent: .cyan
                    )
                    MetricTile(
                        label: "DECODE",
                        value: vm.liveMetrics.map { String(format: "%.1f t/s", $0.predictedTokensPerSecond) } ?? "--",
                        accent: .green
                    )
                    MetricTile(
                        label: "RSS RAM",
                        value: vm.liveMetrics?.rssGiB.map { String(format: "%.2f GiB", $0) } ?? "--",
                        accent: .white
                    )
                    MetricTile(
                        label: "KV CACHE",
                        value: vm.liveMetrics?.kvCacheUsageRatio.map { String(format: "%.0f%%", $0 * 100) } ?? "--",
                        accent: .orange
                    )
                }
            }

            // Preflight Checks
            VStack(alignment: .leading, spacing: 6) {
                Text("PREFLIGHT HEALTH CHECKS")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .tracking(0.8)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(vm.systemSnapshot.checks) { check in
                        CheckRow(check: check)
                    }
                }
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
            }

            // Recent Events & Server Log Tail
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("SERVER LOG & TELEMETRY")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                        .tracking(0.8)
                    Spacer()
                    Button("Open Logs") { vm.openLogsFolder() }
                        .controlSize(.small)
                    Button("Copy Report") { vm.copyDiagnosticsToClipboard() }
                        .controlSize(.small)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if vm.serverLogTail.isEmpty && vm.recentEvents.isEmpty {
                            Text("No logs recorded yet. Launch a session to stream telemetry.")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.white.opacity(0.4))
                        } else {
                            ForEach(Array(vm.recentEvents.suffix(8).enumerated()), id: \.offset) { _, ev in
                                Text("[\(ev.level.uppercased())] \(ev.event): \(ev.message)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(ev.level == "error" ? Color.signalRed : .cyan.opacity(0.85))
                                    .textSelection(.enabled)
                            }
                            if !vm.serverLogTail.isEmpty {
                                Divider().opacity(0.2).padding(.vertical, 4)
                                ForEach(Array(vm.serverLogTail.suffix(16).enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.65))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(height: 130)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
            }
        }
    }
}
