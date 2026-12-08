#!/usr/bin/env bash
set -u

OUT="${1:-$HOME/black-hydra-pipewire-enospc-$(date +%F-%H%M%S).txt}"
mkdir -p "$(dirname "$OUT")"
exec > >(tee "$OUT") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
run() {
  printf '\n$'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 || printf '[exit=%s]\n' "$?"
}

section 'HOST / TIME'
date --iso-8601=seconds
uname -a
id

section 'FILESYSTEM SPACE / INODES'
run df -h "$HOME" "/run/user/$(id -u)" /tmp
run df -i "$HOME" "/run/user/$(id -u)" /tmp

section 'FILE DESCRIPTOR LIMITS'
printf 'shell ulimit -n: '; ulimit -n
cat /proc/sys/fs/file-nr 2>/dev/null || true
cat /proc/sys/fs/file-max 2>/dev/null || true
for proc_name in pipewire wireplumber; do
  while read -r pid; do
    [[ -n "$pid" ]] || continue
    printf '\nPID %s (%s) open FDs: ' "$pid" "$proc_name"
    find "/proc/$pid/fd" -mindepth 1 -maxdepth 1 -type l 2>/dev/null | wc -l
    sed -n '1,24p' "/proc/$pid/limits" 2>/dev/null || true
  done < <(pgrep -x "$proc_name" 2>/dev/null || true)
done

section 'PIPEWIRE SERVICE STATE'
run systemctl --user --no-pager --full status pipewire.service wireplumber.service pipewire-pulse.service
if command -v wpctl >/dev/null 2>&1; then run wpctl status; fi
if command -v pw-cli >/dev/null 2>&1; then
  run pw-cli info 0
  printf '\n$ pw-cli ls Node (first 180 lines)\n'
  pw-cli ls Node 2>&1 | sed -n '1,180p'
  printf '\n$ pw-cli ls Client (first 160 lines)\n'
  pw-cli ls Client 2>&1 | sed -n '1,160p'
fi

section 'PORTAL SERVICE STATE'
run systemctl --user --no-pager --full status xdg-desktop-portal.service xdg-desktop-portal-kde.service plasma-xdg-desktop-portal-kde.service
printf '\nUser portal-related units:\n'
systemctl --user list-units --all --no-pager 2>/dev/null | grep -Ei 'portal|pipewire|wireplumber' | head -100 || true

section 'PIPEWIRE / WIREPLUMBER JOURNAL (2026-12-07)'
journalctl --user --since '2026-12-07 00:00:00' --no-pager -n 260 -u pipewire.service -u wireplumber.service -u pipewire-pulse.service 2>&1 || true

section 'PORTAL JOURNAL (2026-12-07)'
journalctl --user --since '2026-12-07 00:00:00' --no-pager -n 220 -u xdg-desktop-portal.service -u xdg-desktop-portal-kde.service -u plasma-xdg-desktop-portal-kde.service 2>&1 || true

section 'KERNEL JOURNAL (OOM / GPU / DRM)'
journalctl -k --since '2026-12-07 00:00:00' --no-pager -n 180 2>&1 || true

section 'COREDUMP LIST (TODAY)'
if command -v coredumpctl >/dev/null 2>&1; then
  coredumpctl list --since '2026-12-07 00:00:00' --reverse --no-pager 2>&1 | head -80 || true
  section 'COREDUMP INFO FOR REPORTED PID 603496'
  coredumpctl info --no-pager 603496 2>&1 || true
else
  echo 'coredumpctl not installed.'
fi

section 'END'
printf 'Report saved to: %s\n' "$OUT"
echo 'Read-only report: no service was restarted and no files/permissions were changed.'
