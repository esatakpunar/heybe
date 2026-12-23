#!/bin/bash
# Packages the version in VERSION as a universal zip with its checksum in
# build/release. It does not tag, push or publish anything.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes first: a release must match a commit" >&2; exit 1; }
VERSION="$(cat VERSION)"; OUT="$PWD/build/release"; ZIP="Heybe-$VERSION.zip"
mkdir -p "$OUT"
HEYBE_ARCHS="arm64 x86_64" HEYBE_APP="$OUT/Heybe.app" bash scripts/build-community.sh
BINARY="$OUT/Heybe.app/Contents/MacOS/Heybe"
[ "$(lipo -archs "$BINARY" | tr ' ' '\n' | sort | xargs)" = "arm64 x86_64" ] || { echo "Not a universal build" >&2; exit 1; }
if grep -rqaF "$HOME" "$OUT/Heybe.app"; then echo "The app contains a path from this Mac" >&2; exit 1; fi
rm -f "$OUT/$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$OUT/Heybe.app" "$OUT/$ZIP"
# What people download is the zip, so check what comes out of it.
CHECK="$(mktemp -d)"; trap 'rm -rf "$CHECK"' EXIT
ditto -x -k "$OUT/$ZIP" "$CHECK"
codesign --verify --deep --strict "$CHECK/Heybe.app"
(cd "$OUT" && shasum -a 256 "$ZIP" | tee "$ZIP.sha256")
echo "Packaged: $OUT/$ZIP from $(git rev-parse --short HEAD)"
