#!/usr/bin/env bash
# Phase 2: apply and compile KWin v6 -> PipeWire -> WebRTC capture.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
P1="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
P2="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="${XDG_DOWNLOAD_DIR:-$HOME/Загрузки}"
mkdir -p "$OUT"
LOG="$OUT/BLACK_HYDRA_PHASE2_${STAMP}.log"
REPORT="$OUT/BLACK_HYDRA_PHASE2_${STAMP}_REPORT.txt"

set +e
(
  set -Eeuo pipefail
  [[ -f "$PROJECT/pubspec.yaml" ]] || { echo "PROJECT_SOURCE/pubspec.yaml not found"; false; }
  [[ -f "$P1/scripts/apply_kwin_native_overlay.py" ]] || { echo "Part 1 KWin overlay not found"; false; }
  [[ -f "$PROJECT/third_party/flutter_webrtc_local/pubspec.yaml" ]] || { echo "Local flutter_webrtc plugin missing"; false; }
  command -v flutter >/dev/null 2>&1 || { echo "flutter not in PATH"; false; }
  command -v pkg-config >/dev/null 2>&1 || { echo "pkg-config not in PATH"; false; }
  command -v wayland-scanner >/dev/null 2>&1 || { echo "wayland-scanner not in PATH"; false; }
  for module in gtk+-3.0 wayland-client libpipewire-0.3 gio-2.0 gio-unix-2.0 libei-1.0; do
    pkg-config --exists "$module" || { echo "Missing development module: $module"; false; }
    printf '%s=' "$module"; pkg-config --modversion "$module"
  done
  echo "PROJECT=$PROJECT"
  cd "$PROJECT"
  echo "=== Apply KWin native capture overlay ==="
  python3 "$P1/scripts/apply_kwin_native_overlay.py" --project "$PROJECT"
  echo
  echo "=== Repair C++ build compatibility in already-applied KWin/EIS plugin sources ==="
  python3 "$P1/scripts/repair_phase2_build_compat.py" --project "$PROJECT"
  echo
  echo "=== Part 1 source and patcher tests ==="
  python3 "$P1/tests/test_phase2_build_hotfix.py"
  python3 "$P1/tests/test_kwin_overlay_contract.py"
  python3 "$P1/tests/test_overlay_patcher.py"
  python3 "$P1/tests/test_kwin_runtime_recovery_patcher.py"
  python3 -m py_compile \
    "$P1/scripts/apply_kwin_native_overlay.py" \
    "$P1/scripts/rollback_kwin_native_overlay.py" \
    "$P1/scripts/apply_kwin_runtime_recovery.py" \
    "$P1/scripts/repair_phase2_build_compat.py" \
    "$P1/scripts/repair_phase2_build_compat.py" \
    "$P1/scripts/repair_phase2_build_compat.py" \
    "$P1/scripts/repair_phase2_build_compat.py" \
    "$P1/tests/test_kwin_overlay_contract.py" \
    "$P1/tests/test_overlay_patcher.py" \
    "$P1/tests/test_kwin_runtime_recovery_patcher.py" \
    "$P1/tests/test_phase2_build_hotfix.py"
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  if command -v clang++ >/dev/null 2>&1; then CXX="$(command -v clang++)"; else CXX="$(command -v g++)"; fi
  echo "=== Standalone frame converter build: $CXX ==="
  "$CXX" -std=c++17 -Wall -Wextra -Werror -pedantic \
    -I"$P1/linux" "$P1/linux/kwin_frame_converter.cc" \
    "$P1/tests/kwin_frame_converter_test.cpp" -o "$TMP/kwin_frame_test"
  "$TMP/kwin_frame_test"
  echo
  echo "=== Resolve dependencies and compile Linux Debug ==="
  flutter pub get
  flutter build linux --debug
  DEBUG_ROOT="$PROJECT/build/linux/x64/debug"
  DEBUG_BIN="$DEBUG_ROOT/bundle/black_hydra"
  [[ -x "$DEBUG_BIN" ]] || { echo "Linux Debug app binary missing"; false; }
  OBJECTS="$(find "$DEBUG_ROOT" -type f -name '*kwin_screencast_capture*' -print 2>/dev/null || true)"
  printf '%s\n' "$OBJECTS"
  grep -q 'kwin_screencast_capture' <<<"$OBJECTS" || { echo "KWin screencast C++ object not compiled"; false; }
  OBJECTS="$(find "$DEBUG_ROOT" -type f -name '*kwin_frame_converter*' -print 2>/dev/null || true)"
  printf '%s\n' "$OBJECTS"
  grep -q 'kwin_frame_converter' <<<"$OBJECTS" || { echo "KWin frame converter C++ object not compiled"; false; }
  sha256sum "$DEBUG_BIN"
  echo "PHASE2_KWIN_DEBUG_COMPILE_OK"
) 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
printf 'PHASE=2\nRC=%s\nLOG=%s\n' "$RC" "$LOG" | tee "$REPORT"
if [[ "$RC" -ne 0 ]]; then
  echo "Phase 2 stopped at the first failing command. The installed binary was not touched." | tee -a "$REPORT"
  exit "$RC"
fi
echo "Phase 2 complete. KWin capture was compiled in Debug; run run_phase_3.sh next."
