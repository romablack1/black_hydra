# BLACK HYDRA +39 — закрепление KWin Screencast permission

Это небольшой source patch для уже зарегистрированного в пользовательском KDE desktop entry.

## Что меняется

- `linux/runner/com.blackhydra.black_hydra.desktop`: добавляет `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1` в штатный desktop-шаблон приложения.
- `scripts/install-linux-user.sh`: всегда сохраняет это разрешение в `~/.local/share/applications/com.blackhydra.black_hydra.desktop` даже если установка выполняется из старого bundle без нового ключа. `Exec` по-прежнему переписывается на абсолютный путь установленного бинарника.

## Что не меняется

Этот патч только закрепляет регистрацию права в исходниках и установщике. Он **не реализует** KWin Screencast protocol client, PipeWire stream consumer, передачу кадров в WebRTC или EIS/libei input. Он не должен рассматриваться как готовое исправление LIVE.

## Применение

Распаковать ZIP в корень `BLACK_HYDRA_1.2.4+39_SOURCE`, после резервного копирования двух файлов:

```bash
BACKUP="$HOME/BLACK_HYDRA_PERMISSION_SOURCE_BACKUP_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP/linux/runner" "$BACKUP/scripts"
cp -a linux/runner/com.blackhydra.black_hydra.desktop "$BACKUP/linux/runner/"
cp -a scripts/install-linux-user.sh "$BACKUP/scripts/"
unzip -oq "$HOME/Загрузки/BLACK_HYDRA_1.2.4+39_KWIN_PERMISSION_PERSIST_PATCH_20261207.zip" -d "$PWD"
bash -n scripts/install-linux-user.sh
```

Существующий установленный desktop entry уже зарегистрирован; для текущего бинарника повторно запускать установщик не требуется. При следующей сборке/установке ключ будет сохранён.
