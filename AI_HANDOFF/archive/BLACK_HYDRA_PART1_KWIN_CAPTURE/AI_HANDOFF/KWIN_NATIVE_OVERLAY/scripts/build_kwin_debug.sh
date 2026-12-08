#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
OVERLAY="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
PLUGIN="$PROJECT/third_party/flutter_webrtc_local"
DOWNLOADS="$HOME/Загрузки"
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$DOWNLOADS/BLACK_HYDRA_KWIN_NATIVE_BUILD_${STAMP}.log"
REPORT="$DOWNLOADS/BLACK_HYDRA_KWIN_NATIVE_BUILD_${STAMP}.txt"

mkdir -p "$DOWNLOADS"

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 2
}

printf '=== BLACK HYDRA KWin native build ===\n'
printf 'Project: %s\n' "$PROJECT"
printf 'Log: %s\n' "$LOG"

[[ -f "$PROJECT/pubspec.yaml" ]] || fail "Не найден pubspec.yaml в $PROJECT"
[[ -f "$PLUGIN/pubspec.yaml" ]] || fail "Не найдена локальная копия flutter_webrtc: $PLUGIN"
[[ -f "$OVERLAY/scripts/apply_kwin_native_overlay.py" ]] || fail "Не найден overlay: $OVERLAY"

PLUGIN_VERSION="$(sed -n 's/^version:[[:space:]]*//p' "$PLUGIN/pubspec.yaml" | head -n1 | tr -d '\r')"
[[ "$PLUGIN_VERSION" == "1.7.0" ]] || fail "Ожидался flutter_webrtc 1.7.0, найдено: $PLUGIN_VERSION"

grep -Eq 'flutter_webrtc:[[:space:]]*$' "$PROJECT/pubspec.yaml" || fail "В pubspec.yaml нет flutter_webrtc"
grep -Fq 'path: third_party/flutter_webrtc_local' "$PROJECT/pubspec.yaml" || fail "Нет локального dependency_overrides для flutter_webrtc"

command -v flutter >/dev/null 2>&1 || fail "Flutter не найден в PATH"
command -v python3 >/dev/null 2>&1 || fail "python3 не найден"
command -v pkg-config >/dev/null 2>&1 || fail "pkg-config не найден"
command -v wayland-scanner >/dev/null 2>&1 || fail "wayland-scanner не найден; установи пакет wayland"

if ! pkg-config --exists gtk+-3.0 wayland-client libpipewire-0.3; then
  printf '\nНе найдены development pkg-config модули. Текущие результаты:\n'
  for module in gtk+-3.0 wayland-client libpipewire-0.3; do
    if pkg-config --exists "$module"; then printf '  %s: OK\n' "$module"; else printf '  %s: MISSING\n' "$module"; fi
  done
  fail "Нужны headers/pkg-config для GTK3, Wayland client и PipeWire"
fi

set +e
{
  set -Eeuo pipefail
  echo "Project=$PROJECT"
  echo "Plugin=$PLUGIN"
  echo "PluginVersion=$PLUGIN_VERSION"
  echo "Timestamp=$STAMP"
  echo
  echo "=== Apply overlay ==="
  python3 "$OVERLAY/scripts/apply_kwin_native_overlay.py" --project "$PROJECT"
  echo
  echo "=== Static and fixture tests ==="
  python3 "$OVERLAY/tests/test_kwin_overlay_contract.py"
  python3 "$OVERLAY/tests/test_overlay_patcher.py"
  python3 -m py_compile "$OVERLAY/scripts/apply_kwin_native_overlay.py" "$OVERLAY/scripts/rollback_kwin_native_overlay.py" "$OVERLAY/tests/test_kwin_overlay_contract.py" "$OVERLAY/tests/test_overlay_patcher.py"

  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  CONVERTER="$OVERLAY/linux/kwin_frame_converter.cc"
  CONVERTER_TEST="$OVERLAY/tests/kwin_frame_converter_test.cpp"
  if command -v clang++ >/dev/null 2>&1; then CXX="$(command -v clang++)"; else CXX="$(command -v g++)"; fi
  echo "Frame converter compiler=$CXX"
  "$CXX" -std=c++17 -Wall -Wextra -Werror -pedantic -I"$OVERLAY/linux" "$CONVERTER" "$CONVERTER_TEST" -o "$TMP/kwin_frame_test"
  "$TMP/kwin_frame_test"

  echo
  echo "=== flutter pub get ==="
  cd "$PROJECT"
  flutter pub get

  echo
  echo "=== Verify resolved flutter_webrtc path ==="
  python3 - "$PROJECT" <<'PY'
import json
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse
project = Path(sys.argv[1]).resolve()
cfg = project / ".dart_tool/package_config.json"
if not cfg.is_file():
    raise SystemExit("package_config.json was not generated")
data = json.loads(cfg.read_text())
pkg = next(item for item in data["packages"] if item["name"] == "flutter_webrtc")
uri = pkg["rootUri"]
parsed = urlparse(uri)
actual = Path(unquote(parsed.path)).resolve() if parsed.scheme == "file" else (cfg.parent / unquote(uri)).resolve()
expected = (project / "third_party/flutter_webrtc_local").resolve()
print(f"resolved={actual}")
print(f"expected={expected}")
if actual != expected:
    raise SystemExit("flutter_webrtc resolved to a different package")
print("LOCAL_FLUTTER_WEBRTC_OVERRIDE_OK")
PY

  echo
  echo "=== flutter analyze (non-blocking diagnostic) ==="
  set +e
  flutter analyze
  ANALYZE_RC=$?
  echo "FLUTTER_ANALYZE_RC=$ANALYZE_RC"
  echo
  echo "=== flutter test --concurrency=1 ==="
  flutter test --concurrency=1
  TEST_RC=$?
  echo "FLUTTER_TEST_RC=$TEST_RC"
  set -e

  echo
  echo "=== Linux Debug build ==="
  flutter build linux --debug
  BIN="$PROJECT/build/linux/x64/debug/bundle/black_hydra"
  [[ -x "$BIN" ]] || fail "Debug binary was not produced: $BIN"
  NATIVE_OBJECTS="$(find "$PROJECT/build/linux/x64/debug" -type f     \( -name '*kwin_screencast_capture*' -o -name '*kwin_frame_converter*' \)     -print 2>/dev/null || true)"
  if [[ -z "$NATIVE_OBJECTS" ]]; then
    fail "Build succeeded but KWin native object files were not generated; native backend was not compiled"
  fi
  echo "NATIVE_KWIN_OBJECTS:"
  printf '%s\n' "$NATIVE_OBJECTS"
  sha256sum "$BIN"
  echo "BUILD_KWIN_NATIVE_DEBUG_OK"
} 2>&1 | tee "$LOG"

RC=${PIPESTATUS[0]}
set -e
printf '\nBuild script result: RC=%s\nLog: %s\n' "$RC" "$LOG" | tee "$REPORT"
if [[ "$RC" -ne 0 ]]; then
  printf 'Native overlay has not been validated by a successful Linux build.\n' | tee -a "$REPORT"
  exit "$RC"
fi
printf 'Linux Debug build completed. Runtime KWin/PipeWire frame delivery still needs a real Plasma Wayland session.\n' | tee -a "$REPORT"
sha256sum "$PROJECT/build/linux/x64/debug/bundle/black_hydra" | tee -a "$REPORT"
printf 'Result report: %s\n' "$REPORT"
