#!/usr/bin/env bash
#
# 100% line-coverage gate for Open Caffeine's logic files.
# Regenerates the project, runs the test suite with coverage, and fails if any
# non-excluded source file under OpenCaffeine/ or Shared/ is below 100% (see Scripts/coverage_check.py).
#
# Usage:  Scripts/coverage-gate.sh
set -euo pipefail

cd "$(dirname "$0")/.."
REPO="$(pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
RESULT="$WORK/coverage.xcresult"

echo "▸ Generating project + running tests with coverage…"
xcodegen generate >/dev/null
if ! xcodebuild -project OpenCaffeine.xcodeproj -scheme OpenCaffeine \
    -destination 'platform=macOS' -enableCodeCoverage YES \
    -resultBundlePath "$RESULT" test >"$WORK/test.log" 2>&1; then
    grep -E 'error:|failed |\*\* TEST FAILED' "$WORK/test.log" | tail -40 >&2 || true
    tail -15 "$WORK/test.log" >&2
    exit 1
fi
grep 'Executed .* tests.*failures' "$WORK/test.log" | tail -1 || true

xcrun xccov view --report --json "$RESULT" | REPO="$REPO" python3 Scripts/coverage_check.py
