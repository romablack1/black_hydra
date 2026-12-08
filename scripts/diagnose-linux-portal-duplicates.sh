#!/usr/bin/env bash
set -u

APP_ID="com.blackhydra.black_hydra"

printf '%s\n' '========== BLACK HYDRA PROCESSES =========='
ps -eo pid,ppid,lstart,args --sort=start_time | grep -E '[b]lack_hydra|[m]y_application' || true

printf '\n%s\n' '========== EXECUTABLE PATHS =========='
while read -r pid; do
  [ -r "/proc/$pid/exe" ] || continue
  printf 'PID %s -> ' "$pid"
  readlink -f "/proc/$pid/exe" || true
  printf 'CMD: '
  tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true
  printf '\n'
done < <(pgrep -f 'black_hydra|my_application' || true)

printf '\n%s\n' '========== DESKTOP IDENTITY =========='
grep -H -E '^(Exec|StartupWMClass|X-KDE-DBUS-Restricted-Interfaces|Name)=' \
  "${XDG_DATA_HOME:-$HOME/.local/share}/applications/$APP_ID.desktop" \
  "${XDG_DATA_HOME:-$HOME/.local/share}/applications/$APP_ID.capture.desktop" \
  2>/dev/null || true

printf '\n%s\n' '========== USER PORTAL SERVICES =========='
busctl --user list 2>/dev/null | grep -E 'org.freedesktop.portal.Desktop|org.kde.KWin' || true

printf '\n%s\n' '========== ENVIRONMENT =========='
printf 'XDG_SESSION_TYPE=%s\nWAYLAND_DISPLAY=%s\nXDG_CURRENT_DESKTOP=%s\n' \
  "${XDG_SESSION_TYPE:-}" "${WAYLAND_DISPLAY:-}" "${XDG_CURRENT_DESKTOP:-}"

printf '\n%s\n' '[INFO] Read-only diagnostics: no process is killed and no portal setting is changed.'
