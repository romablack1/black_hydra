#!/usr/bin/env bash
# V9 repairs the duplicate first-frame declarations in the exact +39 source,
# installs a fail-closed V9 recovery patcher, then resumes the proven V8 flow.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
OVERLAY="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
TEST="$OVERLAY/tests/test_plus39_first_frame_v9.py"
REPAIR="$OVERLAY/scripts/repair_phase3_first_frame_v9.py"
V8="$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v8.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml missing: $PROJECT" >&2; exit 2; }
[[ -f "$TEST" && -f "$REPAIR" ]] || { echo "ERROR: V9 files missing; extract V9 archive first" >&2; exit 2; }
[[ -f "$V8" ]] || { echo "ERROR: V8 runner missing; keep the previously installed V8 package" >&2; exit 2; }

printf '%s\n' '============================================================'
printf '%s\n' 'BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V9)'
printf 'Project: %s\n' "$PROJECT"
printf '%s\n' 'Installed application will not be replaced by this preflight.'
printf '%s\n' '============================================================'

printf '\n%s\n' '=== V9 regression tests: pristine +39 and V8-corrupted state ==='
python3 "$TEST"

printf '\n%s\n' '=== Repair current Dart source and install corrected recovery patcher ==='
python3 "$REPAIR" --project "$PROJECT"

printf '\n%s\n' '=== Continue via V8 validation/build flow ==='
bash "$V8" "$PROJECT"
