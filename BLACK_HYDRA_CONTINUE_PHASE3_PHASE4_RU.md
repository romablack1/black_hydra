# BLACK HYDRA 1.2.4+39 — продолжить и проверить всё одним запуском

## Подтверждённое состояние по логам CachyOS

- Phase 1 — RC=0: `invokeMethod<T, P>` generic fix, targeted analyze и три input tests.
- Phase 2 — RC=0: Linux Debug bundle, KWin native capture objects, Wayland protocol C object, protocol symbol resolved, plugin `.so` built.
- Phase 3 ранее не завершилась: patcher пытался переустановить Part 2 поверх уже изменённого `host_server.dart` и встретил conflict.

## Что исправлено в этом комплекте

Новый `AI_HANDOFF/scripts/run_phase_3.sh` больше **не применяет Part 2 повторно**. Он выполняет read-only preflight уже собранного Phase-2 проекта и отказывается продолжать, если EIS/RemoteDesktop integration или KWin protocol CMake target отсутствуют. После этого применяет:

- native KWin failure → WebRTC session cleanup → JPEG preview recovery;
- ожидание фактического `RTCVideoRenderer.onFirstFrameRendered`, прежде чем отключать JPEG;
- normalized absolute EIS pointer coordinates и fail-closed для ambiguous regions;
- KWin app-scoped desktop permission key и точный `Exec=` в installer.

Трёхсторонний host merge больше не запускается. Неизвестный/неполный Phase-2 state не перезаписывается.

## Одна команда: Phase 3, затем Phase 4

После распаковки архива в корень `PROJECT_SOURCE`:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
bash "$PROJECT/AI_HANDOFF/scripts/run_all_validation.sh" "$PROJECT"
```

Скрипт последовательно выполняет Phase 3 и Phase 4. Каждая фаза сохраняет свой лог и отчёт в `~/Загрузки`. При первой ошибке процесс останавливается; успешная Phase 1/2 не откатывается, установленная версия не заменяется.

## После успешных автоматических фаз

1. Установить Release bundle существующим installer с backup.
2. Проверить `~/.local/share/applications/com.blackhydra.black_hydra.desktop`: абсолютный `Exec=` и `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`.
3. Из активной KDE-сессии выполнить `bash "$PROJECT/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" grant`.
4. Запустить приложение из KDE menu, разблокировать PIN/AES vault и включить HOST.
5. Проверить live видео, клавиатуру/мышь/touch, reconnect и Realme 14T по `AI_HANDOFF/RUNTIME_CHECKLIST_RU.md`.

## Какая архитектура используется и почему

Для видео: прямой `KWin zkde_screencast_unstable_v1 v6 → PipeWire → I420 → существующий WebRTC video source`. Это не generic XDG ScreenCast picker path. KWin grant отдельный, app-scoped: desktop file указывает `X-KDE-Wayland-Interfaces` и точный executable в `Exec=`.

Для ввода: `XDG RemoteDesktop v2 → ConnectToEIS → libei`. KDE `kde-authorized` предварительно авторизует только `remote-desktop` для точного app ID. `persist_mode=2` и одноразовый `restore_token` с ротацией предназначены для восстановления без нового запроса при обычных reconnect. EIS session запускается на HOST отдельно от WebRTC/WSS socket, поэтому обычный сетевой disconnect не должен закрывать её, пока HOST продолжает работать.

Это лучше, чем `ydotool/uinput` (не требует root или глобального доступа к `/dev/uinput`), циклических `grim` screenshots и своего Portal shim. Но это не отключение защиты Wayland: оба разрешения узкие и независимые.

## Что не обещается и остаётся на физическую проверку

- Скомпилированный KWin backend ещё не доказал выдачу кадров в живой Plasma-сессии.
- Проверка KWin capture, PipeWire buffers/format/stride/FPS, renderer first-frame и реального ввода на Realme 14T обязательна.
- Lock screen, рестарт KWin/Portal, отзыв permission, смена мониторов и потеря токена могут потребовать локального восстановления.
- Полный multi-monitor mapping, DMA-BUF zero-copy и устранение системных KDE Portal QML ошибок не входят в этот hotfix.
- Автозапуск HOST после reboot и безопасное автоматическое разблокирование PIN vault не реализованы. До запуска HOST vault должен быть разблокирован.

Поэтому `RC=0` Phase 3/4 означает автоматическая сборка и тесты прошли; только runtime checklist подтверждает работу удалённого рабочего стола.
