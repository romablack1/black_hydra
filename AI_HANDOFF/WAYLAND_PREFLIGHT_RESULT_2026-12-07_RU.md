# Результат Wayland preflight BLACK HYDRA — 2026-12-07

Основано на отчёте пользователя `black-hydra-wayland-preflight-20261207-191740.txt`.

## Положительные факты

- Linux CachyOS, Plasma/KWin 6.8.3, Wayland session.
- KWin объявляет `zkde_screencast_unstable_v1` version 6; `wayland-info` его обнаружил.
- Portal RemoteDesktop version 2, AvailableDeviceTypes=7; ScreenCast version 6.
- `libei 1.6.0` установлен.
- PipeWire 1.6.12, WirePlumber 0.5.19, KPipeWire 6.8.3.
- `xdg-desktop-portal-kde` и `kpipewire` прошли `pacman -Qkk` без изменённых файлов.
- GPU: AMD integrated Radeon 610M / amdgpu; Mesa 26.3.1, accelerated rendering.
- Установленный BLACK HYDRA бинарник: `~/.local/opt/black-hydra/black_hydra`; APP_ID `com.blackhydra.black_hydra`.

## Недостающие компоненты

- Для основного desktop entry отсутствует `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`.
- Вывод KDE authorization store пустой: RemoteDesktop pre-authorization не подтверждён.
- В +39 нет direct KWin live PipeWire consumer и нет Portal RemoteDesktop/EIS implementation.

## Подтверждённые симптомы

- PipeWire remote errors: `-2 target not found`, `-2 no global`, `-2 unknown resource`.
- `PipeWireDelegate.qml:305`: `itemName of null`.
- `ScreenChooserDialog.qml:50`: `GeometryFilterModel is not a type`.
- Есть `Start error: -28 ENOSPC` («No space left on device»).
- `black_hydra` dumped core with SIGSEGV (PID 603496); подробный backtrace не приложен.

## Что не доказано

- Не доказано, что два окна создаются двумя независимыми capturers.
- Наличие KWin global не доказывает успешное создание stream/node или передачу видео кадров.
- Наличие `libei` не доказывает, что приложение подключилось к EIS или что ввод работает на lock screen.
- `ENOSPC` не доказывает заполнение файловой системы; требуются `df`, PipeWire state/logs and coredump backtrace.
- `pacman -Qkk` success не доказывает, что QML imports or runtime module resolution are healthy.

## Следующие действия

1. Зарегистрировать exact-path KWin permission sidecar для установленного executable.
2. Создать минимальный KWin protocol + PipeWire smoke test, подтвердить `stream created`, node id, PipeWire format negotiation and actual frames.
3. Реализовать production capture backend and independent session lifecycle.
4. Реализовать отдельный RemoteDesktop v2 + ConnectToEIS path with exact app_id pre-authorization.
5. Снять `df -h`, `df -i`, PipeWire node/client inventory and full coredump backtrace before treating ENOSPC/SIGSEGV as fixed.
