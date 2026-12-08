# BLACK HYDRA 1.2.4+38 — патч непрерывного JPEG preview

Основа: полный исходный проект `1.2.4+37`.

## Причина

В +37 `_startWebRtcForClient()` отменял `_desktopCaptureTimer` сразу после добавления сессии в `_webrtcSessions`. Одновременно `_scheduleNextDesktopCapture()` и `_captureDesktopFrame()` отказывались работать при `_webrtcSessions.isNotEmpty`. Это происходило до завершения `getDisplayMedia()` и до подтверждения KDE/XDG Portal chooser. В результате телефон терял JPEG-обратную связь именно во время выбора экрана.

## Изменение

В +38 проверяется фактическое состояние PeerConnection: `connected`, `ICE: connected` или `ICE: completed`. Пока соединение не установлено, JPEG/WSS preview продолжает обновляться. При подключении LIVE таймер отменяется. При неуспехе/остановке WebRTC fallback снова запускается.

Добавлен тест `test/extended/host_server_preview_lifecycle_test.dart`.

## Сборка

```bash
bash scripts/build-1.2.4+38.sh
bash scripts/install-linux-user.sh
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Сборку и реальный KDE chooser flow необходимо проверить на машине пользователя; среда подготовки архива не содержит Flutter/Dart SDK.
