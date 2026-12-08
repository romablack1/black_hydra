#!/usr/bin/env bash
set -Eeuo pipefail

APP_ID="com.blackhydra.black_hydra"
DEFAULT_BIN="$HOME/.local/opt/black-hydra/black_hydra"
BIN="${1:-$DEFAULT_BIN}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
DESKTOP_DIR="$DATA_HOME/applications"
DESKTOP_FILE="$DESKTOP_DIR/$APP_ID.kwin.desktop"

if [[ ! -x "$BIN" ]]; then
  echo "BLACK HYDRA binary is not executable: $BIN" >&2
  exit 1
fi

# KWin compares the raw Exec= value against /proc/<pid>/exe. Use the canonical
# absolute path and deliberately do not quote it. This installation path must
# not contain whitespace because KWin's permission matcher compares strings.
BIN_REAL="$(readlink -f -- "$BIN")"
if [[ "$BIN_REAL" != /* ]]; then
  echo "Could not resolve an absolute BLACK HYDRA executable path: $BIN_REAL" >&2
  exit 1
fi
if [[ "$BIN_REAL" =~ [[:space:]] ]]; then
  echo "The executable path contains whitespace; KWin exact-path matching would be ambiguous: $BIN_REAL" >&2
  exit 1
fi

install -d -m 0755 "$DESKTOP_DIR"
if [[ -e "$DESKTOP_FILE" ]]; then
  BACKUP="$DESKTOP_FILE.backup.$(date +%Y%m%d_%H%M%S)"
  cp -a -- "$DESKTOP_FILE" "$BACKUP"
  printf 'Previous KWin permission entry backed up: %s\n' "$BACKUP"
fi

TMP="$(mktemp "$DESKTOP_DIR/.${APP_ID}.kwin.desktop.XXXXXX")"
trap 'rm -f -- "$TMP"' EXIT
cat > "$TMP" <<DESKTOP
[Desktop Entry]
Type=Application
Name=BLACK HYDRA KWin Screencast Permission
Comment=Allow BLACK HYDRA to use the KDE KWin Wayland screencast protocol
Exec=$BIN_REAL
NoDisplay=true
X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1
DESKTOP
chmod 0644 "$TMP"
mv -f -- "$TMP" "$DESKTOP_FILE"
trap - EXIT

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$DESKTOP_FILE"
fi

if command -v kbuildsycoca6 >/dev/null 2>&1; then
  kbuildsycoca6 --noincremental >/dev/null 2>&1 || {
    echo "Warning: kbuildsycoca6 failed; the permission entry is written but KDE cache refresh did not complete." >&2
  }
fi

printf '\nKWin Screencast permission entry written:\n%s\n' "$DESKTOP_FILE"
printf 'Exec=%s\n' "$BIN_REAL"
printf 'X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1\n'
printf '\nThis registers the executable for KWin screen capture only. It does NOT implement a live capture backend and does NOT grant RemoteDesktop/EIS input permission.\n'
