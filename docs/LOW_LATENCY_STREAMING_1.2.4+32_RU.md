# Низкая задержка видео — реализация 1.2.4+32

## Основной production путь

1. Авторизованный WebSocket уже установлен и используется как signaling channel.
2. HOST создаёт PeerConnection, начинает захват экрана и формирует SDP offer.
3. Offer отправляется без ожидания `iceGatheringState == complete`.
4. Каждый локальный ICE candidate отправляется сообщением `webrtc_ice_candidate` по тому же авторизованному WebSocket.
5. CLIENT устанавливает remote description, создаёт answer и отправляет его; затем отправляет свои ICE candidates по мере появления.
6. Сторона, получившая кандидаты раньше своего remote description или до создания PeerConnection, сохраняет их в очереди и добавляет после установки remote description.

`markLocalDescriptionSignaled()` разделяет кандидаты, возникшие до отправки SDP, и кандидаты после отправки SDP. Это нужно, чтобы первый candidate не ушёл раньше offer/answer по каналу сигнализации.

## Совместимость ручного SDP spike

Экспериментальный экран `WebRtcSpikeScreen` обменивается копируемым текстом SDP и не имеет отдельного signaling канала для ICE candidate. Для него, если `onIceCandidate == null`, сохранён сбор кандидатов перед выдачей offer/answer. Он ограничен 20 секундами и не влияет на production signaling, потому что основной HOST и CLIENT задают callback до создания PeerConnection.

## Профили

| Профиль | Запрошенное разрешение | Target FPS | Max bitrate |
|---|---:|---:|---:|
| `low_latency` (по умолчанию) | 1280×720 | 60 | 8 Мбит/с |
| `balanced` | 1920×1080 | 30 | 10 Мбит/с |

Размеры захвата задаются как `ideal`; реальная платформа/монитор может вернуть другое разрешение. `RTCRtpSender.setParameters()` задаёт верхний bitrate/framerate и `MAINTAIN_FRAMERATE`, когда платформа поддерживает эти параметры. Ошибка применения необязательной настройки не должна останавливать сеанс.

Эти цифры не являются гарантией фактических FPS, кодека, аппаратного encoder или задержки. Это запрос и верхняя граница sender, после чего нужно сверять WebRTC HUD.

## JPEG fallback

Fallback остаётся только резервным превью, не live video. Планировщик делает попытку примерно раз в секунду, но не запускает параллельный захват. Если один захват длится дольше интервала, следующий tick пропускается. Реальная частота поэтому зависит от времени KWin Screenshot2 / Spectacle / PowerShell / screencapture и кодирования кадра.

На KDE Wayland JPEG fallback не заменяет постоянный PipeWire stream. Нельзя считать его способом получить 30/60 FPS.

## Как читать HUD

- `FPS` — фактические framesPerSecond из inbound RTP, если доступно; иначе оценка по приросту framesDecoded.
- `decode` — усреднённое время декодирования по totalDecodeTime / framesDecoded.
- `RTT` — текущий round trip у выбранной candidate pair, если доступен.
- `jitter` — сетевой jitter из inbound RTP.
- `буфер` — средняя jitter-buffer задержка из jitterBufferDelay / jitterBufferEmittedCount.
- `потери` — доля packetsLost от полученных и потерянных пакетов.

Это не end-to-end glass-to-glass latency: HUD не знает момент физического изменения пикселя на HOST. Для точного end-to-end теста нужна внешняя камера/таймер/LED или инструментальная метка в видеокадре и съёмка клиента.

## Что ещё требуется для следующего этапа

- TURN настройки (URL, username, credential) для symmetric NAT/ограниченного UDP.
- Native Linux backend через XDG/KWin Portal + PipeWire/DMA-BUF для постоянного разрешения и более прямого захвата на Wayland.
- Native RemoteDesktop/EIS/libei backend для абсолютного указателя и touch на Wayland.
- Проверка VA-API / аппаратного encoder отдельно на целевой iGPU; нельзя объявлять аппаратное кодирование активным только по наличию драйвера.
- Реальные тесты на LAN, Wi-Fi, VPN и мобильной сети; запись фактических stats.
