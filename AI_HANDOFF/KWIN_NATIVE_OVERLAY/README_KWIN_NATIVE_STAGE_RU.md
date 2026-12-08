# BLACK HYDRA — нативный KWin v6 / PipeWire backend

Это первый реальный вертикальный срез native LIVE capture для `flutter_webrtc 1.7.0`. Он заменяет только Linux HOST screen-capture путь на KDE Plasma Wayland; Android, Windows, macOS, web и существующий Portal путь для других DE не переписываются.

## Что реализовано в этом срезе

1. `FlutterScreenCapture::GetDisplayMedia()` в локальном `flutter_webrtc 1.7.0` выбирает нативный backend только в KDE/Plasma Wayland при `audio:false`.
2. Wayland client находит `zkde_screencast_unstable_v1` и первый `wl_output`, требует версию KWin protocol v6, создаёт `stream_output()` и обрабатывает `serial`, `failed`, `closed`.
3. Из `object_serial_hi`/`object_serial_low` строится `uint64_t`. PipeWire подключается через `PW_KEY_TARGET_OBJECT` и `PW_ID_ANY`, не используя устаревший/reusable node ID из `created(node)`.
4. Формат PipeWire согласуется как BGRA/BGRx/RGBA/RGBx. Перед чтением проверяются формат, dimensions, stride, chunk offset/size и пределы памяти. Настоящие BGRA/RGBA пиксели CPU-конвертируются в I420.
5. Кадр создаётся через `libwebrtc::RTCVideoFrame::Create()` и подаётся в уже созданный `RTCVideoSource::OnCapturedFrame()`. Он идёт в тот же `RTCVideoTrack`, `MediaStream` и существующий PeerConnection; отдельный WebRTC sender/протокол не добавляется.
6. `getDisplayMedia()` ждёт первый валидный реальный PipeWire frame. Пустые/fake frames не создаются.
7. Есть reservation от повторного старта; Stop track/stream и уничтожение плагина останавливают KWin/PipeWire backend. Для неподдерживаемой среды до `stream_output()` возможен один generic Portal fallback. После начала KWin-запроса ошибка возвращается явно — второй picker автоматически не открывается.
8. CMake включает KWin backend только при наличии `wayland-scanner`, `wayland-client` и `libpipewire-0.3`; иначе сохраняет штатный Portal build. Сгенерированный Wayland client header включён в `target_sources`, чтобы Ninja/Make видели зависимость от custom command.
9. SPA POD параметры используют именованные C++ объекты `spa_rectangle`/`spa_fraction`, а не C compound literals.
10. Runtime failure после первого кадра публикуется через `FlutterWebRTC.Event` на Flutter task runner. `HydraWebRtcSession` сопоставляет событие с активным track id; HOST закрывает сессию и снова запускает JPEG preview. Событие не вызывает `Stop()` из PipeWire process callback — остановка выполняется уже через обычный Dart session lifecycle.

## Ограничения, которые нельзя считать решёнными

- Поддерживается первый `wl_output`, без UI выбора нескольких мониторов.
- CPU mapping и BGRA/BGRx/RGBA/RGBx. DMA-BUF, который PipeWire не смог отобразить в `plane->data`, отвергается с явной ошибкой. GPU zero-copy не реализован.
- Этот backend пока обслуживает `audio:false`, как текущий BLACK HYDRA HOST LIVE. Системное audio loopback оставлено на существующем пути.
- Native KWin runtime ещё нужно проверить в реальной Plasma Wayland сессии Plasma 6.8.3. Сборка исходного baseline до overlay не является проверкой этого C++ кода.
- RemoteDesktop v2 / ConnectToEIS / libei, KDE `kde-authorized`, restore token rotation и unattended input в этом пакете не реализованы. Они отдельны от разрешения screen capture.
- Автоматический переход на JPEG preview после runtime сбоя реализован в исходниках и покрыт fixture/source tests, но пока не проверен на живом KWin/PipeWire runtime; первый кадр при успешном старте ждётся до возврата `getDisplayMedia()`.

## Установка overlay в рабочую копию

Пакет распаковывается внутрь корня `PROJECT_SOURCE`, сохраняя `AI_HANDOFF/KWIN_NATIVE_OVERLAY`:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
unzip -o "$HOME/Загрузки/BLACK_HYDRA_KWIN_NATIVE_OVERLAY.zip" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/build_kwin_debug.sh" "$PROJECT"
```

Скрипт:

- проверяет local path override и точную версию `flutter_webrtc 1.7.0`;
- проверяет development pkg-config модули GTK3, Wayland client и PipeWire;
- применяет patcher, создавая `_kwin_native_backup_<timestamp>`; если KWin overlay уже был применён более ранним пакетом, дополнительно проверяет и безопасно чинит только `StopScreenCaptureForTrack` (отдельный `_kwin_native_lifecycle_repair_<timestamp>` backup);
- выполняет contract tests, patcher/rollback fixture test и C++ frame-converter tests;
- выполняет `flutter pub get`, `flutter analyze`, `flutter test --concurrency=1` и Linux Debug build;
- проверяет, что объектные файлы `kwin_screencast_capture` и `kwin_frame_converter` действительно скомпилированы. Просто успешная сборка без этих объектов не считается native build success.
- сохраняет полный лог и короткий отчёт в `~/Загрузки/BLACK_HYDRA_KWIN_NATIVE_BUILD_<timestamp>.*`.

Скрипт не устанавливает приложение и не изменяет `~/.local/opt/black-hydra`.

## Rollback

Patcher сохраняет оригинальные файлы локального `flutter_webrtc` до изменений. Восстановление последней копии:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
python3 "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/rollback_kwin_native_overlay.py" --project "$PROJECT"
```

Локальный `dependency_overrides` на `third_party/flutter_webrtc_local` намеренно остаётся: rollback удаляет native KWin изменения, но не удаляет сам локальный плагин. Установленный бинарник не затрагивается.

## Технические файлы

- `linux/kwin_screencast_capture.{h,cc}` — Wayland KWin stream, PipeWire stream, lifecycle и feed в libwebrtc.
- `linux/kwin_frame_converter.{h,cc}` — bounded BGRA/RGBA → I420 converter.
- `linux/protocols/zkde-screencast-unstable-v1.xml` — protocol XML v6, необходимый для воспроизводимой генерации bindings.
- `scripts/apply_kwin_native_overlay.py` — версия-ограниченный patcher с резервными копиями, идемпотентной проверкой, repair path для старого overlay и передачей runtime failure в Dart.
- `scripts/apply_kwin_runtime_recovery.py` — отдельный patcher Dart session/HostServer, с резервной копией и rollback при ошибке частичного применения.
- `scripts/build_kwin_debug.sh` — тесты, локальная сборка и проверка наличия native object files.
- `scripts/rollback_kwin_native_overlay.py` — возврат оригинальных исходников.
- `tests/` — converter tests, source-contract checks, patcher/rollback fixtures и runtime-recovery patcher fixture.
