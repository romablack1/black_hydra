#!/usr/bin/env bash
# V10 lazily resolves the native EventChannel, tests WebRTC session lifecycle,
# then resumes the previously validated Phase 3 -> Phase 4 chain (V8).
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
OVERLAY="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
PATCHER="$OVERLAY/scripts/apply_phase3_lazy_event_channel.py"
TEST="$OVERLAY/tests/test_phase3_lazy_event_channel.py"
V8="$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v8.sh"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: PROJECT_SOURCE/pubspec.yaml missing: $PROJECT" >&2; exit 2; }
[[ -f "$PATCHER" && -f "$TEST" ]] || { echo "ERROR: V10 files missing; extract V10 archive first" >&2; exit 2; }
[[ -f "$V8" ]] || { echo "ERROR: V8 runner missing; retain the previously installed V8 package" >&2; exit 2; }

printf '%s\n' '============================================================'
printf '%s\n' 'BLACK HYDRA 1.2.4+39 — PHASE 3 + PHASE 4 (V10)'
printf 'Project: %s\n' "$PROJECT"
printf '%s\n' 'Installed application will not be replaced.'
printf '%s\n' '============================================================'

printf '\n%s\n' '=== V10 source-level regression tests ==='
python3 "$TEST"

printf '\n%s\n' '=== Apply lazy native EventChannel access ==='
python3 "$PATCHER" --project "$PROJECT"

printf '\n%s\n' '=== Focused WebRTC lifecycle test ==='
cd "$PROJECT"
flutter test --concurrency=1 test/extended/remote_webrtc_session_lifecycle_test.dart

printf '\n%s\n' '=== Continue complete Phase 3 + Phase 4 validation ==='
bash "$V8" "$PROJECT"
