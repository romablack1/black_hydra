#!/usr/bin/env bash
# Phase 1: fix flutter_webrtc 1.7.0 invokeMethod<T, P> call sites.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
P2="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="${XDG_DOWNLOAD_DIR:-$HOME/Загрузки}"
mkdir -p "$OUT"
LOG="$OUT/BLACK_HYDRA_PHASE1_${STAMP}.log"
REPORT="$OUT/BLACK_HYDRA_PHASE1_${STAMP}_REPORT.txt"

set +e
(
  set -Eeuo pipefail
  [[ -f "$PROJECT/pubspec.yaml" ]] || { echo "PROJECT_SOURCE/pubspec.yaml not found"; false; }
  [[ -f "$P2/patcher/fix_webrtc_invoke_method_generics.py" ]] || { echo "Part 2 overlay not found under $PROJECT/AI_HANDOFF"; false; }
  [[ -f "$PROJECT/third_party/flutter_webrtc_local/lib/src/native/utils.dart" ]] || { echo "Local flutter_webrtc plugin missing"; false; }
  echo "PROJECT=$PROJECT"
  echo "=== Repair 1.7.0 generic arity ==="
  python3 "$P2/patcher/fix_webrtc_invoke_method_generics.py" --project "$PROJECT"
  echo
  echo "=== Generic regression tests ==="
  python3 "$P2/tests/test_part2_invoke_method_generics.py"
  python3 "$P2/tests/test_fix_webrtc_invoke_method_generics.py"
  python3 -m py_compile \
    "$P2/patcher/fix_webrtc_invoke_method_generics.py" \
    "$P2/tests/test_part2_invoke_method_generics.py" \
    "$P2/tests/test_fix_webrtc_invoke_method_generics.py"
  echo
  echo "=== Verify plugin method signature ==="
  grep -nE 'static Future<T\?> invokeMethod<T, P>' \
    "$PROJECT/third_party/flutter_webrtc_local/lib/src/native/utils.dart"
  echo "PHASE1_SOURCE_CHECKS_OK"
  if [[ -f "$PROJECT/lib/services/kde_remote_desktop_input.dart" ]]; then
    command -v flutter >/dev/null 2>&1 || { echo "flutter not in PATH"; false; }
    cd "$PROJECT"
    flutter pub get
    echo "=== Dart analyze: KDE EIS service ==="
    ANALYZE_LOG="$OUT/BLACK_HYDRA_PHASE1_${STAMP}_ANALYZE.txt"
    set +e
    # Keep errors and warnings fatal; ordinary info-level lints must not block Phase 1.
    flutter analyze --no-pub --fatal-warnings --no-fatal-infos \
      lib/services/kde_remote_desktop_input.dart 2>&1 | tee "$ANALYZE_LOG"
    ANALYZE_RC=${PIPESTATUS[0]}
    set -e
    echo "TARGETED_ANALYZE_RC=$ANALYZE_RC (errors/warnings fatal; infos non-fatal)"
    if [[ "$ANALYZE_RC" -ne 0 ]]; then
      echo "Targeted analyzer reported an error/warning or a tool failure."; false
    fi
    if [[ -f test/kde_remote_desktop_input_test.dart ]]; then
      echo "=== Targeted EIS input tests ==="
      flutter test --concurrency=1 test/kde_remote_desktop_input_test.dart
    fi
  else
    echo "DART_RUNTIME_TESTS_SKIPPED=Part2 not applied yet; the fixed overlay is ready for Phase 3."
  fi
  echo "PHASE1_OK"
) 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
printf 'PHASE=1\nRC=%s\nLOG=%s\n' "$RC" "$LOG" | tee "$REPORT"
if [[ "$RC" -ne 0 ]]; then
  echo "Phase 1 stopped at the first failing command. No installed binary was changed." | tee -a "$REPORT"
  exit "$RC"
fi
echo "Phase 1 complete. Run run_phase_2.sh only after reviewing this report."
