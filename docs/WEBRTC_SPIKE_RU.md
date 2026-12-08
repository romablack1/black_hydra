# WebRTC spike — BLACK HYDRA

## Для чего

Это отдельная лаборатория для первого peer-to-peer теста HOST Linux → CLIENT Android на домашней сети. Она не заменяет основной WSS/JPEG/PCM remote-control канал.

## Ручной порядок

1. На обоих устройствах установи сборку, в которой есть Tools → `WebRTC · эксперимент`.
2. Начни с двух устройств в одной домашней LAN и оставь поле ICE servers пустым. Это не требует внешнего STUN/TURN сервера, но локальный firewall должен разрешать выбранные ОС сетевые соединения.
3. На Linux HOST нажми `HOST · ЗАХВАТ ЭКРАНА`, выбери экран/окно в системном picker и дождись готового SDP offer.
4. Скопируй offer и перенеси его на Android CLIENT (временно можно через локальный текстовый канал/clipboard; не публикуй SDP в общедоступном чате).
5. Вставь offer на CLIENT и нажми `CLIENT · ПРИНЯТЬ OFFER + MIC`. Android должен запросить разрешение RECORD_AUDIO. Скопируй полученный SDP answer.
6. Верни answer на Linux HOST и нажми `HOST · ПРИМЕНИТЬ ANSWER`.
7. На CLIENT должно появиться удалённое видео, а HOST должен получить микрофонный аудиотрек. Если ICE не соединяется, сначала проверь DNS/TCP/WSS отдельно и затем LAN/firewall.

SDP содержит сетевые candidate-адреса. Передавай его только доверенному устройству. В текущем spike нет автоматического signaling через HydraHostServer и нет отдельного TURN provisioning.

## ICE server format

Поле принимает JSON-массив, например:

```json
[
  {"urls": "stun:stun.example.net:3478"},
  {"urls": "turn:turn.example.net:3478", "username": "USER", "credential": "SECRET"}
]
```

Используй только STUN/TURN, которые ты контролируешь или имеешь право использовать. Для мобильного NAT/CGNAT прямой маршрут может не установиться без TURN. Не подменяй это маскировкой/обходом сетевых правил.

## Текущие технические границы

- `flutter_webrtc` 1.7.0 добавлен как кандидатный WebRTC движок.
- HOST передаёт системный экран через `getDisplayMedia`.
- CLIENT отправляет microphone track через `getUserMedia`.
- SDP собирает ICE candidates перед ручной передачей.
- HOST system audio не передаётся по Opus track в этом первом spike; текущий PCM/WSS канал остаётся совместимым fallback.
- Кодек H.264/Opus не принудительно выбран/измерен; реальные codec capabilities и negotiated SDP нужно проверить на обоих устройствах.
- Нет 30/60 FPS/latency acceptance, адаптивного битрейта, A/V sync, автоматического signaling и TURN server deployment.
- Linux capture зависит от XDG Desktop Portal/KWin/PipeWire и согласия пользователя. Android microphone требует системного разрешения.

## Источники API

Версия `flutter_webrtc` 1.7.0 опубликована 27 ноября 2026 г.; пакет заявляет native support Android/iOS/Linux/macOS/Windows. Это описание платформенного пакета, а не доказательство, что каждый capture/encoder доступен в конкретной машине. См. pub.dev changelog и API docs.
