# BLACK HYDRA 1.2.4+39 — V10: ленивое создание Flutter EventChannel

## Причина Phase-3 остановки

`HydraWebRtcSession` получал `FlutterWebRTCEventChannel.instance.handleEvents.stream` прямо в конструкторе. Создание EventChannel вызывает `receiveBroadcastStream()` и требует уже инициализированный `ServicesBinding`. Lifecycle unit test создаёт WebRTC session без `WidgetsFlutterBinding`, поэтому падает ещё до проверки reset/close.

## Исправление

- Конструктор теперь сохраняет только необязательный внедрённый `Stream` и не обращается к Flutter platform channel.
- `FlutterWebRTCEventChannel.instance` разрешается только внутри `_startHostCapture`, когда действительно начинается захват экрана.
- Поддержка dependency injection для unit tests остаётся.
- Отмена подписки и очистка pending failure events при ошибке старта/reset/close сохраняются.
- Patcher создаёт резервную копию, работает идемпотентно и отказывает при неизвестной структуре файла.

## Запуск

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE3_LAZY_EVENT_CHANNEL_V10.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE3_LAZY_EVENT_CHANNEL_V10.zip"
unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v10.sh" "$PROJECT"
```

Скрипт сначала запускает V10 regression tests, применяет точечный patch с backup, отдельно запускает `remote_webrtc_session_lifecycle_test.dart`, и только после его успеха повторяет полный V8 validation flow. Установленный бинарник не заменяется.
