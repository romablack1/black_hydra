#!/usr/bin/env bash
# V12 fixes the Phase-4 analyzer scope, then re-runs the validated V11 flow.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
OVERLAY="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
PATCHER="$OVERLAY/scripts/patch_phase4_analyze_scope_v12.py"
TEST="$OVERLAY/tests/test_phase4_analyze_scope_v12.py"
V11="$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v11.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml missing: $PROJECT" >&2; exit 2; }
[[ -f "$PATCHER" && -f "$TEST" ]] || { echo "ERROR: V12 files missing; extract V12 archive first" >&2; exit 2; }
[[ -f "$V11" ]] || { echo "ERROR: V11 runner missing; re-apply the V11 archive first" >&2; exit 2; }

printf '%s\n' '============================================================'
printf '%s\n' 'BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V12)'
printf 'Project: %s\n' "$PROJECT"
printf '%s\n' 'Installed application will not be replaced.'
printf '%s\n' '============================================================'

printf '\n%s\n' '=== V12 patcher regression tests ==='
python3 "$TEST"

printf '\n%s\n' '=== Scope Phase-4 analyzer to the active app only ==='
python3 "$PATCHER" --project "$PROJECT"

printf '\n%s\n' '=== Resume V11 Phase 3 + Phase 4 validation ==='
bash "$V11" "$PROJECT"
