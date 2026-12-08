# BLACK HYDRA 1.2.4+22 — статус объединения этапов

Дата подготовки: 2026-12-04  
База: пользовательский `ROUND2_STAGE1` source snapshot (`ee3aac8578d88eded5de8517c5374f72e2be8073`), 87 изменений в Git status до этого пакета.

Этот документ разделяет наличие кода, автоматические проверки и физическую приёмку. Сам факт наличия исходника или contract test не означает, что сервис уже запущен или устройство прошло E2E.

## Stage 1 — Sunshine / Moonlight / scrcpy

**Код интеграции присутствует.** `GameScreen` и `MirrorScreen` используют `ConnectionService` для обнаружения и запуска поддерживаемых приложений/процессов; есть состояния, диагностика, pairing/discovery и Stop/Restart там, где это поддерживается платформой.

Ограничения сохраняются: BLACK HYDRA не содержит собственного GameStream/Moonlight streaming engine; Sunshine UI не является видеопотоком; на Android параметры качества Moonlight могут оставаться подсказками для штатного клиента. Успешный запуск Sunshine/Moonlight/scrcpy на конкретном устройстве в этом пакете не заявляется.

## Stage 2 — экраны и удалённое управление

В исходники включено:
- четыре клиентские вкладки и существующий отдельный режим HOST сохранены;
- RDP/Guacamole открывается из карточки подключения; scrcpy и Sunshine/Moonlight — из раздела «Инструменты»;
- в клиентском режиме удалённого пульта в landscape скрываются верхняя панель/переключатель роли и нижняя навигация, чтобы освободить площадь;
- Trackpad остаётся быстрым режимом по умолчанию, Direct — отдельный режим; Direct поддерживает zoom/pan через `InteractiveViewer` и обратное преобразование координат;
- двухпальцевый scroll отправляется только в Trackpad; в Direct тот же жест оставлен `InteractiveViewer` для pinch-zoom/pan;
- убраны зелёные декоративные метки режима поверх удалённого экрана;
- `SessionScreen` использует `SafeArea`, `NavigationDelegate.onHttpError`, отображает HTTP-ошибки (включая 403) и кнопку повтора.

Экранные маршруты встроены в приложение, но не все являются отдельными нижними вкладками. Реальное визуальное отображение и работа сенсорных жестов требуют запуска на Android/desktop.

## Stage 3 — Guacamole / RDP

Добавлен отдельный `server/guacamole` bundle:
- Apache Guacamole Web 1.6.0, `guacd` 1.6.0, PostgreSQL 16;
- web backend публикуется только на `127.0.0.1:8080`;
- `guacd` и PostgreSQL не публикуются на host ports;
- скрипты установки, проверки состояния, логов, остановки и резервного копирования;
- секрет `.env` создаётся с правами `600`, шаблонный пароль отвергается; SQL и backup-файлы исключены из Git;
- Caddy route example `/guacamole/` направляет только Guacamole на 8080, а fallback сохраняет BLACK HYDRA HOST на 9090.

**Не выполнено автоматически:** Docker deployment, создание пользователя/пароля Guacamole, включение и настройка KRDP, изменение существующего `/etc/caddy/Caddyfile`, reload Caddy, создание RDP connection profile и E2E. Рабочую конфигурацию Caddy установщик не меняет.

Важно для данной машины: `8088` оставлен SearXNG; `9090` оставлен BLACK HYDRA HOST; внешний HTTPS остаётся на Caddy `443`. Новый Guacamole backend использует loopback `8080`.

## Stage 4 — видео и аудио

Сохранён существующий JPEG-совместимый видеоканал.

Включён экспериментальный **PCM-аудио прототип**:
- Linux HOST → Android CLIENT: системный звук через PipeWire monitor, 48 kHz, stereo, signed 16-bit PCM, 20 ms кадры;
- Android CLIENT → Linux HOST: микрофон через `AudioRecord`, 48 kHz, mono, signed 16-bit PCM, 20 ms кадры; HOST воспроизводит через PipeWire `pw-play`;
- оба направления требуют явного разрешения на HOST, по умолчанию запрещены; Android runtime permission запрашивается только после разрешения HOST;
- бинарные WebSocket кадры ограничены по размеру и имеют ограниченные окна неподтверждённых/очередных кадров; существующий JSON control protocol и JPEG кадры сохранены.

**Это не WebRTC и не Opus.** Здесь пока нет H.264 WebRTC video track, Opus audio tracks, jitter buffer, A/V sync, ICE negotiation или замеров FPS/latency. Также пока нет Windows WASAPI/audio uplink. PCM по обычному HTTP не шифруется: для внешнего доступа используй только HTTPS/WSS или согласованный защищённый VPN/overlay.

## Stage 5 — сетевые маршруты

Добавлена документация диагностики DNS → TCP → TLS → HTTPS → token auth → WebSocket и границ имеющихся проверок. TCP connect сам по себе не доказывает готовность приложения.

**Пока не реализованы:** автоматический режим Auto, capability negotiation для нескольких медиатранспортов, health scoring, собственный WebRTC Direct, TURN/relay. Проверки в ограниченных сетях должны проводиться только по разрешённым маршрутам; никакого маскирования протоколов, DNS/SNI-туннелирования или обхода сетевой политики.

## Stage 7 — регрессия и приёмка

В пакет включены contract/widget tests из +21 и новый аудио-протокольный тест. Исходная staging-ветка ранее проходила 338 тестов и Linux Release build **до применения этого полного набора +21/аудио/Guac изменений**. Результат нельзя переносить на текущий пакет.

В среде подготовки нет Flutter/Dart SDK, Android Gradle toolchain и запущенного Docker deployment, поэтому после применения пакета необходим повторный запуск:
- `flutter pub get`;
- `dart format` check;
- `flutter test --no-pub --concurrency=1`;
- `flutter analyze --no-pub`;
- `flutter build apk --release --no-pub`;
- `flutter build linux --release --no-pub`.

Для этого добавлен `scripts/verify-next-stage.sh`, который выполняет проверки последовательно и сохраняет логи в `reports/`. Физические проверки Android, CachyOS Wayland, Windows, Moonlight/Sunshine, scrcpy, Guacamole/RDP и обоих аудионаправлений остаются отдельной E2E приёмкой.

## Важное о применении

Пакет предназначен только для staging-копии:
`$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1`

Он не должен применяться к:
`$HOME/BLACK_HYDRA_ROUND2_BUILD`

`apply_patch.sh` проверяет базовые SHA-256 изменяемых файлов, создаёт резервную копию каждого заменяемого файла в `BLACK_HYDRA_MERGE_WORK/ROLLBACKS/`, отказывается перезаписывать неизвестные новые файлы и не изменяет оригинальный проект.
