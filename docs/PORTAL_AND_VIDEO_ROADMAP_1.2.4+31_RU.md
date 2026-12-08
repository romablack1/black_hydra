# XDG Portal, Direct input и низкая задержка видео — технический план +31

## Что подтверждено на машине разработчика

Пользовательская диагностика от 2026-12-05 показывает: Plasma/KWin 6.8.3, `xdg-desktop-portal` 1.22.1, `xdg-desktop-portal-kde` 6.8.3, PipeWire 1.6.12, WirePlumber 0.5.19 и libei 1.6.0. Интерфейсы ScreenCast версии 6 и RemoteDesktop версии 2 доступны.

## Постоянное разрешение без удалённого подтверждения при каждом подключении

Официальный механизм — `org.freedesktop.portal.RemoteDesktop` с `persist_mode = 2` в `SelectDevices()`. Первоначальный запрос должен подтвердить человек у компьютера. Если KDE разрешит сохранение, `Start()` вернёт одноразовый `restore_token`; приложение обязано сохранить его защищённо и при следующем `SelectDevices()` передать предыдущий token. После успешного восстановления портал выдаёт новый token, которым нужно заменить предыдущий. Если токен не подходит/был отозван/изменился монитор или backend, портал вправе показать диалог снова.

Для совмещённого удалённого ввода и захвата экрана сохранение управляется RemoteDesktop portal; нельзя смешивать его с независимым `ScreenCast.SelectSources(persist_mode)`. Поток экрана берётся через `ScreenCast.SelectSources()` с тем же session handle и затем `OpenPipeWireRemote()`.

Текущий +31 пока ещё вызывает `flutter_webrtc` `getDisplayMedia()` на HOST и не передаёт ему portal restore token. Поэтому +31 не решает одноразовое/повторное согласие; это честно оставлено в следующем нативном этапе, а не маскируется запуском отдельного обходного процесса.

## Direct input

Рекомендуемый вариант — тот же RemoteDesktop session и `ConnectToEIS()` с libei sender. libei поддерживает абсолютное движение указателя, кнопки, клавиши и touch events. В качестве первого проверочного этапа можно использовать RemoteDesktop D-Bus `NotifyPointerMotionAbsolute()` и `NotifyPointerButton()` по screen stream logical coordinates; после проверки перейти на EIS, чтобы избежать D-Bus вызова на каждое движение. Текущий код +30 блокирует Direct на Wayland, поэтому +31 пока не объявляет его работающим.

## Видео и задержка

WebRTC — сильный универсальный low-latency транспорт, но не абсолютный максимум для любого стека. Сначала нужно разделить время захвата, encode, сеть, jitter buffer и decode. В +31 добавлена диагностика `getStats()` на CLIENT.

Следующий замер на реальном HOST должен сравнить:

1. `inbound-rtp`: `framesDecoded`, `framesDropped`, `frameWidth`, `frameHeight`, `jitter`, `jitterBufferDelay`, `jitterBufferEmittedCount`, `packetsLost`.
2. `candidate-pair`: `currentRoundTripTime`, выбранный candidate pair и тип соединения (direct/relay).
3. HOST: фактический FPS захвата, размер кадра, доступные encoder-ы через `vainfo`, `ffmpeg -encoders`, `gst-inspect-1.0` и `amdgpu_top`.

Если экран каждые ~2–3 секунды меняется рывком и статус не `LIVE · WebRTC`, наиболее вероятен JPEG fallback: в текущем коде он планируется раз в 3 секунды. Не следует ускорять его до 30 FPS через отдельные Spectacle/KWin процессы — это увеличит нагрузку и всё равно будет неэквивалентно постоянному захвату.

Наиболее перспективная архитектура для специализированного desktop remote control: XDG Portal → PipeWire → DMA-BUF (без лишнего копирования) → аппаратный низколатентный encoder (если доступен) → RTP/UDP или специализированный datagram transport; video/audio могут быть ненадёжными потоками с восстановлением keyframe, а управление и файлы — надёжными каналами. Такой путь нужно проверять именно на доступном iGPU, не предполагать аппаратное кодирование заранее.

Специализированные реализации вроде Sunshine/Moonlight могут дать меньшие накладные расходы в сценариях с совместимым hardware encoder, но это отдельный протокол/клиент и не автоматически лучший вариант для текущего кроссплатформенного Flutter-приложения.
