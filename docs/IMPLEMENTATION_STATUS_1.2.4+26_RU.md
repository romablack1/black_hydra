# BLACK HYDRA 1.2.4+26 — подготовительный ремонтный слой

## Что изменено относительно 1.2.4+25

- Обычный экран Remote Tools автоматически запрашивает WebRTC-видеопоток после успешного соединения.
- HOST формирует SDP offer только после согласия на захват экрана и отправляет его только текущему авторизованному WSS-клиенту. CLIENT отправляет SDP answer через тот же WSS.
- `RTCVideoView` становится главным экраном живого видео при получении remote track. JPEG preview оставлен как резервный вариант; при ICE failed HOST закрывает сессию и возобновляет fallback.
- Для ICE пока настроен только публичный STUN. TURN не настроен: NAT/UDP фильтрация может заблокировать медиапоток вне LAN, даже когда HTTPS/WSS работает.
- WebRTC-видео реализовано как отдельная дорожка; системный звук ПК продолжает идти по PipeWire `*.monitor` в PCM/WebSocket. Телефонный микрофон не запрашивается для обычного video session.
- Окно audio ACK увеличено 16 → 32 кадра; очередь Android 32 → 64 кадра; AudioTrack buffer минимум ~500 мс. Это компромисс против короткого jitter, не Opus/jitter-buffer и не гарантия от обрывов.
- На KDE Wayland абсолютное движение курсора теперь отказывается выполнять ввод и не посылает клик после неудачного перемещения; это fail-safe, не готовая Direct touch поддержка. Trackpad остаётся рабочим запасным способом.
- На X11 для absolute pointer применяется `xdotool` вместо `ydotool --absolute`.

## Не выдавать за готовое

- WebRTC не проверен на физическом Android и реальной внешней сети. Только STUN; TURN relay и fallback через relay не развёрнуты.
- Выбранный WebRTC видеокодек, аппаратное ускорение, фактические FPS/latency и поведение PipeWire portal должны быть измерены. H.264 не гарантируется этим патчем.
- Видеосессия ограничена одним клиентом на HOST.
- Системный звук остаётся несжатым PCM; полноценный Opus + jitter buffer + timestamp/loss recovery + A/V sync — следующий этап.
- Direct touch на Wayland не реализован; требуется нативный XDG RemoteDesktop/libei backend.
- Guacamole backend нужно установить/запустить, вручную настроить KRDP и добавить отдельный Caddy route. Само приложение не может создать работающий RDP сервер только открытием экрана.
- Sunshine должен быть запущен на домашнем HOST, Moonlight установлен на CLIENT, WAN требует портов Sunshine или разрешённого VPN. Caddy 443 обслуживает Hydra/WSS, но не заменяет игровой медиатранспорт.

## Проверки

В среде подготовки отсутствует Flutter/Dart SDK; после изменения исходников `dart format`, `flutter analyze`, `flutter test` и сборки не выполнялись. Перед установкой на телефон выполнить в staging:

```bash
cd "$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1" || exit 1
dart format lib/services/host_server.dart lib/services/host_system_audio_capture.dart lib/services/remote_webrtc_session.dart lib/screens/host_screen.dart lib/screens/remote_tools_screen.dart test/extended/remote_tools_screen_client_contract_test.dart
flutter pub get
flutter analyze
flutter test --no-pub --concurrency=1
flutter build linux --release
flutter build apk --release
```

Затем пройти ручную приёмку по `docs/REMOTE_STREAMING_SETUP_RU.md`. Не публиковать как production-ready, пока не проверены реальные видеокадры, аудио и внешнее соединение.
