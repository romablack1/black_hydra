#!/usr/bin/env bash
# Phase 3 + Phase 4 wrapper: understands both the legacy and current +39
# KWin-permission installer variants, then delegates to the tested V5 runner.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
AI="$PROJECT/AI_HANDOFF"
PATCHER="$AI/KWIN_NATIVE_OVERLAY/scripts/apply_kwin_desktop_permission.py"
TEST="$AI/KWIN_NATIVE_OVERLAY/tests/test_kwin_desktop_permission.py"
RUNNER="$AI/scripts/run_phase3_phase4_v5.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml not found: $PROJECT" >&2; exit 2; }
[[ -f "$PATCHER" && -f "$TEST" ]] || { echo "ERROR: V6 KWin permission patcher/tests missing; extract V6 archive first" >&2; exit 2; }
[[ -f "$RUNNER" ]] || { echo "ERROR: V5 Phase 3/4 runner missing; apply V3 + V4 + V5 packages first" >&2; exit 2; }

echo "============================================================"
echo "BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V6)"
echo "Project: $PROJECT"
echo "============================================================"

echo
echo "=== KWin installer compatibility regression tests ==="
python3 "$TEST"

echo
echo "=== Verify/register KWin desktop permission in actual project ==="
python3 "$PATCHER" --project "$PROJECT"

echo
echo "=== Continue Phase 3 + Phase 4 validation ==="
bash "$RUNNER" "$PROJECT"
