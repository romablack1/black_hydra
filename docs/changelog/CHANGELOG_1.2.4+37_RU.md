# BLACK HYDRA 1.2.4+37 — аварийный патч стабильного подключения

## Изменения

- Добавлены Android permissions `ACCESS_NETWORK_STATE` и `CHANGE_NETWORK_STATE`, которые требует README `flutter_webrtc 1.7.0`.
- Отключён автоматический запуск WebRTC сразу после подключения CLIENT. Сначала используется существующий JPEG preview через уже авторизованный WebSocket/HTTPS-канал. Это позволяет отдельно проверить сетевое подключение и команды управления, не поднимая нативный WebRTC и новый KDE ScreenCast flow автоматически.
- Ручной запуск LIVE сохранён кнопкой `ЗАПУСТИТЬ LIVE`.
- Добавлен контрактный тест наличия разрешений в Android Manifest и platform template.

## Важные ограничения

- JPEG preview на текущем HOST обновляется примерно раз в секунду и не заменяет полноценное WebRTC-видео.
- Это аварийный рабочий режим, а не доказанное окончательное устранение `SIGABRT` в WebRTC.
- KDE Portal Pre-Authorization, persistent `restore_token` и EIS в +37 не реализованы.
- Для доступа извне по текущей схеме нужен рабочий HTTPS/WSS endpoint через Caddy на TCP/443 с reverse proxy на `127.0.0.1:9090`, а также включённый HOST и разрешённый захват экрана. WebRTC/STUN без TURN может не пройти NAT/UDP-фильтры; JPEG fallback использует WSS и потому не зависит от UDP медиаканала.

## Проверка

В текущей среде архивирования Flutter/Android SDK и физический телефон недоступны. Перед использованием выполните `flutter analyze`, указанный контрактный тест, `flutter build apk --release` и проверку на Realme 14T. Не считать Android crash окончательно исправленным до реального теста.
