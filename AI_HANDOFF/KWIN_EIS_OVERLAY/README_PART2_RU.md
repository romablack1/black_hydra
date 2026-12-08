# BLACK HYDRA 1.2.4+39 — PART 2: KDE RemoteDesktop v2 + libei/EIS

Эта часть добавляет независимый контур удалённого ввода для Linux/KDE Wayland. Она рассчитана на уже подключённую локальную копию `flutter_webrtc 1.7.0` по пути `third_party/flutter_webrtc_local` и применяется поверх Part 1 (KWin v6 → PipeWire → WebRTC).

## Что реализовано в исходниках overlay

- Отдельная XDG `org.freedesktop.portal.RemoteDesktop` v2 session: `CreateSession → SelectDevices → Start → ConnectToEIS`.
- Регистрация точного app ID `com.blackhydra.black_hydra` через `org.freedesktop.host.portal.Registry.Register` на отдельном D-Bus соединении до первого portal method call. Никакого пустого ID или wildcard.
- `persist_mode=2`; одноразовый restore token хранится только в существующем PIN/AES-256-GCM vault BLACK HYDRA. Токен не пишется в plaintext и не выводится в лог.
- Ротация token после успешного `Start()`, в том числе если `ConnectToEIS()` затем завершается ошибкой. Старый токен заменяется только валидным новым и только после атомарной записи vault.
- Libei sender на выделенном GLib context/thread: keyboard, UTF-8 text, relative/absolute pointer, buttons, scroll, touch. Capability проверяется до отправки; touch/absolute события требуют валидных EIS regions.
- Touch и absolute pointer получают нормализованные координаты из preview и переводят их в desktop-wide logical coordinates EIS с учётом `ei_region_get_x/y()`. `ei_region_contains()` валидирует область. `ei_region_convert_point()` здесь не вызывается: EIS absolute/touch события должны попадать в объявленную область, а вычитание её origin смещало бы курсор.
- После установления EIS не используются D-Bus `Notify*` методы. При активной EIS-сессии приложение не запускает параллельный вводчик для тех же действий.
- Раздельный lifecycle WSS host, KWin capture и RemoteDesktop/EIS. Stop отменяет ожидающий portal request, освобождает зажатые keys/buttons/touches, закрывает session/FD/EI context и позволяет reconnect.
- Вызовы EIS в общем коде `flutter_webrtc` защищены `BLACK_HYDRA_HAVE_KDE_EIS`; libei/GIO Unix линкуются только Linux CMake target.

## Важные ограничения

1. Этот overlay **не является подтверждённой runtime-сборкой** в текущей среде автора: здесь отсутствуют `flutter`, `dart`, GTK/GIO/libei development packages. Поэтому source-contract и fixture tests не заменяют сборку на CachyOS.
2. В Part 1 KWin-native capture использует KWin Screencast, а этот overlay создаёт отдельную RemoteDesktop session для input. Это штатно для KDE-пути, но не является единой Portal ScreenCast+RemoteDesktop session.
3. Для не-KDE desktop Part 1 может перейти на generic `getDisplayMedia()` Portal, но автоматическое объединение этой ScreenCast session с RemoteDesktop/EIS session через общий session handle в этом выпуске **не реализовано**. Не считать общий Portal fallback полностью завершённым.
4. `kde-authorized` preauthorization зависит от KDE Portal/backend и установленного Plasma. При отсутствии сохранённой авторизации первое разрешение остаётся за пользователем. Этот код не обходит системную безопасность.
5. Touch, absolute pointer и text могут быть не представлены текущим EIS seat. В этом случае действие возвращает `false`; capability не выдумывается.
6. Android/Realme 14T, Windows, macOS и iOS не проверялись на устройствах. EIS-код является Linux-only.

## Предварительные условия на CachyOS

Нужны исходные заголовки и pkg-config файлы, не только runtime libraries:

```bash
pkg-config --modversion gtk+-3.0 wayland-client libpipewire-0.3 gio-2.0 gio-unix-2.0 libei-1.0
command -v wayland-scanner
```

Пакеты обычно включают `gtk3`, `wayland`, `pipewire`, `glib2`, `libei`, `base-devel`, `cmake`, `ninja`, `pkgconf`, `clang`. Не обновляй всю систему ради этой проверки; устанавливай отсутствующий пакет только после того, как `pkg-config` показал конкретно отсутствующий модуль.

## Применение по четырём checkpoint-фазам

Рекомендуемый порядок и смысл каждой независимой фазы описан в `AI_HANDOFF/README_PHASES_RU.md`. Не запускай старый `scripts/build_both_parts.sh`: он собран до добавления generic-fix, runtime JPEG recovery и нормализованного EIS ввода. Используй фазовые scripts из общего каталога:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_1.sh" "$PROJECT"
# После проверки отдельного RC=0 отчёта:
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_2.sh" "$PROJECT"
# Затем:
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_3.sh" "$PROJECT"
# Полный набор регрессий и read-only runtime диагностика:
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_4.sh" "$PROJECT"
```

Каждая фаза сохраняет собственный лог и отчёт в `~/Загрузки/`. Установленная копия приложения не заменяется. Полный runtime чек-лист находится в `AI_HANDOFF/RUNTIME_CHECKLIST_RU.md`.

## Разрешение KDE без обхода безопасности

Установленный desktop entry должен иметь basename/app ID `com.blackhydra.black_hydra`, правильный абсолютный `Exec`, и `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1` для Part 1.

Если в твоей сборке KDE поддерживается permission table `kde-authorized`, можно отдельно предварительно разрешить RemoteDesktop именно этому приложению:

```bash
flatpak permission-set kde-authorized remote-desktop com.blackhydra.black_hydra yes
```

Это не универсальная команда для всех DE и не заменяет штатную первую выдачу разрешения, если backend не поддерживает таблицу. Не используй `KWIN_WAYLAND_NO_PERMISSION_CHECKS=1`, wildcard authorization или capabilities вроде `CAP_SYS_ADMIN`.

## Rollback

Сначала Part 2, затем Part 1:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
python3 "$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/rollback_part2.py" --project "$PROJECT"
python3 "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/rollback_kwin_native_overlay.py" --project "$PROJECT"
```

Rollback восстанавливает файлы локального plugin/application. Он намеренно не удаляет `dependency_overrides` для `flutter_webrtc_local`; установленную `~/.local/opt/black-hydra/black_hydra` не затрагивает.
