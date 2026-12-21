# Coldstart Architecture

Coldstart is a native Apple Silicon (`arm64`) Swift package with zero third-party dependencies.

## Engineering Guarantees
1. **Shared Core (`ColdstartCore`):** Both `Coldstart.app` (SwiftUI GUI) and `coldstart` (CLI) compile against the exact same strongly-typed, unit-tested library. Zero duplicated flag strings or fragile shell wrappers.
2. **Race-Free Process & Config Lifecycle:**
   - `ConfigStore` serializes writes with an `NSLock` + kernel-atomic POSIX `rename(2)` so concurrent GUI/CLI updates never corrupt `~/.coldstart/config.json`.
   - `ProcessController` is a Swift `actor` managing `llama-server` via an atomic lease file (`~/.coldstart/run/server.json`). Before signaling any PID, it verifies process identity (`comm` contains `llama-server`), ensuring unrelated apps on port `8080` are never touched.
   - Early server exits are caught immediately during health polling with the tail of `llama-server.log` surfaced directly in the error and telemetry log.
3. **Observability First:**
   - `llama-server` runs with `--metrics` (Prometheus `/metrics` + `/health`).
   - `TelemetryLogger` writes size-rotated structured JSONL events to `~/.coldstart/logs/events.jsonl`.
   - `DiagnosticsExporter` produces a single unified report consumed by both `coldstart diag` and the GUI **Copy Report** action.
4. **Hardware-Driven Defaults:**
   - `HardwareProfile` reads `sysctl` & `ProcessInfo` to identify chip generation, tier (Base/Pro/Max/Ultra), RAM, P/E core counts, and free disk space.
   - `HardwareAdvisor` deterministically maps those specs to quant tier (`UD-Q2_K_XL` / `UD-Q4_K_XL`), vision projector toggle, context size, KV precision, thread counts, and Metal wired-memory boost guidance.

## Module Layout

```
Sources/
  ColdstartCore/
    Runtime/Paths.swift               # Dynamic home/PATH resolution (zero hardcoding)
    Models/ModelCatalog.swift         # Unsloth Muse Glimmer 1.5 GGUF + mmproj catalog
    Hardware/
      HardwareProfile.swift           # Apple Silicon chip/RAM/core/bandwidth detection
      HardwareAdvisor.swift           # Pure hardware -> config recommendation engine
    Config/
      Profile.swift                   # Presets, Effort, ContextSize (32K..1M), KVType, Mode
      AppConfig.swift                 # Codable config, workspace pins, SHA-256 serverFingerprint, atomic ConfigStore
      MemoryEstimator.swift           # Hybrid 39-SWA + 13-Global KV + optional vision RAM model
    Services/
      SetupService.swift              # Automated llama.cpp Metal build + resumable GGUF download
      ServerCommandBuilder.swift      # Deterministic llama-server / llama-cli argument builder
      HarnessBuilder.swift            # Offline Claude Code env + settings builder (KV cache safe)
      SystemProbe.swift               # Preflight health checks & OS process/sysctl queries
      LlamaMetricsParser.swift        # /health + Prometheus /metrics parser
      ProcessController.swift         # Actor: serialized spawn, reuse, graceful SIGTERM->SIGKILL
      TelemetryLogger.swift           # Actor: rotating JSONL event logger
      DiagnosticsExporter.swift       # Unified diagnostic report builder
  coldstart-cli/ColdstartCLI.swift    # Native CLI binary (~/.coldstart/bin/coldstart)
  ColdstartApp/                       # Native SwiftUI macOS app (Coldstart.app)
Tests/
  ColdstartCoreTests/                 # Unit, hardware matrix, concurrency & lifecycle tests
```

## Runtime State (`~/.coldstart/`)
- `bin/coldstart` — installed native CLI executable
- `config.json` — atomic JSON config shared by GUI and CLI
- `runtime/llama.cpp/` — managed Metal build of `llama.cpp` HEAD (when built by `coldstart setup`)
- `models/Muse-Glimmer-1.5-30B-GGUF/` — downloaded GGUF weights & optional `mmproj`
- `run/server.json` — active server lease (`pid`, `port`, `configFingerprint`, `startedAt`)
- `logs/events.jsonl` — rotating structured telemetry log (2 MB cap)
- `logs/llama-server.log` — raw `llama-server` stdout/stderr
