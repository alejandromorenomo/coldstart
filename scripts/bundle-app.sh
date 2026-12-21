#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_BIN="$ROOT/.build/release"
CLI_DEST="$HOME/.coldstart/bin/coldstart"

# Install into /Applications if writable, otherwise ~/Applications
if [[ -n "${COLDSTART_APP_DIR:-}" ]]; then
  APP_DIR="$COLDSTART_APP_DIR"
elif [[ -w "/Applications" ]]; then
  APP_DIR="/Applications"
else
  APP_DIR="$HOME/Applications"
fi
APP_BUNDLE="$APP_DIR/Coldstart.app"

mkdir -p "$HOME/.coldstart/bin" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "==> Installing CLI to $CLI_DEST"
cp "$BUILD_BIN/coldstart" "$CLI_DEST"
chmod +x "$CLI_DEST"

echo "==> Packaging $APP_BUNDLE"
cp "$BUILD_BIN/ColdstartApp" "$APP_BUNDLE/Contents/MacOS/Coldstart"
chmod +x "$APP_BUNDLE/Contents/MacOS/Coldstart"

echo "==> Generating Coldstart AppIcon.icns"
python3 "$ROOT/scripts/generate-icon.py" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Coldstart</string>
  <key>CFBundleExecutable</key>
  <string>Coldstart</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>dev.coldstart.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Coldstart</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "==> Signing $APP_BUNDLE (ad-hoc)"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "==> Installed:"
echo "    CLI: $CLI_DEST"
echo "    App: $APP_BUNDLE"
