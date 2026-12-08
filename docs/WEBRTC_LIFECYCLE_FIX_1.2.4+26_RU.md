# BLACK HYDRA 1.2.4+26 — исправление жизненного цикла WebRTC

## Что исправлено

1. Все операции `HydraWebRtcSession`, которые создают/меняют PeerConnection или renderer, теперь выполняются последовательно через одну очередь.
2. `reset()` остаётся повторно используемым; повторные и параллельные `reset()` безопасно выполняются по очереди.
3. `close()` стал идемпотентным: повторный вызов ожидает одну и ту же операцию закрытия, а новые операции после него отклоняются.
4. Ожидание ICE прерывается при `reset()`/`close()`, а не удерживает очередь до 20-секундного тайм-аута.
5. Устаревшие callback-и PeerConnection игнорируются после замены/закрытия peer.
6. Захваченные экран/микрофон освобождаются, если запрос разрешения завершился уже после запроса закрытия.
7. UI проверяет `rendererReady` до чтения `remoteRenderer.srcObject`.
8. Добавлен отдельный contract test повторного/параллельного `reset()` и `close()`.

## Важно

Этот патч исправляет гонки жизненного цикла renderer/PeerConnection. Он сам по себе не добавляет TURN relay и не гарантирует прохождение UDP/WebRTC через сети с симметричным NAT или блокировкой UDP. Для таких сетей отдельно нужен доступный и настроенный TURN либо разрешённый VPN/overlay.

## Проверка на CachyOS

Из корня проекта:

```bash
dart format lib/services/remote_webrtc_session.dart lib/screens/remote_tools_screen.dart test/extended/remote_webrtc_session_lifecycle_test.dart
flutter analyze lib/services/remote_webrtc_session.dart lib/screens/remote_tools_screen.dart test/extended/remote_webrtc_session_lifecycle_test.dart
flutter test --no-pub --concurrency=1 test/extended/remote_webrtc_session_lifecycle_test.dart
flutter test --no-pub --concurrency=1 test/extended/remote_tools_screen_full_contract_test.dart
flutter test --no-pub --concurrency=1 test/extended/remote_tools_screen_client_contract_test.dart
```

После успешных целевых проверок запустить полный `bash scripts/run-linux-android-release-bg.sh`, затем проверить статус через `bash scripts/status-release-job.sh`.

Не удалять `build/`, `.dart_tool/`, отчёты или резервные копии до завершения проверок и сохранения новой release-сборки.
