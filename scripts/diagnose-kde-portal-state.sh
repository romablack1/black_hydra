#!/usr/bin/env bash
set -Eeuo pipefail

APP_ID="com.blackhydra.black_hydra"
PORTAL_PID="$(pgrep -xo xdg-desktop-portal-kde || true)"
PIPEWIRE_PID="$(pgrep -xo pipewire || true)"

echo '========== SESSION =========='
printf 'XDG_SESSION_TYPE=%s\n' "${XDG_SESSION_TYPE:-unknown}"
printf 'XDG_CURRENT_DESKTOP=%s\n' "${XDG_CURRENT_DESKTOP:-unknown}"
printf 'App ID: %s\n' "$APP_ID"

echo '\n========== PACKAGE VERSIONS =========='
if command -v pacman >/dev/null 2>&1; then
  pacman -Q xdg-desktop-portal xdg-desktop-portal-kde plasma-workspace pipewire wireplumber mesa 2>&1 || true
fi

echo '\n========== PORTAL PROCESS / FD COUNT =========='
if [[ -n "$PORTAL_PID" ]]; then
  printf 'PID: %s\n' "$PORTAL_PID"
  printf 'Open FDs: '; find "/proc/$PORTAL_PID/fd" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l
  printf 'Soft/hard nofile: '; awk '/Max open files/ {print $4 "/" $5}' "/proc/$PORTAL_PID/limits" 2>/dev/null || true
else
  echo 'xdg-desktop-portal-kde process not found'
fi

if [[ -n "$PIPEWIRE_PID" ]]; then
  printf 'PipeWire PID: %s; open FDs: ' "$PIPEWIRE_PID"
  find "/proc/$PIPEWIRE_PID/fd" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l
fi

echo '\n========== PORTAL JOURNAL (last 15 minutes) =========='
journalctl --user -u xdg-desktop-portal.service --since '-15 min' --no-pager 2>/dev/null | grep -Ei 'error|fail|screencast|pipewire|target not found|itemName|global' | tail -100 || true
journalctl --user --since '-15 min' --no-pager 2>/dev/null | grep -Ei 'xdg-desktop-portal-kde.*(error|fail|PipeWire remote|itemName)' | tail -100 || true

echo '\n========== GRAPHICS =========='
printf 'Renderer env: FLUTTER_LINUX_RENDERER=%s\n' "${FLUTTER_LINUX_RENDERER:-unset}"
printf 'GL env: LIBGL_ALWAYS_SOFTWARE=%s\n' "${LIBGL_ALWAYS_SOFTWARE:-unset}"
if command -v glxinfo >/dev/null 2>&1; then glxinfo -B 2>&1 | grep -Ei 'OpenGL vendor|OpenGL renderer|OpenGL version' || true; fi

echo '\nRead-only diagnostic complete. No services were restarted and no settings were changed.'
