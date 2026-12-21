#!/bin/bash
# Copies dist/SkydiveVoice.app into ~/Applications (no administrator rights needed).
#   scripts/install.sh              # installs to ~/Applications
#   DEST=/Applications scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

DEST="${DEST:-$HOME/Applications}"
[ -d "dist/SkydiveVoice.app" ] || { echo "Build first: scripts/build-app.sh" >&2; exit 1; }
if pgrep -x skydive-voice >/dev/null 2>&1; then
  echo "Skydive Voice is running. Quit it from its menu bar icon (click it, then Quit Skydive Voice), then run this again." >&2
  exit 1
fi
mkdir -p "$DEST"
rm -rf "$DEST/SkydiveVoice.app"
ditto "dist/SkydiveVoice.app" "$DEST/SkydiveVoice.app"
echo "Installed $DEST/SkydiveVoice.app"
echo "Open it with:  open \"$DEST/SkydiveVoice.app\""
echo "Command line:  \"$DEST/SkydiveVoice.app/Contents/MacOS/skydive-voice\" help"
