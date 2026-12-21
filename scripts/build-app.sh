#!/bin/bash
# Builds dist/SkydiveVoice.app with the Swift toolchain already on the Mac (Command Line Tools is enough).
# No downloads, no dependencies.
#
#   scripts/build-app.sh
#   SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/build-app.sh   # keeps macOS permissions across rebuilds
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="0.3.1"
BUNDLE_ID="${BUNDLE_ID:-xyz.saksijas.SkydiveVoice}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"   # "-" = ad-hoc signature
APP="dist/SkydiveVoice.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/skydive-voice"

rm -rf "dist/SkydiveVoice.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/skydive-voice"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>skydive-voice</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleName</key><string>Skydive Voice</string>
    <key>CFBundleDisplayName</key><string>Skydive Voice</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>Unofficial. Not affiliated with OpenAI or ElevenLabs.</string>
</dict>
</plist>
PLIST

codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1)), signed with: $([ "$SIGN_IDENTITY" = "-" ] && echo "ad-hoc signature" || echo "$SIGN_IDENTITY")"
