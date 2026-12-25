#!/bin/bash
# Makes a disk image with an app beside a link to Applications.
# Usage: make-dmg.sh Heybe.app Heybe-1.2.3.dmg [signing identity]
set -euo pipefail
APP="$1"; OUT="$2"; IDENTITY="${3:-}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/disk"
ditto "$APP" "$WORK/disk/Heybe.app"
ln -s /Applications "$WORK/disk/Applications"
# Window size and icon places, as Finder stores them.
cp "$(dirname "$0")/dmg-layout.bin" "$WORK/disk/.DS_Store"
hdiutil create -quiet -volname Heybe -srcfolder "$WORK/disk" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$WORK/out.dmg"
if [ -n "$IDENTITY" ]; then codesign --timestamp --sign "$IDENTITY" "$WORK/out.dmg"; fi
hdiutil verify -quiet "$WORK/out.dmg"
mv -f "$WORK/out.dmg" "$OUT"
