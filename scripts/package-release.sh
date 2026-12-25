#!/bin/bash
# Packages the version in VERSION as a universal disk image for people and a zip
# for in-app updates, with their checksums and the
# signed update feed in build/release. It does not tag, push or publish anything.
# Needs Heybe's signing certificate and update key in the Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes first: a release must match a commit" >&2; exit 1; }
VERSION="$(cat VERSION)"; OUT="$PWD/build/release"; ZIP="Heybe-$VERSION.zip"; DMG="Heybe-$VERSION.dmg"
mkdir -p "$OUT"
HEYBE_SIGNED=1 HEYBE_ARCHS="arm64 x86_64" HEYBE_APP="$OUT/Heybe.app" bash scripts/build-community.sh
BINARY="$OUT/Heybe.app/Contents/MacOS/Heybe"
[ "$(lipo -archs "$BINARY" | tr ' ' '\n' | sort | xargs)" = "arm64 x86_64" ] || { echo "Not a universal build" >&2; exit 1; }
if grep -rqaF "$HOME" "$OUT/Heybe.app"; then echo "The app contains a path from this Mac" >&2; exit 1; fi
rm -f "$OUT/$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$OUT/Heybe.app" "$OUT/$ZIP"
# Updates install what comes out of the zip, so check that.
CHECK="$(mktemp -d)"; trap 'rm -rf "$CHECK"' EXIT
ditto -x -k "$OUT/$ZIP" "$CHECK"
codesign --verify --deep --strict "$CHECK/Heybe.app"
CERTIFICATE="$(sed -n 's/^CERTIFICATE=//p' scripts/build-community.sh)"
bash scripts/make-dmg.sh "$CHECK/Heybe.app" "$OUT/$DMG" "$CERTIFICATE"
MOUNT="$CHECK/mount"; hdiutil attach -quiet -readonly -nobrowse -mountpoint "$MOUNT" "$OUT/$DMG"
codesign --verify --deep --strict "$MOUNT/Heybe.app" && [ "$(readlink "$MOUNT/Applications")" = /Applications ] || { hdiutil detach -quiet "$MOUNT"; echo "The disk image is damaged" >&2; exit 1; }
hdiutil detach -quiet "$MOUNT"
(cd "$OUT" && for FILE in "$ZIP" "$DMG"; do shasum -a 256 "$FILE" | tee "$FILE.sha256"; done)
# The feed lists only this version: Sparkle needs nothing older.
FEED="$CHECK/feed"; mkdir "$FEED"; cp "$OUT/$ZIP" "$FEED/"
"$PWD/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" --account heybe --maximum-deltas 0 \
  --download-url-prefix "https://github.com/esatakpunar/heybe/releases/download/v$VERSION/" \
  --link "https://esatakpunar.github.io/heybe/" \
  --full-release-notes-url "https://github.com/esatakpunar/heybe/releases" "$FEED"
grep -q 'sparkle:edSignature=' "$FEED/appcast.xml" || { echo "The update is not signed" >&2; exit 1; }
grep -q 'sparkle-signatures' "$FEED/appcast.xml" || { echo "The feed is not signed" >&2; exit 1; }
cp "$FEED/appcast.xml" "$OUT/appcast.xml"
echo "After the GitHub release is up, run scripts/update-site-release.sh, commit site/ and push it."
echo "Packaged: $OUT/$ZIP from $(git rev-parse --short HEAD)"
