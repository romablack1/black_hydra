# BLACK HYDRA 1.2.4+39 — комплект PART 1 + PART 2

Комплект патчей для **существующей** рабочей копии `PROJECT_SOURCE` с локальным `flutter_webrtc 1.7.0` по пути `third_party/flutter_webrtc_local`.

## Состав

- `AI_HANDOFF/KWIN_NATIVE_OVERLAY` — KWin v6 Screencast → PipeWire → I420 → тот же libwebrtc `RTCVideoSource`/`RTCVideoTrack`.
- `AI_HANDOFF/KWIN_EIS_OVERLAY` — отдельная XDG RemoteDesktop v2 session → `ConnectToEIS()` → libei sender; token rotation внутри PIN/AES-256-GCM vault.
- patchers apply/rollback, static/fixture tests, frame-converter test, combined Linux Debug/Release build script.

## Что именно реализовано в исходниках

### Part 1

KWin protocol v6 client использует событие `serial` (uint64), не использует deprecated `created(node)` как PipeWire target. PipeWire подключается через `PW_KEY_TARGET_OBJECT`; buffers проверяются по SPA raw video format, size, stride и границам plane. BGRA/BGRx/RGBA/RGBx конвертируются в I420 и подаются в `RTCVideoSource::OnCapturedFrame()`. Новый WebRTC stream содержит одну video track; это не JPEG-передатчик и не тестовая заглушка.

Fallback к generic `getDisplayMedia()` разрешён только до отправки `stream_output`. Ошибка после старта KWin request возвращается как capture failure; второй picker автоматически не открывается.

### Part 2

Для KDE Wayland создаётся отдельная RemoteDesktop v2 session: `CreateSession → SelectDevices → Start → ConnectToEIS`. Restore token одноразовый: новый валидный token сохраняется атомарно в существующем AES-256-GCM vault; старый не заменяется пустым/некорректным значением. EIS keyboard/text/pointer/buttons/scroll/touch отправляются только если соответствующая capability присутствует. После подключения EIS Portal `Notify*` не используется.

## Применение

Распаковать ZIP **в корень `PROJECT_SOURCE`**. Для рабочей копии, созданной ранее этим заданием, команда выглядит так:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
unzip -o "$HOME/Загрузки/BLACK_HYDRA_PART2_REMOTE_INPUT.zip" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/scripts/build_both_parts.sh" "$PROJECT"
```

Скрипт сначала проверяет dev pkg-config dependencies, затем применяет Part 1 и Part 2 patchers, запускает fixture/static tests, `flutter pub get`, targeted Dart tests, `flutter analyze`, полный `flutter test`, Linux Debug и Release. Успех native сборки подтверждается дополнительной проверкой object-файлов `kwin_screencast_capture`, `kwin_frame_converter` и `kde_remote_desktop_eis` в обоих build trees. Обычная успешная Flutter сборка без этих объектов не засчитывается.

Скрипт не копирует новый бинарник в `~/.local/opt/black-hydra` и не устанавливает приложение. Логи и отчёт создаются в `~/Загрузки/`.

## Rollback

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
bash "$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/scripts/rollback_both_parts.sh" "$PROJECT"
```

Rollback восстанавливает приложение и локальный `flutter_webrtc` из timestamped backups. Он не меняет установленный бинарник и не удаляет `dependency_overrides`.

## Тестовый статус этого пакета

Пройдены в среде подготовки:

- `test_kwin_overlay_contract.py` — 23 source-contract checks;
- `test_overlay_patcher.py` — fixture apply/rollback;
- `test_part2_patcher.py` — Part 2 fixture apply/rollback;
- `test_part2_native_contract.py` — EIS/Portal/storage/input source-contract checks;
- frame converter: `clang++ -std=c++17 -Wall -Wextra -Werror -pedantic`, BGRA/RGBA, padded stride, odd dimensions;
- `py_compile` для patchers/tests и `bash -n` для build/rollback scripts.

Результат: все перечисленные проверки PASS. Отдельный отчёт: `AI_HANDOFF/KWIN_EIS_OVERLAY/docs/PART2_TEST_REPORT_RU.md`.

**Не подтверждено:** полная сборка нового KWin/EIS C++ backend, `flutter analyze/test` после overlay, Linux Debug/Release после overlay, запуск в живой Plasma 6.8.3 Wayland сессии, реальное video delivery на Realme 14T. В среде подготовки отсутствуют Flutter/Dart и GTK/GIO/Wayland/PipeWire/libei development packages. У пользователя до overlay уже проходил baseline Debug build `RC=0`; это не является доказательством сборки новых native translation units.

## Известные ограничения

- KWin capture сейчас использует первый обнаруженный `wl_output`; выбора конкретного монитора нет.
- CPU-mapped PipeWire buffers BGRA/BGRx/RGBA/RGBx поддерживаются; DMA-BUF zero-copy не реализован.
- EIS touch выбирает первую touch region устройства; multi-monitor touch region mapping не завершён.
- На не-KDE desktop generic ScreenCast fallback и RemoteDesktop/EIS не объединены в одну общую Portal session handle. Этот вариант не следует считать завершённым.
- Persistent permission зависит от конкретного KDE Portal/backend и app ID. Первая выдача доступа может потребовать пользовательского подтверждения. Код не обходит системную безопасность.
- Ошибка KWin capture после первого кадра останавливает backend и логируется; автоматический JPEG recovery/UI state event требует отдельного runtime этапа.
- Android/Realme, Windows, macOS и iOS не проверялись на устройствах.
