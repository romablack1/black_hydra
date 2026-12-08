#!/usr/bin/env bash
# Phase 3: install RemoteDesktop/EIS and normalized, fail-closed pointer mapping.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
P1="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
P2="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="${XDG_DOWNLOAD_DIR:-$HOME/Загрузки}"
mkdir -p "$OUT"
LOG="$OUT/BLACK_HYDRA_PHASE3_${STAMP}.log"
REPORT="$OUT/BLACK_HYDRA_PHASE3_${STAMP}_REPORT.txt"

set +e
(
  set -Eeuo pipefail
  [[ -f "$PROJECT/pubspec.yaml" ]] || { echo "PROJECT_SOURCE/pubspec.yaml not found"; false; }
  [[ -f "$P1/scripts/apply_kwin_runtime_recovery.py" ]] || { echo "Part 1 overlay not found"; false; }
  [[ -f "$P2/patcher/apply_part2.py" ]] || { echo "Part 2 overlay not found"; false; }
  [[ "$(sed -n 's/^version:[[:space:]]*//p' "$PROJECT/third_party/flutter_webrtc_local/pubspec.yaml" | head -n1 | tr -d '\r')" == "1.7.0" ]] || { echo "Requires local flutter_webrtc 1.7.0"; false; }
  command -v flutter >/dev/null 2>&1 || { echo "flutter not in PATH"; false; }
  command -v pkg-config >/dev/null 2>&1 || { echo "pkg-config not in PATH"; false; }
  for module in gtk+-3.0 wayland-client libpipewire-0.3 gio-2.0 gio-unix-2.0 libei-1.0; do
    pkg-config --exists "$module" || { echo "Missing development module: $module"; false; }
    printf '%s=' "$module"; pkg-config --modversion "$module"
  done
  cd "$PROJECT"
  echo "=== Verify Phase 2 already contains Part 2 RemoteDesktop/EIS ==="
  # The user's successful Phase-2 build already compiled kde_remote_desktop_eis.cc.
  # Re-running apply_part2.py here would re-edit a CMake target that Phase 2 has
  # already extended with KWin protocol C sources and C++-only cstdint flags.
  # Verify the exact live integration and fail closed instead of reapplying it.
  python3 "$P2/patcher/verify_phase2_part2_ready.py" --project "$PROJECT"
  echo
  echo "=== Ensure the Phase-1 generic API fix is still present (idempotent) ==="
  python3 "$P2/patcher/fix_webrtc_invoke_method_generics.py" --project "$PROJECT"
  echo
  echo "=== Apply KWin native capture failure -> JPEG preview recovery ==="
  python3 "$P1/scripts/apply_kwin_runtime_recovery.py" --project "$PROJECT"
  echo
  echo "=== Verify normalized-input patcher on an isolated copy of the exact current project ==="
  # This is deliberately before applying the normalized patch to PROJECT so
  # the fixture proves the real Phase-2 intermediate can be upgraded safely.
  python3 "$P2/tests/test_phase3_normalized_input.py" --project "$PROJECT"
  echo
  echo "=== Apply normalized EIS absolute coordinate contract ==="
  python3 "$P2/patcher/apply_phase3_normalized_input.py" --project "$PROJECT"
  echo
  echo "=== Register KWin app-scoped screencast permission in source + installer ==="
  python3 "$P1/scripts/apply_kwin_desktop_permission.py" --project "$PROJECT"
  echo
  echo "PHASE3_FIRST_FRAME_AND_KDE_PERMISSION_PATCHED"
  echo
  echo "=== Static source and patcher tests ==="
  python3 "$P1/tests/test_kwin_overlay_contract.py"
  python3 "$P1/tests/test_overlay_patcher.py"
  python3 "$P1/tests/test_kwin_runtime_recovery_patcher.py"
  python3 "$P1/tests/test_first_frame_recovery.py"
  python3 "$P1/tests/test_kwin_desktop_permission.py"
  python3 "$P2/tests/test_part2_patcher.py"
  python3 "$P2/tests/test_part2_host_server_merge.py"
  python3 "$P2/tests/test_phase2_part2_ready.py"
  python3 "$P2/tests/test_phase3_runner_preflight.py"
  python3 "$P2/tests/test_part2_native_contract.py"
  python3 "$P2/tests/test_part2_invoke_method_generics.py"
  python3 "$P2/tests/test_fix_webrtc_invoke_method_generics.py"
  python3 "$P2/tests/test_phase3_normalized_input.py"
  python3 -m py_compile \
    "$P2/patcher/apply_part2.py" \
    "$P2/patcher/rollback_part2.py" \
    "$P2/patcher/verify_phase2_part2_ready.py" \
    "$P2/patcher/fix_webrtc_invoke_method_generics.py" \
    "$P2/patcher/apply_phase3_normalized_input.py" \
    "$P1/scripts/apply_kwin_runtime_recovery.py" \
    "$P1/scripts/apply_kwin_desktop_permission.py" \
    "$P1/tests/test_kwin_runtime_recovery_patcher.py" \
    "$P1/tests/test_first_frame_recovery.py" \
    "$P1/tests/test_kwin_desktop_permission.py" \
    "$P2/tests/test_part2_patcher.py" \
    "$P2/tests/test_part2_host_server_merge.py" \
    "$P2/tests/test_phase2_part2_ready.py" \
    "$P2/tests/test_phase3_runner_preflight.py" \
    "$P2/tests/test_part2_native_contract.py" \
    "$P2/tests/test_part2_invoke_method_generics.py" \
    "$P2/tests/test_fix_webrtc_invoke_method_generics.py" \
    "$P2/tests/test_phase3_normalized_input.py"
  echo
  echo "=== Dart service/UI analysis and targeted tests ==="
  flutter pub get
  ANALYZE_LOG="$OUT/BLACK_HYDRA_PHASE3_${STAMP}_ANALYZE.machine.txt"
  set +e
  flutter analyze --machine --fatal-warnings --no-fatal-infos \
    lib/services/kde_remote_desktop_input.dart \
    lib/services/host_server.dart \
    lib/screens/remote_tools_screen.dart \
    lib/services/remote_webrtc_session.dart 2>&1 | tee "$ANALYZE_LOG"
  ANALYZE_RC=${PIPESTATUS[0]}
  set -e
  ANALYZE_ERRORS="$(grep -c '^ERROR|' "$ANALYZE_LOG" || true)"
  ANALYZE_WARNINGS="$(grep -c '^WARNING|' "$ANALYZE_LOG" || true)"
  ANALYZE_INFOS="$(grep -c '^INFO|' "$ANALYZE_LOG" || true)"
  echo "TARGETED_ANALYZE_RC=$ANALYZE_RC ERRORS=$ANALYZE_ERRORS WARNINGS=$ANALYZE_WARNINGS INFOS=$ANALYZE_INFOS (infos non-fatal)"
  if [[ "$ANALYZE_RC" -ne 0 || "$ANALYZE_ERRORS" -gt 0 || "$ANALYZE_WARNINGS" -gt 0 ]]; then
    echo "Targeted analyzer reported errors, warnings, or a tool failure."; false
  fi
  for test_file in \
    test/kde_remote_desktop_storage_test.dart \
    test/kde_remote_desktop_input_test.dart \
    test/extended/remote_tools_screen_client_contract_test.dart \
    test/extended/remote_webrtc_session_lifecycle_test.dart; do
    echo "--- flutter test: $test_file ---"
    flutter test --concurrency=1 "$test_file"
  done
  echo
  echo "=== Linux Debug build: KWin + EIS objects ==="
  flutter build linux --debug
  DEBUG_ROOT="$PROJECT/build/linux/x64/debug"
  DEBUG_BIN="$DEBUG_ROOT/bundle/black_hydra"
  [[ -x "$DEBUG_BIN" ]] || { echo "Linux Debug binary missing"; false; }
  for object in kwin_screencast_capture kwin_frame_converter kde_remote_desktop_eis; do
    MATCHES="$(find "$DEBUG_ROOT" -type f -name "*${object}*" -print 2>/dev/null || true)"
    printf '%s\n' "$MATCHES"
    grep -q "$object" <<<"$MATCHES" || { echo "Native object missing: $object"; false; }
  done
  sha256sum "$DEBUG_BIN"
  echo
  echo "=== Linux Release build: KWin + EIS objects ==="
  flutter build linux --release
  RELEASE_ROOT="$PROJECT/build/linux/x64/release"
  RELEASE_BIN="$RELEASE_ROOT/bundle/black_hydra"
  [[ -x "$RELEASE_BIN" ]] || { echo "Linux Release binary missing"; false; }
  for object in kwin_screencast_capture kwin_frame_converter kde_remote_desktop_eis; do
    MATCHES="$(find "$RELEASE_ROOT" -type f -name "*${object}*" -print 2>/dev/null || true)"
    printf '%s\n' "$MATCHES"
    grep -q "$object" <<<"$MATCHES" || { echo "Release native object missing: $object"; false; }
  done
  sha256sum "$RELEASE_BIN"
  echo "PHASE3_DEBUG_RELEASE_NATIVE_COMPILE_OK"
) 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
printf 'PHASE=3\nRC=%s\nLOG=%s\n' "$RC" "$LOG" | tee "$REPORT"
if [[ "$RC" -ne 0 ]]; then
  echo "Phase 3 stopped at the first failing command. Existing installed BLACK HYDRA was not touched." | tee -a "$REPORT"
  exit "$RC"
fi
echo "Phase 3 complete. Debug/Release native objects were found; KWin desktop permission and first-frame/JPEG recovery code were patched. This is compile/source validation, not live KDE runtime proof. Run run_phase_4.sh for full tests and then perform the Wayland runtime checklist."
