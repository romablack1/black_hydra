# BLACK HYDRA 1.2.4+39 — фактический статус на 08.12.2026

## Подтверждено пользовательскими логами на CachyOS

### Phase 1 — Dart API: RC=0

- Исправлены четыре вызова `WebRTC.invokeMethod<T, P>` для локального `flutter_webrtc 1.7.0`.
- `flutter pub get` завершился успешно.
- Regression-тесты generic patcher прошли.
- `flutter analyze` для EIS service завершился с RC=0; два INFO lint остались нефатальными.
- Тест `test/kde_remote_desktop_input_test.dart`: 3/3 PASS.

### Phase 2 — нативная сборка KWin: RC=0

- Linux Debug bundle собран.
- `kwin_screencast_capture.cc` и `kwin_frame_converter.cc` скомпилированы.
- Wayland protocol `zkde-screencast-unstable-v1-protocol.c.o` скомпилирован как C translation unit.
- Символ `zkde_screencast_unstable_v1_interface` разрешён при линковке.
- `libflutter_webrtc_plugin.so` создана.
- Исправлены ошибки `libei.h`, SPA temporary objects, `void*`/`spa_pod*`, protocol C linkage и C++-only `-include cstdint`.
- Пользовательский лог: `BLACK_HYDRA_PHASE2_20261208_041358.log`, итог `PHASE2_KWIN_DEBUG_COMPILE_OK`, `RC=0`.

Это доказывает компиляцию и линковку, но не фактическую выдачу PipeWire кадров в работающей Plasma-сессии.

## Почему Phase 3 ранее остановилась и что изменено

Первый запуск остановился на несовпадении SHA256 `host_server.dart`; предыдущий merge-hotfix тоже обнаружил реальный конфликт. Нельзя было безопасно перезаписывать файл. Важнее другое: Phase 2 уже применила EIS/RemoteDesktop часть и CMake-изменения, поэтому повторный запуск полного Part 2 installer в Phase 3 мог повторно вмешаться в уже собранный плагин.

Новая Phase 3 делает иначе:

1. Запускает `verify_phase2_part2_ready.py` — read-only preflight проверяет наличие текущей RemoteDesktop/EIS реализации, vault, native MethodChannel, EIS CMake target и KWin protocol C target.
2. **Не запускает повторно `apply_part2.py`** и не пытается сливать/перезаписывать `host_server.dart` второй раз.
3. Применяет KWin capture-failure → JPEG recovery и first-rendered-frame gate.
4. Проверяет Phase-2 промежуточный EIS-код в изолированной копии, затем применяет normalized absolute input.
5. Регистрирует app-scoped KWin Screencast desktop key и обновляет Linux installer.
6. Запускает analyzer, targeted Dart tests, Linux Debug и Release builds.

Если Phase-2 preflight не находит полный набор исходников/объектов интеграции, он завершает фазу без изменений. Это специально, чтобы неизвестная или неполная копия не была испорчена.

## Проверки интеграционного patch sequence, выполненные в этой среде

На тестовой копии с известными промежуточными файлами Phase 2 (включая HostServer, уже содержащий EIS routes) выполнено:

- Phase-2 Part-2 readiness preflight — PASS, без записи файлов.
- KWin runtime recovery patcher — PASS, backup создан.
- Portable normalized-input patcher test — 7/7 PASS.
- Normalized-input patch — PASS, ожидаемые файлы обновлены.
- KWin desktop permission patcher — PASS/idempotent.
- Python source/patcher regression suite — PASS.
- `bash -n` всех phase scripts — PASS.
- `python3 -m py_compile` всех patchers/tests — PASS.

Это тестирование исходников и patcher на fixture, а не повторная сборка полной BLACK HYDRA в этой среде.

## Что осталось

- Phase 3 на пользовательском CachyOS ещё должна завершиться `RC=0`.
- Phase 4: полный `flutter analyze --no-fatal-infos`, полный `flutter test --concurrency=1`, проверка Debug/Release native objects.
- Живой KWin Screencast: проверить реальный PipeWire node/serial, buffers, format/stride, размеры, частоту кадров и отображение на телефоне.
- Проверить реальный первый кадр WebRTC; убедиться, что JPEG preview останавливается только после renderer `onFirstFrameRendered`.
- Проверить EIS: клавиатура, relative/absolute pointer, кнопки, scroll, touch gestures, release pressed state, reconnect.
- Проверить 10 циклов start/stop и FD/thread plateau.
- Проверить Realme 14T по Wi-Fi, мобильной сети и сети колледжа.
- Проверить блокировку экрана и восстановление после рестарта пользовательской сессии отдельно; это пока не обещается.

## Ограничения реализации на сегодня

- KWin backend использует KDE-specific unstable `zkde_screencast_unstable_v1` v6. Это не универсальный Wayland API.
- Захват/обработка кадра сейчас CPU path с конвертацией в I420; DMA-BUF zero-copy не реализован.
- KWin capture сейчас выбирает первый доступный `wl_output`; полноценный multi-monitor selection/mapping не закончен.
- EIS absolute pointer/touch намеренно отказывает при неоднозначных нескольких regions; он не угадывает монитор.
- Native EIS содержит touch input и HostServer gesture route (tap/swipe), но настоящие multi-touch/pinch жесты UI отдельно не подтверждены.
- `GeometryFilterModel is not a type` и `PipeWireDelegate.qml itemName of null` в установленном KDE Portal не исправлены. Прямой KWin screencast path не должен зависеть от ScreenCast chooser; это не является исправлением самого Portal.
- Установленная BLACK HYDRA не заменялась. Phase scripts работают с `PROJECT_SOURCE` и создают отдельные build bundles/logs.

## Корректная модель авторизации Wayland

Для этой архитектуры есть два независимых разрешения:

1. **Видео:** KWin app-scoped permission через `.desktop` key `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1` и точный абсолютный `Exec=`. Это прямой KWin Screencast → PipeWire путь, не XDG ScreenCast picker.
2. **Ввод:** XDG RemoteDesktop v2 + EIS/libei. Для KDE Plasma 6.3+ можно отдельно предварительно авторизовать `com.blackhydra.black_hydra` через таблицу `kde-authorized`, тип `remote-desktop`. `persist_mode=2` + сохранение и ротация одноразового `restore_token` предназначены для повторного восстановления.

Разрешение EIS не выдаёт KWin Screencast permission, и desktop key KWin не разрешает клавиатуру/мышь. Новая схема лучше предыдущих советов про `ydotool`/`uinput`/root: ввод остаётся session/app-scoped, не требует глобального доступа к `/dev/uinput`. Она также лучше периодического `grim` screenshot polling, поскольку KWin выдаёт непрерывный PipeWire stream.

Это не «отключение защиты Wayland» и не гарантия без диалогов при любых обстоятельствах. Монитор/конфигурация, отзыв разрешения, потеря/порча токена, Portal/KWin restart или смена app ID могут привести к новому запросу. Сессионный lock screen ещё нужно проверить.

См. `KWIN_EIS_OVERLAY/README_WAYLAND_AUTHORIZATION_RU.md` и `RUNTIME_CHECKLIST_RU.md`.
