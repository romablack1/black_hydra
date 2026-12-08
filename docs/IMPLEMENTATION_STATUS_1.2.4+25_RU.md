# BLACK HYDRA 1.2.4+25 — Linux Clang 23 build fix

## Причина ошибки +24

Сборка Linux завершалась на диагностике из `flutter_webrtc 1.7.0`:

```text
flutter_webrtc/common/cpp/src/flutter_common.cc:13:14:
error: variable 'g_host_messenger' set but not used
[-Werror,-Wunused-but-set-global]
```

`g_host_messenger` присваивается в общем C++ исходнике, но его чтение относится к Windows-коду. Clang 23 добавляет `-Wunused-but-set-global`, а `-Werror` превращает это предупреждение в ошибку сборки.

## Исправление

После подключения сгенерированного списка плагинов в `linux/CMakeLists.txt` устанавливается `-Wno-error=unused-but-set-global` только для цели `flutter_webrtc_plugin` и только при Clang версии 23.0 или новее.

- `-Werror` не отключается глобально.
- Другие диагностические сообщения остаются ошибками при `-Werror`.
- Цели BLACK HYDRA и остальные плагины не меняются.
- Dart-код, Android, сетевые протоколы и `pubspec.lock` не меняются.
- Исходники Pub cache не редактируются.

## Ранее подтверждённые результаты +24

По отчёту пользователя: `flutter test --no-pub --concurrency=1` — PASS (356 тестов); Android Release APK — PASS (93.1 MB); анализатор — 0 errors и 0 warnings, но 207 infos в `lib/` и 30 infos в `test/`; Linux Release блокировался на указанной ошибке. Проверки Compose были конфигурационными, без запуска сервисов.

## Проверка после применения

```bash
flutter build linux --release --no-pub
```

Затем повторить `bash scripts/verify-next-stage.sh`. Исправление считается подтверждённым только после реальной успешной Linux-сборки и повторного полного отчёта. Сборка не заменяет E2E-приёмку WebRTC, видео, двустороннего аудио, Sunshine/Moonlight, scrcpy или Guacamole.


## Ремонтный слой WebRTC для обычного пульта (подготовлен после +25)

- Обычный Remote Tools клиент инициирует WebRTC negotiation через уже аутентифицированный WSS.
- HOST создаёт SDP offer и отправляет его конкретному WebSocket-клиенту; CLIENT без запроса микрофона отвечает SDP answer.
- Обычный экран пульта отображает RTCVideoView как основной видеоканал; JPEG остаётся резервным предпросмотром.
- Пока поддержан один активный WebRTC-видеоклиент на HOST. Для ICE используется STUN discovery; TURN не развёрнут. Через NAT/фильтрующую сеть соединение может не установиться, даже если WSS/HTTPS работает.
- Системный звук остаётся отдельным PipeWire PCM/WebSocket-каналом: расширено ограниченное окно кадров и Android AudioTrack buffer, но Opus, настоящий jitter buffer, packet-loss recovery и A/V sync пока не заявляются.
- Direct absolute input на Wayland теперь fail-safe: вместо движения к левому верхнему углу HOST отклоняет команду и объясняет, что нужен XDG RemoteDesktop/libei backend. Это устраняет ошибочный клик, но не включает точный Direct touch; используй Trackpad до реализации portal backend.
- Патч не проходил Dart/Flutter сборку в среде подготовки (Flutter SDK здесь отсутствует). Обязательны format/analyze/tests/build на CachyOS и тест на физическом Android.
