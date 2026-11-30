#!/usr/bin/env bash
# Fails if line coverage is below 90% for the security- and policy-critical
# files (design item 29a). Reads only the LanLinkTests target's entries:
# the app sources are compiled into the test bundle, so the app target's
# copy of the same files always shows 0%. Missing files are skipped.
set -euo pipefail

RESULT="${1:?usage: check_coverage.sh <path/to/tests.xcresult>}"
THRESHOLD="${COVERAGE_THRESHOLD:-0.90}"
FILES=(HandshakeV2.swift Sealer.swift SafetyCode.swift MessageRouter.swift Ordering.swift RosterReducer.swift)

REPORT="$(xcrun xccov view --report --json "$RESULT")"
failed=0
for file in "${FILES[@]}"; do
  coverage="$(echo "$REPORT" | jq -r --arg f "$file" '
    [.targets[] | select(.name | startswith("LanLinkTests")) | .files[] | select(.name == $f) | .lineCoverage] | first // empty')"
  if [ -z "$coverage" ]; then
    echo "skip  $file (not in this build)"
    continue
  fi
  pct="$(awk -v c="$coverage" 'BEGIN { printf "%.1f", c * 100 }')"
  if awk -v c="$coverage" -v t="$THRESHOLD" 'BEGIN { exit !(c < t) }'; then
    echo "FAIL  $file $pct%"
    failed=1
  else
    echo "ok    $file $pct%"
  fi
done
exit $failed
