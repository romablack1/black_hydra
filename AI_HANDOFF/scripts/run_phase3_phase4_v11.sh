#!/usr/bin/env bash
# V11 makes the V9 recovery patchers recognize and preserve V10's lazy
# FlutterWebRTCEventChannel subscription, then resumes the full V8 chain.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
OVERLAY="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
INSTALLER="$OVERLAY/scripts/apply_phase3_runtime_recovery_compat_v11.py"
V8="$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v8.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml missing: $PROJECT" >&2; exit 2; }
[[ -f "$INSTALLER" ]] || { echo "ERROR: V11 installer missing; extract V11 archive first" >&2; exit 2; }
[[ -f "$OVERLAY/tests/test_phase3_runtime_recovery_v11.py" ]] || { echo "ERROR: V11 regression tests missing" >&2; exit 2; }
[[ -f "$OVERLAY/tests/test_kwin_runtime_recovery_patcher.py" ]] || { echo "ERROR: V9 recovery patcher tests missing" >&2; exit 2; }
[[ -f "$OVERLAY/tests/test_first_frame_recovery.py" ]] || { echo "ERROR: first-frame recovery tests missing" >&2; exit 2; }
[[ -f "$OVERLAY/tests/test_plus39_first_frame_v9.py" ]] || { echo "ERROR: V9 first-frame regression tests missing" >&2; exit 2; }
[[ -f "$OVERLAY/tests/test_phase3_lazy_event_channel.py" ]] || { echo "ERROR: V10 lazy EventChannel test missing; re-extract V10 archive" >&2; exit 2; }
[[ -f "$V8" ]] || { echo "ERROR: V8 runner missing; retain the previously applied V8 package" >&2; exit 2; }

printf '%s\n' '============================================================'
printf '%s\n' 'BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V11)'
printf 'Project: %s\n' "$PROJECT"
printf '%s\n' 'Installed application will not be replaced.'
printf '%s\n' '============================================================'

printf '\n%s\n' '=== Install V11 recovery-patcher compatibility (with backups) ==='
python3 "$INSTALLER" --project "$PROJECT"

printf '\n%s\n' '=== Python syntax checks ==='
python3 -m py_compile \
  "$OVERLAY/scripts/apply_kwin_runtime_recovery.py" \
  "$OVERLAY/scripts/apply_kwin_runtime_recovery_v9.py" \
  "$OVERLAY/scripts/repair_phase3_first_frame_v9.py" \
  "$OVERLAY/scripts/apply_phase3_runtime_recovery_compat_v11.py"

printf '\n%s\n' '=== V10 lazy EventChannel regression tests ==='
python3 "$OVERLAY/tests/test_phase3_lazy_event_channel.py"

printf '\n%s\n' '=== V11 compatibility regression tests ==='
python3 "$OVERLAY/tests/test_phase3_runtime_recovery_v11.py"

printf '\n%s\n' '=== V9 KWin recovery patcher tests ==='
python3 "$OVERLAY/tests/test_kwin_runtime_recovery_patcher.py"
python3 "$OVERLAY/tests/test_first_frame_recovery.py"
python3 "$OVERLAY/tests/test_plus39_first_frame_v9.py"

printf '\n%s\n' '=== Confirm recovery patcher accepts the actual V10 project state ==='
python3 "$OVERLAY/scripts/apply_kwin_runtime_recovery.py" --project "$PROJECT"

printf '\n%s\n' '=== Continue complete Phase 3 + Phase 4 validation ==='
bash "$V8" "$PROJECT"
