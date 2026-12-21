#!/bin/sh
set -eu

AVANT="${AVANT:-../avant/bin/avant-c-llvm}"
JOBS="${JOBS:-8}"
MUTATE_MIN="${MUTATE_MIN:-80}"
MUTATE_FILTER="${MUTATE_FILTER:-alumna/types.av:alumna/mail.av:alumna/engine.av:alumna/connections.av:alumna/query.av:alumna/formats.av:alumna/cache.av:alumna/static.av:alumna/trust.av:alumna/router.av}"

cleanup() {
  rm -rf coverage _readme_quickstart_check.av
}
trap cleanup EXIT

echo "==> Checking formatting..."
"$AVANT" format . --check

echo "==> Type-checking examples..."
"$AVANT" check examples/*.av

echo "==> Type-checking README Quick Start..."
awk '/^```avant/{flag=1; next} /^```/{if(flag) exit} flag{print}' README.md > _readme_quickstart_check.av
"$AVANT" check _readme_quickstart_check.av
rm -f _readme_quickstart_check.av

echo "==> Tier 1: Bottom-up unit tests (with full uncovered line reporting)..."
"$AVANT" test tests/unit --jobs "$JOBS" --coverage --coverage-full-lines

echo "==> Tier 2: Top-down API / HTTP / WebSocket tests (with full uncovered line reporting)..."
"$AVANT" test tests/api --jobs "$JOBS" --coverage --coverage-full-lines

echo "==> Tier 3: Unit mutation testing (floor: ${MUTATE_MIN}%)..."
"$AVANT" test tests/unit --jobs "$JOBS" --mutate --mutate-filter "$MUTATE_FILTER" --mutate-min "$MUTATE_MIN"

echo "ALL 3 VERIFICATION TIERS PASSED"
