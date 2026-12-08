#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
P1="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
P2="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY"
PLUGIN="$PROJECT/third_party/flutter_webrtc_local"
DOWNLOADS="$HOME/Загрузки"
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$DOWNLOADS/BLACK_HYDRA_PART1_PART2_BUILD_${STAMP}.log"
REPORT="$DOWNLOADS/BLACK_HYDRA_PART1_PART2_BUILD_${STAMP}.txt"

mkdir -p "$DOWNLOADS"
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 2; }

[[ -f "$PROJECT/pubspec.yaml" ]] || fail "Не найден PROJECT_SOURCE/pubspec.yaml"
[[ -f "$PLUGIN/pubspec.yaml" ]] || fail "Не найден third_party/flutter_webrtc_local"
[[ -f "$P1/scripts/apply_kwin_native_overlay.py" ]] || fail "Не найден Part 1 overlay"
[[ -f "$P2/patcher/apply_part2.py" ]] || fail "Не найден Part 2 overlay"
[[ "$(sed -n 's/^version:[[:space:]]*//p' "$PLUGIN/pubspec.yaml" | head -n1 | tr -d '\r')" == "1.7.0" ]] || fail "Требуется локальный flutter_webrtc 1.7.0"
grep -Fq 'path: third_party/flutter_webrtc_local' "$PROJECT/pubspec.yaml" || fail "Нет локального dependency_overrides"
command -v flutter >/dev/null 2>&1 || fail "Flutter не найден в PATH"
command -v pkg-config >/dev/null 2>&1 || fail "pkg-config не найден"
command -v python3 >/dev/null 2>&1 || fail "python3 не найден"
command -v wayland-scanner >/dev/null 2>&1 || fail "wayland-scanner не найден"

for module in gtk+-3.0 wayland-client libpipewire-0.3 gio-2.0 gio-unix-2.0 libei-1.0; do
  if ! pkg-config --exists "$module"; then
    printf 'MISSING_PKGCONFIG_MODULE=%s\n' "$module" >&2
    fail "Не найден development pkg-config module: $module"
  fi
done

