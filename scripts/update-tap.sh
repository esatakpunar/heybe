#!/bin/bash
# Points the Homebrew cask at the version in VERSION. Run it after the GitHub
# release is up, then commit and push the tap.
# Usage: update-tap.sh path/to/homebrew-heybe
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"; CASK="${1:?Usage: update-tap.sh path/to/homebrew-heybe}/Casks/heybe.rb"
[ -f "$CASK" ] || { echo "No cask at $CASK" >&2; exit 1; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
# The checksum of what people really download.
curl -fsSL --retry 5 --retry-all-errors --connect-timeout 10 -o "$WORK/heybe.dmg" \
  "https://github.com/esatakpunar/heybe/releases/download/v$VERSION/Heybe-$VERSION.dmg"
xcrun stapler validate -q "$WORK/heybe.dmg"
SHA="$(shasum -a 256 "$WORK/heybe.dmg" | cut -d' ' -f1)"
sed -E -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$CASK"
grep -q "version \"$VERSION\"" "$CASK" && grep -q "$SHA" "$CASK" || { echo "The cask was not updated" >&2; exit 1; }
echo "The cask offers $VERSION"
