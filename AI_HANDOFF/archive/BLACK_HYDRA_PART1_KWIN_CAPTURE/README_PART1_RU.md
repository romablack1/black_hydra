# BLACK HYDRA 1.2.4+39 — Часть 1 из 2: KWin LIVE capture

## Что находится в этой части

Это overlay для уже подготовленной локальной копии `flutter_webrtc 1.7.0` в:

`PROJECT_SOURCE/third_party/flutter_webrtc_local`

Он добавляет Linux HOST backend:

`KWin v6 Wayland protocol → PipeWire target.object (64-bit object serial) → mapped video buffers → BGRA/BGRx/RGBA/RGBx → I420 → RTCVideoSource::OnCapturedFrame() → существующий RTCVideoTrack/MediaStream/PeerConnection`.

В Dart не добавляется второй `getDisplayMedia()`. KWin и Portal не запускаются одновременно. Portal fallback допускается только до отправки `stream_output()`; после отправки запроса ошибка возвращается явно и второй picker автоматически не открывается.

## Важное: что уже подтверждено

Подтверждено из терминального вывода пользователя:

- `flutter_webrtc 1.7.0` разрешается из `third_party/flutter_webrtc_local`;
- исходная Linux Debug build до применения этого overlay завершилась `RC=0`;
- KWin protocol XML v6 был сгенерирован через `wayland-scanner` на машине пользователя.

В этой рабочей среде выполнено:

- 21 static contract check — PASS;
- patcher fixture test, повторное применение и rollback — PASS;
- converter test с Clang `-std=c++17 -Wall -Wextra -Werror -pedantic` — PASS;
- converter test с GCC — PASS;
- XML protocol parse — PASS.

**Ключевое ограничение:** сам C++ KWin/PipeWire backend ещё не собран в реальном Linux build BLACK HYDRA и не проверен в Plasma Wayland runtime. На текущей рабочей машине отсутствуют development pkg-config модули GTK3, Wayland client и PipeWire, поэтому утверждать успешную нативную сборку нельзя. Скрипт ниже проверит это на машине пользователя и не засчитает обычный Flutter build за успешную KWin сборку.

## Применение на машине пользователя

Текущая рабочая копия из последних команд пользователя:

`$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE`

Локальный plugin override уже подключён, повторять `flutter pub get` вручную не требуется. После распаковки overlay build-script выполнит его сам.

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PART1_KWIN_CAPTURE.zip"

unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/build_kwin_debug.sh" "$PROJECT"
```

Скрипт:

1. проверит Flutter, `wayland-scanner`, GTK3, `wayland-client`, `libpipewire-0.3`;
2. создаст `_kwin_native_backup_<timestamp>`;
3. применит patch к локальному plugin 1.7.0;
4. прогонит контрактные, patcher/rollback и frame converter tests;
5. выполнит `flutter pub get`, `flutter analyze`, `flutter test --concurrency=1` и Linux Debug build;
6. проверит объектные файлы `kwin_screencast_capture` и `kwin_frame_converter`.

Обычный `BUILD_OK` без этих объектных файлов не будет считаться успешной KWin сборкой.

Лог и краткий отчёт сохраняются в `~/Загрузки/BLACK_HYDRA_KWIN_NATIVE_BUILD_<timestamp>.*`.

## Откат

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
python3 "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/rollback_kwin_native_overlay.py" --project "$PROJECT"
```

Откат восстанавливает файлы локального плагина из последней `_kwin_native_backup_*`. Установленный бинарник в `~/.local/opt/black-hydra` не затрагивается. `dependency_overrides` и локальный plugin остаются.

## Ограничения этой части

- Выбирается первый `wl_output`; UI выбора нескольких мониторов ещё нет.
- CPU-mapped BGRA/BGRx/RGBA/RGBx. DMA-BUF с недоступным CPU mapping отвергается; GPU zero-copy не реализован.
- Нативный KWin путь предназначен для текущего HOST запроса `audio:false`; системный audio loopback остаётся на старом пути.
- После первого валидного кадра последующая runtime-ошибка останавливает native capture и пишет предупреждение в журнал, но UI recovery/JPEG resumption ещё требует интеграции и отдельного теста.
- Runtime Plasma 6.8.3, первый кадр с настоящего дисплея, Stop/Disconnect/Reconnect, multi-client concurrency и реальная мобильная сеть ещё не тестировались.
- RemoteDesktop v2, `ConnectToEIS`, libei, KDE `kde-authorized`, restore-token rotation и unattended input относятся ко второй части и здесь не реализованы.

## Исходники

`AI_HANDOFF/KWIN_NATIVE_OVERLAY/linux/kwin_screencast_capture.{h,cc}` — native Wayland/PipeWire capturer.

`AI_HANDOFF/KWIN_NATIVE_OVERLAY/linux/kwin_frame_converter.{h,cc}` — проверяемый CPU pixel converter.

`AI_HANDOFF/KWIN_NATIVE_OVERLAY/linux/protocols/zkde-screencast-unstable-v1.xml` — закреплённый KWin protocol XML v6.

`AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/` — apply, build и rollback.

`AI_HANDOFF/KWIN_NATIVE_OVERLAY/tests/` — contract, patcher/rollback и frame conversion tests.
