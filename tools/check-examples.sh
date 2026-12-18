#!/bin/sh
set -eu

AVANT="${AVANT:-../avant/bin/avant-c-llvm}"

echo "Checking formatting..."
"$AVANT" format . --check

echo "Type-checking examples..."
"$AVANT" check examples/*.av

echo "Type-checking README Quick Start..."
TMP_QS="_readme_quickstart_check.av"
trap 'rm -f "$TMP_QS"' EXIT
awk '/^```avant/{flag=1; next} /^```/{if(flag) exit} flag{print}' README.md > "$TMP_QS"
"$AVANT" check "$TMP_QS"
rm -f "$TMP_QS"

echo "Running test suite..."
"$AVANT" test

echo "ALL CHECKS PASSED"
