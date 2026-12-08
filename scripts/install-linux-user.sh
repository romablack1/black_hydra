#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE="${1:-$ROOT/build/linux/x64/release/bundle}"
APP_ID="com.blackhydra.black_hydra"
APP_DIR="$HOME/.local/opt/black-hydra"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
DESKTOP_DIR="$DATA_HOME/applications"
ICON_DIR="$DATA_HOME/icons/hicolor/512x512/apps"

if [[ ! -x "$BUNDLE/black_hydra" ]]; then
  echo "Не найден исполняемый файл: $BUNDLE/black_hydra" >&2
  echo "Сначала выполни scripts/build-linux.sh или передай путь к распакованному bundle." >&2
  exit 1
fi
if [[ ! -x "$BUNDLE/black_hydra_kwin_capture" ]]; then
  echo "Предупреждение: GIO helper KWin ScreenShot2 не найден; на KDE Wayland захват перейдёт к Spectacle." >&2
fi

STAGING="$APP_DIR.new"
rm -rf "$STAGING"
mkdir -p "$(dirname "$APP_DIR")"
cp -a "$BUNDLE" "$STAGING"
if [[ -d "$APP_DIR" ]]; then
  BACKUP="$APP_DIR.backup.$(date +%Y%m%d_%H%M%S)"
  cp -a "$APP_DIR" "$BACKUP"
  printf 'Предыдущая установка сохранена: %s\n' "$BACKUP"
fi
rm -rf "$APP_DIR"
mv "$STAGING" "$APP_DIR"

install -d "$DESKTOP_DIR" "$ICON_DIR"
DESKTOP_SOURCE="$APP_DIR/share/applications/$APP_ID.desktop"
CAPTURE_DESKTOP_SOURCE="$APP_DIR/share/applications/$APP_ID.capture.desktop"
if [[ ! -f "$DESKTOP_SOURCE" ]]; then
  echo "В bundle отсутствует desktop-файл с разрешением KWin ScreenShot2." >&2
  exit 1
fi

# KWin matches the running executable to the absolute Exec= path in this file.
# Escape the characters that have special meaning in Desktop Entry quoted args.
APP_EXEC="$APP_DIR/black_hydra"
APP_EXEC="${APP_EXEC//\\/\\\\}"
APP_EXEC="${APP_EXEC//\"/\\\"}"
# KWin grants the unstable native screencast protocol only when the desktop
# entry advertises it and Exec resolves to this exact installed executable.
# Keep this permission in the installer output even when an older bundle is used.
KWIN_WAYLAND_INTERFACES="zkde_screencast_unstable_v1"
awk -v exec_path="$APP_EXEC" -v kwin_interfaces="$KWIN_WAYLAND_INTERFACES" '
  /^Exec=/ {
    print "Exec=\"" exec_path "\""
    exec_done=1
    next
  }
  /^X-KDE-Wayland-Interfaces=/ {
    if (!kwin_done) print "X-KDE-Wayland-Interfaces=" kwin_interfaces
    kwin_done=1
    next
  }
  { print }
  END {
    if (!exec_done) print "Exec=\"" exec_path "\""
    if (!kwin_done) print "X-KDE-Wayland-Interfaces=" kwin_interfaces
  }
' "$DESKTOP_SOURCE" > "$DESKTOP_DIR/$APP_ID.desktop"

if [[ -f "$CAPTURE_DESKTOP_SOURCE" ]]; then
  CAPTURE_EXEC="$APP_DIR/black_hydra_kwin_capture"
  CAPTURE_EXEC="${CAPTURE_EXEC//\\/\\\\}"
  CAPTURE_EXEC="${CAPTURE_EXEC//\"/\\\"}"
  awk -v exec_path="$CAPTURE_EXEC" '
    /^Exec=/ { print "Exec=\"" exec_path "\""; replaced=1; next }
    { print }
    END { if (!replaced) { print "Exec=\"" exec_path "\"" } }
  ' "$CAPTURE_DESKTOP_SOURCE" > "$DESKTOP_DIR/$APP_ID.capture.desktop"
fi

if [[ -f "$APP_DIR/share/icons/hicolor/512x512/apps/$APP_ID.png" ]]; then
  install -m 0644 "$APP_DIR/share/icons/hicolor/512x512/apps/$APP_ID.png" "$ICON_DIR/$APP_ID.png"
fi

if command -v kbuildsycoca6 >/dev/null 2>&1; then
  kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
elif command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
fi

printf 'BLACK HYDRA установлена: %s\n' "$APP_DIR/black_hydra"
printf 'KWin-разрешение зарегистрировано: %s\n' "$DESKTOP_DIR/$APP_ID.desktop"
if [[ -f "$DESKTOP_DIR/$APP_ID.capture.desktop" ]]; then printf 'KWin helper разрешение зарегистрировано: %s\n' "$DESKTOP_DIR/$APP_ID.capture.desktop"; fi
printf 'Запуск из меню KDE: BLACK HYDRA (рекомендуется для корректного App ID портала).\n'
printf 'Ручной запуск: %s\n' "$APP_DIR/black_hydra"
