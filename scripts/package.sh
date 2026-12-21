#!/bin/bash
# Packages dist/SkydiveVoice.app as a zip and a drag-to-Applications disk image, using tools that ship with macOS.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="0.3.1"
[ -d "dist/SkydiveVoice.app" ] || { echo "Build first: scripts/build-app.sh" >&2; exit 1; }

rm -f "dist/SkydiveVoice-$VERSION.zip" "dist/SkydiveVoice-$VERSION.dmg"
ditto -c -k --keepParent "dist/SkydiveVoice.app" "dist/SkydiveVoice-$VERSION.zip"

STAGE="$(mktemp -d)"
ditto "dist/SkydiveVoice.app" "$STAGE/SkydiveVoice.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Skydive Voice" -srcfolder "$STAGE" -ov -format UDZO "dist/SkydiveVoice-$VERSION.dmg"
rm -rf "$STAGE"

ls -lh "dist/SkydiveVoice-$VERSION.zip" "dist/SkydiveVoice-$VERSION.dmg" | awk '{print $5, $9}'
