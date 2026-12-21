#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Coldstart — Plug-and-Play Installer for Apple Silicon Macs
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/alejandromorenomo/coldstart/main/install.sh | bash
#   # or locally from a cloned repo:
#   ./install.sh [--no-setup] [--skip-tests]
# ==============================================================================

REPO_URL="${COLDSTART_REPO_URL:-https://github.com/alejandromorenomo/coldstart.git}"
SRC_DIR="$HOME/.coldstart/src"
RUN_SETUP=1
RUN_TESTS=1

for arg in "$@"; do
  case "$arg" in
    --no-setup) RUN_SETUP=0 ;;
    --skip-tests) RUN_TESTS=0 ;;
  esac
done

echo ""
echo "  COLDSTART — Bare-metal offline AI workstation for Apple Silicon"
echo "  ───────────────────────────────────────────────────────────────"
echo ""

# 1. Verify macOS + Apple Silicon
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: Coldstart requires macOS 14+ on Apple Silicon." >&2
  exit 1
fi
if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Error: Coldstart is built for Apple Silicon (arm64) Macs." >&2
  exit 1
fi

# 2. Verify Swift toolchain (Xcode CLT)
if ! command -v swift >/dev/null 2>&1; then
  echo "Swift toolchain not found. Triggering Xcode Command Line Tools install..."
  xcode-select --install || true
  echo "Re-run this installer once Xcode Command Line Tools finishes installing."
  exit 1
fi

# 3. Determine source tree (local checkout vs remote clone)
if [[ -f "./Package.swift" ]] && grep -q 'name: "Coldstart"' ./Package.swift; then
  WORK_DIR="$(pwd)"
else
  mkdir -p "$HOME/.coldstart"
  if [[ -d "$SRC_DIR/.git" ]]; then
    echo "==> Updating Coldstart source in $SRC_DIR..."
    git -C "$SRC_DIR" pull --ff-only
  else
    echo "==> Cloning Coldstart into $SRC_DIR..."
    git clone --depth 1 "$REPO_URL" "$SRC_DIR"
  fi
  WORK_DIR="$SRC_DIR"
fi

cd "$WORK_DIR"

# 4. Run tests + compile release binaries
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/swift-module-cache}"
if [[ "$RUN_TESTS" == "1" ]]; then
  echo "==> Running unit & concurrency tests..."
  swift test --disable-sandbox
fi

echo "==> Compiling native arm64 release binaries..."
swift build -c release --disable-sandbox

# 5. Bundle Coldstart.app & install CLI
bash scripts/bundle-app.sh

# 6. Ensure ~/.coldstart/bin is on PATH in ~/.zshrc
ZSHRC="$HOME/.zshrc"
PATH_LINE='export PATH="$HOME/.coldstart/bin:$PATH"'
if [[ -f "$ZSHRC" ]]; then
  if ! grep -Fq '.coldstart/bin' "$ZSHRC"; then
    printf '\n# Coldstart offline AI CLI\n%s\n' "$PATH_LINE" >> "$ZSHRC"
    echo "==> Added ~/.coldstart/bin to $ZSHRC"
  fi
else
  printf '# Coldstart offline AI CLI\n%s\n' "$PATH_LINE" > "$ZSHRC"
  echo "==> Created $ZSHRC with ~/.coldstart/bin on PATH"
fi

# 7. Auto-detect Mac hardware, compile llama.cpp with Metal, and download Muse Glimmer 1.5
if [[ "$RUN_SETUP" == "1" ]]; then
  echo ""
  echo "==> Running hardware-tuned auto-setup (llama.cpp + Muse Glimmer 1.5)..."
  "$HOME/.coldstart/bin/coldstart" setup
fi

echo ""
echo "  ✓ Coldstart installed!"
echo "    • Open Coldstart.app from Applications / Spotlight (or drag to your Dock)"
echo "    • Or run in any new terminal: coldstart run"
echo ""
