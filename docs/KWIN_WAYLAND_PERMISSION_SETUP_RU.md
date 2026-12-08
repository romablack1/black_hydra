# BLACK HYDRA — разрешение KWin Wayland Screencast

## Подтверждено на CachyOS пользователя (2026-12-07)

- KDE Plasma / KWin: 6.8.3.
- `zkde_screencast_unstable_v1` объявлен KWin, версия интерфейса 6.
- `xdg-desktop-portal` RemoteDesktop v2 и ScreenCast v6 доступны.
- `libei` 1.6.0 установлен.
- Пользовательский desktop entry BLACK HYDRA сейчас содержит только `X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2`; запись `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1` отсутствовала.
- Текущий +39 не содержит live KWin/PipeWire backend и не содержит EIS/libei input backend.

## Как устроено разрешение прямого KWin Screencast

KWin проверяет desktop entry с ключом:

`X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`

и `Exec=` с точным абсолютным путём к исполняемому файлу процесса (`/proc/<pid>/exe`). Поэтому для разрешения создан отдельный файл:

`~/.local/share/applications/com.blackhydra.black_hydra.kwin.desktop`

В его `Exec=` путь намеренно записывается без кавычек, в отличие от обычного launcher desktop entry. На текущей установке ожидается:

`/home/romablack1/.local/opt/black-hydra/black_hydra`

Это только регистрация KWin screen-capture permission. Она не реализует PipeWire frame consumer, не включает LIVE и не разрешает удалённый ввод.

## Установка записи

```bash
bash scripts/register-kwin-screencast-permission.sh
```

Скрипт делает backup существующей записи, пишет временный файл и атомарно заменяет её, затем обновляет KService cache, если `kbuildsycoca6` доступен. `bash -n` и изолированный тест генерации/идемпотентности пройдены.

## Отдельно про RemoteDesktop/EIS

KDE Portal pre-authorization — отдельная настройка. Начиная с Plasma 6.3 KDE документирует permission store `kde-authorized`, но поддерживаемый тип здесь — `remote-desktop`. Она не даёт разрешение KWin Screencast и не должна подменять его. Добавлять grant следует только после реализации корректной Portal RemoteDesktop v2 session, регистрации точного `app_id`, `Start` и `ConnectToEIS`.

## Ограничения протокола

`zkde_screencast_unstable_v1` — KDE-specific unstable interface. В документации протокола прямо предупреждается, что это деталь реализации desktop environment и обратная несовместимость возможна без повышения major version. Реализация должна иметь version/capability checks и Portal fallback.

## Оставшиеся неисправности из preflight

- PipeWire возвращал `-2 target not found` и `-2 unknown resource`.
- Есть события `-28 ENOSPC` при старте потока. Это может быть нехватка дискового/иного ресурса или внутреннего ресурса PipeWire; одного лога недостаточно, чтобы определить причину.
- `black_hydra` завершался с SIGSEGV (PID 603496, runtime path `~/.local/opt/black-hydra/black_hydra`). Нужен `coredumpctl info`/backtrace для root cause.
- `GeometryFilterModel is not a type` и `PipeWireDelegate.qml: itemName of null` происходят в generic Portal UI. Проверка целостности пакетов не нашла изменённых файлов, поэтому переустановка KDE пока не обоснована.

## Запреты

Не включать `KWIN_WAYLAND_NO_PERMISSION_CHECKS=1`, не выдавать `CAP_SYS_ADMIN`, не использовать wildcard/empty app_id для pre-authorization и не смешивать EIS с Portal `Notify*` после успешного `ConnectToEIS`.
