#!/usr/bin/env bash
# Phase 3+4 runner: V4 service hash compatibility + V5 exact handoff UI hash.
# The production Dart files are changed only by the existing Phase-3 patcher,
# which takes a timestamped backup and applies validated structural edits.
set -Eeuo pipefail

PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AI_HANDOFF="$(cd -- "$HERE/.." && pwd)"

V4_TEST="$AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_service_hash_hotfix.py"
V4_PATCHER="$AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_service_hash_hotfix.py"
V5_TEST="$AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_ui_hash_hotfix.py"
V5_PATCHER="$AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_ui_hash_hotfix.py"
RUN_ALL="$PROJECT/AI_HANDOFF/scripts/run_all_validation.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: no pubspec.yaml in $PROJECT" >&2; exit 2; }
[[ -f "$V4_TEST" && -f "$V4_PATCHER" ]] || { echo "ERROR: V4 service hotfix is missing; apply V4 ZIP first" >&2; exit 2; }
[[ -f "$V5_TEST" && -f "$V5_PATCHER" ]] || { echo "ERROR: V5 UI hotfix files are missing" >&2; exit 2; }
[[ -f "$RUN_ALL" ]] || { echo "ERROR: run_all_validation.sh is missing in project" >&2; exit 2; }

printf '%s\n' '============================================================' 
printf '%s\n' 'BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V5)' 
printf 'Project: %s\n' "$PROJECT"
printf '%s\n' 'Installed application will not be replaced.' 
printf '%s\n' '============================================================'

printf '\n%s\n' '=== V4 regression: known Phase-2 Dart service hash ==='
python3 "$V4_TEST"
python3 "$V4_PATCHER" --project "$PROJECT"

printf '\n%s\n' '=== V5 apply: exact +39 handoff UI hash allow-list ==='
python3 "$V5_PATCHER" --project "$PROJECT"

printf '\n%s\n' '=== V5 regression: exact source hash + structural patch ==='
python3 "$V5_TEST" --project "$PROJECT"

printf '\n%s\n' '=== Existing one-shot Phase 3 + Phase 4 validation ==='
bash "$RUN_ALL" "$PROJECT"
