#!/usr/bin/env bash
# Read-only KRDP preflight for the currently logged-in KDE user session.
# This script never installs packages, starts/enables services or changes firewall rules.
set +e
printf '========== BLACK HYDRA / KRDP PREFLIGHT ==========\n'

if command -v pacman >/dev/null 2>&1; then
  if pacman -Q krdp >/dev/null 2>&1; then
    printf 'PASS: пакет krdp установлен: '
    pacman -Q krdp
  else
    echo 'MISSING: пакет krdp не установлен.'
    echo 'Установить вручную на CachyOS: sudo pacman -S krdp'
  fi
else
  echo 'INFO: pacman не найден; проверка пакета пропущена.'
fi

if command -v krdpserver >/dev/null 2>&1; then
  printf 'PASS: krdpserver найден: '
  command -v krdpserver
else
  echo 'MISSING: исполняемый файл krdpserver не найден.'
fi

UNIT='app-org.kde.krdpserver.service'
if command -v systemctl >/dev/null 2>&1; then
  enabled="$(systemctl --user is-enabled "$UNIT" 2>/dev/null)"
  active="$(systemctl --user is-active "$UNIT" 2>/dev/null)"
  printf 'User service %s: enabled=%s active=%s\n' "$UNIT" "${enabled:-unknown}" "${active:-unknown}"
  if [[ "$active" == 'active' ]]; then
    echo 'PASS: пользовательская служба KRDP активна.'
  else
    echo 'INFO: KRDP не активен. Сначала настрой и включи Remote Desktop в KDE System Settings.'
  fi
else
  echo 'INFO: systemctl не найден; проверка службы пропущена.'
fi

if command -v ss >/dev/null 2>&1; then
  printf '\n========== LISTENING RDP SOCKETS ==========\n'

  sockets="$(ss -ltnp '( sport = :3389 )' 2>/dev/null)"
  if [[ -n "$sockets" ]]; then
    printf '%s\n' "$sockets"
    echo 'PASS: TCP/3389 слушается локальным процессом.'
  else
    echo 'INFO: TCP/3389 сейчас не слушается.'
  fi
else
  echo 'INFO: ss не найден; проверка TCP/3389 пропущена.'
fi

printf '\nВажно: это только диагностика локального состояния. Она не включает RDP и не открывает 3389 в Интернет. Для Guacamole направляй RDP к домашнему хосту через внутреннюю Docker-сеть.'
