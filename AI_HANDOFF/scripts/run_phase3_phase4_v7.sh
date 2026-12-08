#!/usr/bin/env bash
# V7: fix only the V5 UI hash regression assertion, then continue V6 -> V5.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
FIXER="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/scripts/fix_phase3_ui_hash_test_idempotence.py"
V6_RUNNER="$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v6.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml not found: $PROJECT" >&2; exit 2; }
[[ -f "$FIXER" ]] || { echo "ERROR: V7 idempotence fixer missing; extract V7 archive first" >&2; exit 2; }
[[ -f "$V6_RUNNER" ]] || { echo "ERROR: V6 runner missing; apply V6 archive first" >&2; exit 2; }

echo "============================================================"
echo "BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V7)"
echo "Project: $PROJECT"
echo "============================================================"
echo
echo "=== Fix V5 UI hash test for exact already-patched state ==="
python3 "$FIXER" --project "$PROJECT"
echo
echo "=== Continue via V6 installer compatibility and V5 validation ==="
bash "$V6_RUNNER" "$PROJECT"
