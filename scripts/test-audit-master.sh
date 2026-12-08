#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

for command_name in bash flutter dart python3 git; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "ERROR: required command not found: $command_name" >&2
    exit 2
  fi
done

if [[ ! -f scripts/test-full.sh ]]; then
  echo "ERROR: scripts/test-full.sh is missing" >&2
  exit 2
fi
if [[ ! -f tool/coverage_audit.py ]]; then
  echo "ERROR: tool/coverage_audit.py is missing" >&2
  exit 2
fi

STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$ROOT/audit_reports/test_master/$STAMP"
mkdir -p "$OUT"

{
  echo "BLACK HYDRA — MASTER TEST AUDIT"
  echo "Date: $(date --iso-8601=seconds 2>/dev/null || date)"
  echo "Root: $ROOT"
  echo "Branch: $(git branch --show-current 2>/dev/null || echo unknown)"
  echo "HEAD: $(git rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "OS: $(uname -srm 2>/dev/null || echo unknown)"
  echo "Flutter: $(flutter --version 2>/dev/null | sed -n '1p')"
  echo "Dart: $(dart --version 2>&1 | sed -n '1p')"
  echo "Concurrency: ${BH_TEST_CONCURRENCY:-16}"
  echo
  echo "Git status before run:"
  git status --short 2>/dev/null || true
} | tee "$OUT/environment.txt"

echo
echo "[1/4] Pre-run whitespace/error check"
git diff --check | tee "$OUT/diff-check-before.log"

echo
echo "[2/4] Full Dart/Flutter regression (existing project runner)"
if bash scripts/test-full.sh >"$OUT/test-full.log" 2>&1; then
  echo "Full Flutter suite: PASS"
else
  RESULT=$?
  echo "Full Flutter suite: FAIL (exit $RESULT)" >&2
  tail -n 120 "$OUT/test-full.log" >&2 || true
  echo "Full log: $OUT/test-full.log" >&2
  exit "$RESULT"
fi

if [[ ! -s coverage/lcov.info ]]; then
  echo "ERROR: test runner did not produce coverage/lcov.info" >&2
  exit 3
fi

echo
echo "[3/4] Structured line/function/branch LCOV audit"
python3 tool/coverage_audit.py \
  --lcov coverage/lcov.info \
  --source-root . \
  --out-dir "$OUT/coverage"

echo
echo "[4/4] Post-run Git/diff audit"
git diff --check | tee "$OUT/diff-check-after.log"
git status --short > "$OUT/git-status-after.txt"
{
  echo "BLACK HYDRA MASTER TEST AUDIT RESULT"
  echo "Date: $(date --iso-8601=seconds 2>/dev/null || date)"
  echo "Full Flutter regression: PASS"
  echo "Coverage audit: PASS"
  echo "Whitespace/diff check: PASS"
  echo "Native Windows/Android/macOS/iOS acceptance tests: NOT RUN by this Linux Dart runner"
  echo "See $OUT/coverage/coverage-audit.md"
  echo "Full test log: $OUT/test-full.log"
} | tee "$OUT/RESULT.txt"

echo
echo "MASTER AUDIT PASSED. Output: $OUT"
