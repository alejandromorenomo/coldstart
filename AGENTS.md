# AGENTS.md — Runbook for AI Coding Agents

This file gives AI coding agents (Claude Code, Codex, Cursor, Antigravity, OpenCode, etc.) deterministic instructions for installing, verifying, troubleshooting, or contributing to **Coldstart**.

---

## 1. Installing Coldstart for a User

When a user asks you to install Coldstart on their Mac, execute these steps in order:

### Step 1: Preflight Check
```bash
uname -sm                               # Must be: Darwin arm64
command -v swift git cmake curl         # cmake is required to compile llama.cpp
```
- If `swift` is missing, instruct the user to run `xcode-select --install`.
- If `cmake` is missing, install with `brew install cmake` (or ask user permission).

### Step 2: Build, Test, and Install the App + CLI
From the repository root:
```bash
./install.sh --no-setup
```
- Runs `swift test` (13 unit & concurrency tests).
- Builds release `arm64` binaries (`coldstart` CLI + `ColdstartApp`).
- Packages & ad-hoc signs `Coldstart.app` into `/Applications` (or `~/Applications` if `/Applications` is not writable).
- Installs CLI to `~/.coldstart/bin/coldstart` and appends it to `~/.zshrc`.

### Step 3: Check Hardware Tier & Confirm Download
```bash
~/.coldstart/bin/coldstart hardware
```
Review the output with the user (it reports chip, RAM, free disk space, recommended Muse Glimmer 1.5 quant size, and estimated decode tok/s). Note that model downloads are **11.6–18.2 GiB**.

### Step 4: Provision `llama.cpp` + Model Weights
For the default model (**Muse Glimmer 1.5**, auto-tuned to the Mac's RAM):
```bash
~/.coldstart/bin/coldstart setup
```
Or to install **any Hugging Face GGUF model** instead (accepts `/blob/` URLs, `/resolve/` URLs, repo URLs, `owner/repo:quant`, or local `.gguf` paths):
```bash
~/.coldstart/bin/coldstart add "<huggingface-url-or-owner/repo>"
```
- Idempotent: reuses existing `llama-server`/`llama-cli` binaries and resumes/verifies existing GGUF downloads (checks both `~/.coldstart/models/` and `~/models/`).
- Switch models anytime via `coldstart models` and `coldstart use <model-id>`.

### Step 5: Verify Ready State
```bash
~/.coldstart/bin/coldstart doctor
```
- Exit code `0`: Ready to use. Launch `Coldstart.app` via `open /Applications/Coldstart.app` (or `open ~/Applications/Coldstart.app`).
- Exit code `1`: Inspect `[FAIL]` rows in stdout.

---

## 2. Troubleshooting & Diagnostics

Always start debugging with:
```bash
~/.coldstart/bin/coldstart diag
```
Key runtime files under `~/.coldstart/`:
- `~/.coldstart/config.json` — Active settings (`quant`, `enableVision`, `effort`, `contextSize`, `kvType`, `mode`, `port`, `projectDir`, `pinnedWorkspaces`).
- `~/.coldstart/run/server.json` — Active server lease (`pid`, `port`, `configFingerprint`, `startedAt`).
- `~/.coldstart/logs/events.jsonl` — Structured JSONL telemetry (`server_starting`, `server_ready`, `server_failed`, `port_conflict`, `session_started`, `server_stopped`).
- `~/.coldstart/logs/llama-server.log` — Raw `llama-server` output.

Common failure modes:
1. **`port_conflict` on port 8080:** Coldstart refuses to kill non-`llama-server` processes. Either stop the other process or change `"port"` in `~/.coldstart/config.json`.
2. **Swapping / OOM on 24 GB Mac:** Ensure `"enableVision": false`, `"kvType": "q8_0"` (or `"q4_0"` for 256K), and optionally raise macOS Metal wired memory limit: `sudo sysctl iogpu.wired_limit_mb=20480` (resets on reboot).
3. **Slow multi-turn Claude Code latency:** Coldstart sets `CLAUDE_CODE_ATTRIBUTION_HEADER=0`, `--parallel 1`, and `--ctx-checkpoints 32` automatically. Verify in `llama-server.log` that turn 2+ prints `selected slot by LCP similarity ... f_keep = 1.000`.
4. **Sandbox / Metal init errors:** Running `llama-server` inside a restricted macOS sandbox blocks Metal GPU queues (`ggml_metal_init: failed to create command queue`). Run outside the sandbox.

---

## 3. Contributing to Coldstart

### Architecture Rules
- **Keep `ColdstartCore` UI-free:** No `AppKit` or `SwiftUI` imports inside `Sources/ColdstartCore/`.
- **Zero hardcoded user paths:** Never reference usernames, personal directories, or fixed Homebrew paths without fallback resolution via `RuntimePaths`.
- **Atomic file writes only:** Persist state via write-to-temp + kernel-atomic `Darwin.rename(2)` (avoid `FileManager.replaceItemAt` under concurrency).
- **Safe process ownership:** Never send signals to a PID without verifying `SystemProbe.processCommand(pid:)` matches `llama-server`.
- **Zero compiler warnings:** All PRs must pass `make test` and `make build` cleanly.

### Dev Commands
```bash
make test      # Run ColdstartCoreTests (unit, hardware advisor, concurrency, process lifecycle)
make build     # Release arm64 build
make install   # Test + release build + package & sign Coldstart.app
```