set +e
{
  set -Eeuo pipefail
  echo "PROJECT=$PROJECT"
  echo "PLUGIN=$PLUGIN"
  echo "STAMP=$STAMP"
  echo
  echo "=== Apply Part 1: native KWin capture ==="
  python3 "$P1/scripts/apply_kwin_native_overlay.py" --project "$PROJECT"
  echo
  echo "=== Repair flutter_webrtc 1.7.0 generic arity ==="
  python3 "$P2/patcher/fix_webrtc_invoke_method_generics.py" --project "$PROJECT"
  echo
  echo "=== Apply Part 2: RemoteDesktop/EIS ==="
  python3 "$P2/patcher/apply_part2.py" --project "$PROJECT"
  echo
  echo "=== Apply native KWin runtime-failure -> JPEG recovery ==="
  python3 "$P1/scripts/apply_kwin_runtime_recovery.py" --project "$PROJECT"
  echo
  echo "=== Static and fixture tests ==="
  python3 "$P1/tests/test_kwin_overlay_contract.py"
  python3 "$P1/tests/test_overlay_patcher.py"
  python3 "$P1/tests/test_kwin_runtime_recovery_patcher.py"
  python3 "$P2/tests/test_part2_patcher.py"
  python3 "$P2/tests/test_part2_native_contract.py"
  python3 "$P2/tests/test_part2_invoke_method_generics.py"
  python3 "$P2/tests/test_fix_webrtc_invoke_method_generics.py"
  python3 -m py_compile \
    "$P1/scripts/apply_kwin_native_overlay.py" \
    "$P1/scripts/rollback_kwin_native_overlay.py" \
    "$P1/tests/test_kwin_overlay_contract.py" \
    "$P1/tests/test_overlay_patcher.py" \
    "$P1/scripts/apply_kwin_runtime_recovery.py" \
    "$P1/tests/test_kwin_runtime_recovery_patcher.py" \
    "$P2/patcher/apply_part2.py" \
    "$P2/patcher/rollback_part2.py" \
    "$P2/tests/test_part2_patcher.py" \
    "$P2/tests/test_part2_native_contract.py" \
    "$P2/patcher/fix_webrtc_invoke_method_generics.py" \
    "$P2/tests/test_part2_invoke_method_generics.py" \
    "$P2/tests/test_fix_webrtc_invoke_method_generics.py"

  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  if command -v clang++ >/dev/null 2>&1; then CXX="$(command -v clang++)"; else CXX="$(command -v g++)"; fi
  echo "Frame converter compiler=$CXX"
  "$CXX" -std=c++17 -Wall -Wextra -Werror -pedantic \
    -I"$P1/linux" "$P1/linux/kwin_frame_converter.cc" \
    "$P1/tests/kwin_frame_converter_test.cpp" -o "$TMP/kwin_frame_test"
  "$TMP/kwin_frame_test"

  echo
  echo "=== flutter pub get ==="
  cd "$PROJECT"
  flutter pub get
  echo
  echo "=== Verify resolved flutter_webrtc path ==="
  python3 - "$PROJECT" <<'PY'
import json, sys
from pathlib import Path
from urllib.parse import unquote, urlparse
project = Path(sys.argv[1]).resolve()
cfg = project / '.dart_tool/package_config.json'
if not cfg.is_file(): raise SystemExit('package_config.json missing')
data = json.loads(cfg.read_text())
pkg = next(p for p in data['packages'] if p['name'] == 'flutter_webrtc')
uri = pkg['rootUri']; parsed = urlparse(uri)
actual = Path(unquote(parsed.path)).resolve() if parsed.scheme == 'file' else (cfg.parent / unquote(uri)).resolve()
expected = (project / 'third_party/flutter_webrtc_local').resolve()
print(f'resolved={actual}')
print(f'expected={expected}')
if actual != expected: raise SystemExit('flutter_webrtc resolved to wrong package')
print('LOCAL_FLUTTER_WEBRTC_OVERRIDE_OK')
PY

  echo
  echo "=== Targeted Part 2 Dart tests ==="
  set +e
  flutter test --concurrency=1 test/kde_remote_desktop_storage_test.dart
  STORAGE_TEST_RC=$?
  echo "PART2_STORAGE_TEST_RC=$STORAGE_TEST_RC"
  flutter test --concurrency=1 test/kde_remote_desktop_input_test.dart
  INPUT_TEST_RC=$?
  echo "PART2_INPUT_TEST_RC=$INPUT_TEST_RC"
  echo
  echo "=== Full flutter analyze (diagnostic) ==="
  flutter analyze
  ANALYZE_RC=$?
  echo "FLUTTER_ANALYZE_RC=$ANALYZE_RC"
  echo
  echo "=== Full Flutter test suite (diagnostic) ==="
  flutter test --concurrency=1
  FULL_TEST_RC=$?
  echo "FLUTTER_FULL_TEST_RC=$FULL_TEST_RC"
  set -e

  echo
  echo "=== Linux Debug build ==="
  flutter build linux --debug
  DEBUG_BIN="$PROJECT/build/linux/x64/debug/bundle/black_hydra"
  [[ -x "$DEBUG_BIN" ]] || fail "Linux Debug binary was not produced"
  DEBUG_OBJECTS="$(find "$PROJECT/build/linux/x64/debug" -type f \( -name '*kwin_screencast_capture*' -o -name '*kwin_frame_converter*' -o -name '*kde_remote_desktop_eis*' \) -print 2>/dev/null || true)"
  printf '%s\n' "$DEBUG_OBJECTS"
  grep -q 'kwin_screencast_capture' <<<"$DEBUG_OBJECTS" || fail "KWin C++ capture object was not compiled"
  grep -q 'kwin_frame_converter' <<<"$DEBUG_OBJECTS" || fail "KWin frame converter object was not compiled"
  grep -q 'kde_remote_desktop_eis' <<<"$DEBUG_OBJECTS" || fail "libei EIS object was not compiled"
  sha256sum "$DEBUG_BIN"

  echo
  echo "=== Linux Release build ==="
  flutter build linux --release
  RELEASE_BIN="$PROJECT/build/linux/x64/release/bundle/black_hydra"
  [[ -x "$RELEASE_BIN" ]] || fail "Linux Release binary was not produced"
  RELEASE_OBJECTS="$(find "$PROJECT/build/linux/x64/release" -type f \( -name '*kwin_screencast_capture*' -o -name '*kwin_frame_converter*' -o -name '*kde_remote_desktop_eis*' \) -print 2>/dev/null || true)"
  printf '%s\n' "$RELEASE_OBJECTS"
  grep -q 'kwin_screencast_capture' <<<"$RELEASE_OBJECTS" || fail "Release build omitted KWin capture object"
  grep -q 'kwin_frame_converter' <<<"$RELEASE_OBJECTS" || fail "Release build omitted KWin converter object"
  grep -q 'kde_remote_desktop_eis' <<<"$RELEASE_OBJECTS" || fail "Release build omitted EIS object"
  sha256sum "$RELEASE_BIN"

  echo
  echo "=== Local test summary ==="
  echo "PART2_STORAGE_TEST_RC=$STORAGE_TEST_RC"
  echo "PART2_INPUT_TEST_RC=$INPUT_TEST_RC"
  echo "FLUTTER_ANALYZE_RC=$ANALYZE_RC"
  echo "FLUTTER_FULL_TEST_RC=$FULL_TEST_RC"
  echo "NATIVE_KWIN_AND_EIS_DEBUG_RELEASE_OBJECTS=FOUND"
  echo "BUILD_BOTH_PARTS_COMPILE_OK"
} 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
printf '\nBuild result RC=%s\nLog=%s\n' "$RC" "$LOG" | tee "$REPORT"
if [[ "$RC" -ne 0 ]]; then
  printf 'One or more build/compile checks failed. The installed BLACK HYDRA binary was not touched.\n' | tee -a "$REPORT"
  exit "$RC"
fi
printf 'Both Linux native backends were compiled in Debug and Release. Runtime KWin/PipeWire/EIS still needs verification in the actual Plasma Wayland session.\n' | tee -a "$REPORT"
