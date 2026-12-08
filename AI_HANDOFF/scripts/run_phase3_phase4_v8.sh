#!/usr/bin/env bash
# V8 fixes the Phase-3 patcher test's first-run expectation, then delegates to V7.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
FIXER="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/scripts/fix_phase3_normalized_test_idempotence.py"
TEST="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_normalized_test_idempotence.py"
V7="$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v7.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml not found: $PROJECT" >&2; exit 2; }
[[ -f "$FIXER" && -f "$TEST" ]] || { echo "ERROR: V8 files missing; extract V8 archive first" >&2; exit 2; }
[[ -f "$V7" ]] || { echo "ERROR: V7 runner missing; retain previously applied V7 package" >&2; exit 2; }

echo '============================================================'
echo 'BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V8)'
echo "Project: $PROJECT"
echo '============================================================'

echo
echo '=== V8 regression tests ==='
python3 "$TEST"

echo
echo '=== Fix Phase-3 normalized-input test for patched/unpatched fixture ==='
python3 "$FIXER" --project "$PROJECT"

echo
echo '=== Continue via V7 validation ==='
bash "$V7" "$PROJECT"
