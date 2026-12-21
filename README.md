# Coldstart

**Run any Hugging Face GGUF model (defaulting to Meta's Muse Glimmer 1.5 30B) completely offline on Apple Silicon, wired into Claude Code, Direct Chat, or a local API server in one command.**

Coldstart is a native, zero-dependency macOS app (`Coldstart.app`) and CLI (`coldstart`) built in **100% Swift** for M1-M5 Macs (16 GB-128 GB+ unified memory). It auto-detects your Apple Silicon chip and RAM, compiles `llama.cpp` with Metal, downloads **Muse Glimmer 1.5** by default (or **any GGUF model from a Hugging Face link**), and launches **offline Claude Code** (or T3 Code / OpenCode / direct chat) with KV prefix caching preserved.

> **Using an AI coding agent?** Point Claude Code, Codex, Cursor, or Antigravity at this repo and say *"install Coldstart on my Mac"*. See [llms.txt](llms.txt) and [AGENTS.md](AGENTS.md) for the deterministic agent runbook.

---

## Why Coldstart?

- **True "cloud-down" offline fallback:** Keep shipping code on Rust, Swift, Kotlin, TypeScript, and infra repos with zero internet and zero API keys.
- **Native macOS Dock App + CLI (no Electron, no Python venvs):** Compiled `arm64` SwiftUI app (~700 KB) with clickable presets (**Fast / Balanced / Deep / Max Context**), live RAM gauge, one-click Metal wired-memory boost, pinned workspaces, and a real-time **Diagnostics** tab (Prometheus `tok/s`, RSS RAM, KV cache %, logs).
- **Any Hugging Face GGUF model (Muse Glimmer 1.5 default):** Paste any Hugging Face file URL (`/blob/` or `/resolve/`), repo URL (`https://huggingface.co/owner/repo`), `owner/repo:Q4_K_M`, or local `.gguf` file. Coldstart auto-selects the best quant for your Mac's RAM and downloads with resume + byte verification.
- **Hardware-aware auto-setup:** Inspects your exact Mac (M1–M5 Base/Pro/Max/Ultra, RAM, P/E cores, free disk) and selects the right GGUF quant, vision (`mmproj`) toggle, context window (32K–1M), KV precision, and thread counts automatically.
- **Fixes the 90% Claude Code local slowdown:** Automatically disables Claude Code's per-turn billing attribution header (`CLAUDE_CODE_ATTRIBUTION_HEADER=0`), pins all Opus/Sonnet/Haiku/Subagent slots to your local model, syncs `CLAUDE_CODE_MAX_CONTEXT_TOKENS`, and configures `llama-server` with `--parallel 1 --ctx-checkpoints 32` so multi-turn coding reuses 100% of the cached system prompt.
- **Race-free lifecycle & full telemetry:** Swift `actor`-managed server lease (`~/.coldstart/run/server.json`), PID + process-identity verification (never kills unrelated apps on `:8080`), automatic RAM cleanup on exit, and rotating JSONL telemetry (`~/.coldstart/logs/events.jsonl`).

---

## Quick Install (Plug & Play)

Requires **Apple Silicon Mac (macOS 14+)**, **Xcode Command Line Tools** (`xcode-select --install`), and **`cmake`** (`brew install cmake`).

### Option 1: One-Command Installer

```bash
curl -fsSL https://raw.githubusercontent.com/alejandromorenomo/coldstart/main/install.sh | bash
```

### Option 2: Clone & Run Locally
```bash
git clone https://github.com/alejandromorenomo/coldstart.git
cd coldstart
./install.sh
```

**What `install.sh` does:**
1. Verifies Apple Silicon (`arm64`) and Swift toolchain.
2. Runs the `ColdstartCoreTests` unit & concurrency test suite.
3. Compiles native `arm64` release binaries (`coldstart` CLI + `ColdstartApp`).
4. Generates the macOS `.icns` icon, packages and signs **`Coldstart.app`** into `/Applications` (or `~/Applications` if `/Applications` is not writable).
5. Installs `~/.coldstart/bin/coldstart` and adds it to `~/.zshrc`.
6. Runs **`coldstart setup`**, which detects your Mac, builds `llama.cpp` HEAD with Metal, and downloads the matched Muse Glimmer 1.5 GGUF (resumable, verified against remote `Content-Length`).

*(Want to install the app first and download the 12–18 GiB model later from inside the GUI? Run `./install.sh --no-setup`.)*

### Option 3: Let Your AI Agent Install It
Paste this into Claude Code, Codex, Cursor, or Antigravity:
> *"Clone `https://github.com/alejandromorenomo/coldstart`, follow `AGENTS.md` to build and install Coldstart, show me `coldstart hardware`, and once I confirm, run `coldstart setup` and `coldstart doctor`."*

---

## Hardware Auto-Tuning Matrix (Apple Silicon)

Coldstart reads `machdep.cpu.brand_string`, `hw.memsize`, `hw.perflevel0/1.physicalcpu`, and free disk space to configure itself automatically:

| Mac Unified Memory | Auto-Selected Quant | Vision (`mmproj`) | Default Context | KV Cache | Typical Decode Speed* |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **16 GB** | `UD-Q2_K_XL` (~11.6 GiB) | Off (`--no-mmproj`) | 32K | `q4_0` | ~6–8 tok/s (emergency fit) |
| **24 GB** (e.g. Base M4/M5) | `UD-Q4_K_XL` (~14.6 GiB) | Off (`--no-mmproj`) | 128K | `q8_0` | **~8 tok/s** (M5 153 GB/s) |
| **32–36 GB** (M4/M5 Pro) | `UD-Q4_K_XL` (~14.6 GiB) | On (+3.6 GiB) | 128K (up to 512K) | `q8_0` | **~14–16 tok/s** (273–307 GB/s) |
| **48 GB+** (M4/M5 Max) | `UD-Q4_K_XL` (~14.6 GiB) | On (+3.6 GiB) | 256K–1M | `q8_0` | **~28–32 tok/s** (546–614 GB/s) |

*\*Raw dense decode speed scales with unified memory bandwidth. Muse Glimmer 1.5 uses 39 Sliding Window Attention layers (2K window) + only 13 Global Attention layers, keeping 128K `q8_0` KV cache to just ~0.85 GiB.*

---

## Usage

### macOS Dock App (`Coldstart.app`)
Open **Coldstart** from `/Applications` or `~/Applications` (drag to your Dock for 1-click access):
- **Launcher tab:** Switch between installed models or click **`+ Hugging Face…`** / **`Local .gguf…`** to add any model from a Hugging Face link; pick a preset (**Fast**, **Balanced**, **Deep**, **Max Context**), fine-tune **Effort / Context / KV Cache**, pin project folders (`+ Pin Folder…`), choose **Claude Code / Direct Chat / API Server**, and hit **Launch in Terminal** (or `Return`).
- **Diagnostics tab:** Live prefill & decode `tok/s`, process RSS RAM, KV cache %, 7-point preflight health checks, live event/server log stream, one-click **Copy Report**, and **Stop Server**.

### Bring Any Model from Hugging Face
```bash
# Paste a Hugging Face repo URL (Coldstart picks the best quant for your Mac's RAM)
coldstart add https://huggingface.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF

# Or paste a direct GGUF file link (/blob/ or /resolve/), or owner/repo:quant shorthand
coldstart add bartowski/DeepSeek-R1-Distill-Qwen-32B-GGUF:Q4_K_M

# Or register a local .gguf file already on disk
coldstart add ~/Downloads/my-model-Q4_K_M.gguf

# Switch between Muse Glimmer 1.5 and any installed model
coldstart models
coldstart use muse-glimmer-1.5
```

### CLI Reference
```bash
coldstart hardware                 # Show detected Apple Silicon specs & recommended setup
coldstart setup                    # Compile llama.cpp w/ Metal + download default Muse Glimmer 1.5
coldstart add <hf-url|repo|file>   # Download & activate any Hugging Face GGUF or local model
coldstart models                   # List installed/configured models
coldstart use <model-id>           # Switch active model
coldstart remove <id> [--delete-file]
coldstart doctor                   # 7-point preflight check (exit 0 = ready)
coldstart run                      # Launch saved workspace, model & preset in Terminal
coldstart fast ~/path/to/repo      # Quick low-effort 64K session (--no-reasoning-preserve)
coldstart deep ~/path/to/repo      # High-effort 128K reasoning session
coldstart max  ~/path/to/repo      # 256K context with compact q4_0 KV cache
coldstart server                   # Local OpenAI + Anthropic API server only (:8080)
coldstart status                   # Live Prometheus metrics (tok/s, RSS, KV cache)
coldstart stop                     # Gracefully stop managed llama-server and free RAM
coldstart logs                     # Tail llama-server logs
coldstart diag                     # Export full diagnostic report
```

### Connecting T3 Code, OpenCode, or Other Harnesses
Run `coldstart server` (or select **API Server** in `Coldstart.app`) and point any compatible tool at:
- **OpenAI-compatible base URL:** `http://127.0.0.1:8080/v1`
- **Anthropic-compatible base URL:** `http://127.0.0.1:8080`
- **Model ID:** `muse-glimmer-1.5`
- **Prometheus metrics:** `http://127.0.0.1:8080/metrics`

---

## Development & Testing

```bash
make test       # Run ColdstartCoreTests (hardware matrix, atomic concurrency, process lifecycle)
make build      # Compile release arm64 binaries
make install    # Test + release build + package & sign Coldstart.app
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for system design, [AGENTS.md](AGENTS.md) for agent workflows, and [llms.txt](llms.txt) for a machine-readable index.

## Disclaimer

Coldstart is independent open-source software provided **"as is"** under the MIT License; use at your own risk. It compiles third-party software (`llama.cpp`), downloads third-party model weights (Meta's Muse Glimmer 1.5 / Unsloth GGUF quantizations), and optionally adjusts macOS's temporary Metal wired-memory limit (`sysctl iogpu.wired_limit_mb`, which resets on reboot). Please review [install.sh](install.sh) before running it, and respect the licenses of all upstream models and tools. Not affiliated with Meta, Anthropic, or Apple.

## License

MIT (see [LICENSE](LICENSE)).
