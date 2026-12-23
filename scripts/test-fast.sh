#!/bin/bash
# Runs the XCTest suite with one process per class, several at a time, and checks that every listed test ran.
# Usage: bash scripts/test-fast.sh [ClassName ...]
# KNOWN_FAILURES="Class/testName ..." reports those failures without failing.
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/.build/test-fast"; JOBS="${JOBS:-6}"
rm -rf "$OUT"; mkdir -p "$OUT"
swift build --build-tests >"$OUT/build.log" 2>&1 || { grep -E 'error:' "$OUT/build.log" | sort -u | head -40; tail -5 "$OUT/build.log"; exit 1; }
swift test list --skip-build 2>/dev/null | grep '/' >"$OUT/list"
if [ $# -gt 0 ]; then
  for name in "$@"; do grep -E "\.$name/" "$OUT/list" || { echo "No such test class: $name" >&2; exit 2; }; done >"$OUT/selected"
  [ "${PIPESTATUS[0]}" = 0 ] || exit 2
else cp "$OUT/list" "$OUT/selected"; fi
expected=$(wc -l <"$OUT/selected" | tr -d ' ')
[ "$expected" -gt 0 ] || { echo "No tests selected" >&2; exit 2; }
BUNDLE=$(ls -d .build/debug/*PackageTests.xctest | head -1)
# One process per class, at most 12 tests each, from a shared queue: a slow or
# large class cannot hold up the rest.
sort "$OUT/selected" | awk -F/ '{ if ($1 != c || n == 12) { if (line) print line; line = $0; c = $1; n = 1 } else { line = line "," $0; n++ } } END { print line }' >"$OUT/groups"
export OUT BUNDLE
xargs -S 100000 -P "$JOBS" -I{} sh -c 'xcrun xctest -XCTest "$1" "$BUNDLE" >"$OUT/class-$$.log" 2>&1' _ {} <"$OUT/groups"
cat "$OUT"/class-*.log >"$OUT/all.log"
grep -E "^Test Case .* (passed|failed|skipped) \(" "$OUT/all.log" >"$OUT/results"
ran=$(wc -l <"$OUT/results" | tr -d ' ')
sed -nE "s/^Test Case '-\[[^.]*\.([^ ]+) ([^]]+)\]' failed.*/\1\/\2/p" "$OUT/results" | sort -u >"$OUT/failed"
status=0; unexpected=0
while read -r name; do
  case " ${KNOWN_FAILURES:-} " in
    *" $name "*) echo "known failure: $name" ;;
    *) echo "FAILED: $name"; unexpected=$((unexpected + 1)); status=1 ;;
  esac
done <"$OUT/failed"
[ "$unexpected" = 0 ] || grep -hE 'error: ' "$OUT/all.log" | cut -c1-400
[ "$ran" = "$expected" ] || { echo "Only $ran of $expected tests finished"; grep -hE 'Fatal error|crashed|signal' "$OUT/all.log" | head; status=1; }
echo "$ran/$expected tests ran, $(wc -l <"$OUT/failed" | tr -d ' ') failed ($unexpected unexpected)"
exit $status
