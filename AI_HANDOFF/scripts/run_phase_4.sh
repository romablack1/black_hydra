#!/usr/bin/env bash
# Phase 4: full Flutter regression suite and local Plasma/Portal diagnostics.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="${XDG_DOWNLOAD_DIR:-$HOME/Загрузки}"
mkdir -p "$OUT"
LOG="$OUT/BLACK_HYDRA_PHASE4_${STAMP}.log"
REPORT="$OUT/BLACK_HYDRA_PHASE4_${STAMP}_REPORT.txt"

set +e
(
  set -Eeuo pipefail
  [[ -f "$PROJECT/pubspec.yaml" ]] || { echo "PROJECT_SOURCE/pubspec.yaml not found"; false; }
  command -v flutter >/dev/null 2>&1 || { echo "flutter not in PATH"; false; }
  cd "$PROJECT"
  echo "PROJECT=$PROJECT"
  echo "=== Full Flutter analyzer (errors/warnings fatal; info lints non-fatal) ==="
  ANALYZE_LOG="$OUT/BLACK_HYDRA_PHASE4_${STAMP}_ANALYZE.txt"
  set +e
  # PHASE4_ANALYZE_SCOPE_V12: first-party lib/ and test/ only
  flutter analyze lib test --no-pub --fatal-warnings --no-fatal-infos 2>&1 | tee "$ANALYZE_LOG"
  ANALYZE_RC=${PIPESTATUS[0]}
  set -e
  echo "ANALYZE_RC=$ANALYZE_RC (errors/warnings fatal; infos non-fatal)"
  if [[ "$ANALYZE_RC" -ne 0 ]]; then
    echo "Full analyzer reported errors/warnings or a tool failure; stop before full tests."
    false
  fi
  echo
  echo "=== Full serial Flutter test suite ==="
  flutter test --concurrency=1
  echo
  echo "=== Verify KWin + EIS native objects already exist ==="
  for config in debug release; do
    ROOT="$PROJECT/build/linux/x64/$config"
    [[ -x "$ROOT/bundle/black_hydra" ]] || { echo "$config binary missing; run Phase 3 first"; false; }
    for object in kwin_screencast_capture kwin_frame_converter kde_remote_desktop_eis; do
      MATCHES="$(find "$ROOT" -type f -name "*${object}*" -print 2>/dev/null || true)"
      printf '%s\n' "$MATCHES"
      grep -q "$object" <<<"$MATCHES" || { echo "$config missing object $object"; false; }
    done
    sha256sum "$ROOT/bundle/black_hydra"
  done
  echo
  echo "=== Portal / PipeWire / Plasma runtime diagnostics (read-only) ==="
  for cmd in busctl pw-cli pactl qdbus6 kwin_wayland journalctl; do
    if command -v "$cmd" >/dev/null 2>&1; then printf '%s=%s\n' "$cmd" "$(command -v "$cmd")"; else printf '%s=NOT_FOUND\n' "$cmd"; fi
  done
  if command -v busctl >/dev/null 2>&1; then
    echo "--- RemoteDesktop portal interface ---"
    busctl --user introspect org.freedesktop.portal.Desktop \
      /org/freedesktop/portal/desktop org.freedesktop.portal.RemoteDesktop || true
    echo "--- ScreenCast portal interface ---"
    busctl --user introspect org.freedesktop.portal.Desktop \
      /org/freedesktop/portal/desktop org.freedesktop.portal.ScreenCast || true
  fi
  if command -v pw-cli >/dev/null 2>&1; then
    echo "--- PipeWire core ---"
    pw-cli info 0 || true
    echo "--- PipeWire nodes ---"
    pw-cli ls Node || true
  fi
  echo "--- Session and versions ---"
  printf 'XDG_SESSION_TYPE=%s\nWAYLAND_DISPLAY=%s\nDESKTOP_SESSION=%s\n' \
    "${XDG_SESSION_TYPE:-}" "${WAYLAND_DISPLAY:-}" "${DESKTOP_SESSION:-}"
  if command -v plasmashell >/dev/null 2>&1; then plasmashell --version || true; fi
  if command -v pipewire >/dev/null 2>&1; then pipewire --version || true; fi
  if command -v xdg-desktop-portal >/dev/null 2>&1; then xdg-desktop-portal --version || true; fi
  echo
  echo "FULL_FLUTTER_ANALYZE_AND_TESTS_OK"
  echo "RUNTIME_GUI_TESTS_REQUIRED=1"
) 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
printf 'PHASE=4\nRC=%s\nLOG=%s\n' "$RC" "$LOG" | tee "$REPORT"
if [[ "$RC" -ne 0 ]]; then
  echo "Phase 4 stopped at the first failing command. See the phase-specific log." | tee -a "$REPORT"
  exit "$RC"
fi
echo "Phase 4 build/regression checks complete. Actual KWin/PipeWire/EIS desktop and phone interaction must still be exercised using the checklist." | tee -a "$REPORT"
