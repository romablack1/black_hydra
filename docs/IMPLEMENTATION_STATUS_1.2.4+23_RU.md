# BLACK HYDRA 1.2.4+23 — статус работ

Дата подготовки: 4 декабря 2026 г. Основа: staging `ROUND2_STAGE1` после `1.2.4+22`; изменения `1.2.4+23` ещё должны пройти локальные Flutter checks на CachyOS.

## Что сделано в коде

### Этап 0 — сохранение базы

Исходный `BLACK_HYDRA_ROUND2_BUILD` не изменялся. Передача изменений выполняется отдельными version/hash-guarded patch пакетами в `BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1`. До этой версии пользователь создал и проверил полный tar.gz backup исходного проекта.

### Этап 1 — Sunshine / Moonlight / scrcpy

В staging сохранены +21 интеграции: Sunshine обнаружение и диагностика Linux, базовая проверка службы/конфигурации/VA-API, Moonlight CLI pair/list/stream, ADB `devices -l`, serial, Wireless Debugging и управляемый scrcpy процесс с логом/остановкой/перезапуском и optional audio forwarding. Эти вызовы покрываются контрактными тестами; физическое pairing/streaming ещё не принято.

### Этап 2 — интерфейс и ввод

В `1.2.4+22` уже вошли компактный landscape remote-control layout, Trackpad по умолчанию, Direct, pinch zoom/pan, inverse coordinate mapping, HTTP error display/retry, SafeArea и `onHttpError` в SessionScreen. В `1.2.4+23` дополнительно уменьшается компактный бренд в AppBar для узкого экрана; тесты навигации и RemoteTools переводятся на корректную portrait тестовую геометрию, а landscape проверяется отдельным тестом.

Навигация не превращает каждый экран в отдельную нижнюю вкладку: Главная/Подключения/Инструменты/Пульт — основные вкладки; HOST выбирается ролью; RDP открывается из профиля; scrcpy и Moonlight находятся в Инструментах. В исходниках есть соответствующие переходы.

### Этап 3 — Guacamole

В `server/guacamole/` есть Docker Compose Guacamole Web 1.6.0, guacd и PostgreSQL. Web публикуется только на `127.0.0.1:8080`; guacd/PostgreSQL не публикуются на host. Добавлен read-only `scripts/health.sh` для проверки контейнеров, readiness PostgreSQL и HTTP ответа, а также `scripts/krdp-status.sh` для диагностики установленного пакета, user service и локального TCP/3389 без изменения системы. В Guacamole README добавлен отдельный шаг подготовки KRDP на CachyOS KDE. Caddy пример добавляет только `/guacamole/` route с fallback на существующий Hydra upstream `127.0.0.1:9090`; реальный Caddyfile не меняется.

Остаётся: запустить Docker на пользовательском узле, включить KRDP/Windows RDP, подтвердить авторизацию и реальную desktop session. `health.sh` не подтверждает RDP.

### Этап 4 — real-time prototype

PCM прототип двунаправленного аудио из +19/+20 сохранён: Linux PipeWire capture/playback, Android AudioTrack/AudioRecord, разрешение микрофона отдельно, ограниченные очереди. Это PCM, не Opus.

В `1.2.4+23` добавлена зависимость `flutter_webrtc ^1.7.0` и отдельная WebRTC лаборатория: HOST выбирает экран через display picker и создаёт SDP offer; CLIENT вставляет offer, запрашивает микрофон и возвращает SDP answer; HOST применяет answer. Сбор ICE кандидатов встроен в SDP. Это ручной LAN spike, он не меняет основной пульт и не предоставляет автоматический signaling. System-audio track HOST→CLIENT пока остаётся на PCM/WSS fallback.

Не заявляется как завершённое: H.264/Opus фактическое согласование, 30/60 FPS, latency, A/V sync, adaptive bitrate, recovery, Android/Linux E2E. Требуется измерение на устройствах.

### Этап 5 — сетевые маршруты

Добавлен экран диагностики DNS/TCP/TLS/HTTPS/WS/WSS. Он проверяет только указанный endpoint и token, показывает точный этап и elapsed time, не меняет DNS/firewall/router и не классифицирует причину отказа. Для сетей с NAT/ограничениями допускаются только пользовательский VPN/overlay, одобренный TURN/relay или другая разрешённая сеть.

Не заявляется завершённым: автоматический переключатель WebRTC↔WSS для основной сессии, managed TURN deployment и реальный тест через мобильную сеть. WebRTC spike пока отдельный экран.

### Этап 6 — ИИ и поиск

**Исключён по запросу пользователя.** Нет переноса Ollama, SearXNG UI, AI gateway, search categories или дополнительных поисковых модулей. Существующий локальный SearXNG на `8088` не меняется.

### Этап 7 — регрессия и приёмка

В `scripts/verify-next-stage.sh` добавлены: rollback перед форматированием active `lib/` и `test/`, форматирование, полный serial test suite, отдельный analyzer `lib/` и `test/` без архивных `audit_reports/**` и `reports/**`, bash syntax Guacamole scripts, Compose config, Android APK Release и Linux Release. Analyzer infos остаются видимыми в логах; errors/warnings — FAIL.

Исторически до +22 пользователь подтвердил 338 passing tests и Android/Linux builds. Для +22 пользователь сообщал 340 тестов с шестью падениями, при этом Android APK 57.1 MB и Linux Release собирались. В +23 исправлены причины шести падений: бинарный протоколный тест соответствует opt-in mic channel, узкий AppBar бренд, portrait test viewport/scroll, корректный mock абсолютного Moonlight path, импорт microphone playback. **Новые проверки +23 ещё не выполнялись в настоящем Flutter SDK**: в подготовительной среде Flutter/Dart SDK отсутствует.

## Сетевые порты — не менять

- Caddy: 443.
- BLACK HYDRA HOST: 9090.
- SearXNG: 8088.
- Guacamole Web: 127.0.0.1:8080.
- guacd 4822 / PostgreSQL 5432 / RDP 3389 / Sunshine admin — не публиковать напрямую.

## Чёткая граница готовности

Статический код, зависимости, тесты, конфигурации и сборки можно подготовить здесь и проверить на CachyOS. Реальная работа удалённых устройств/сетевых сервисов считается принятой только после запуска на пользовательских устройствах. Поэтому WebRTC/Guacamole/Sunshine/scrcpy hardware E2E остаётся в списке приёмки, а не помечается как пройденный тест.
