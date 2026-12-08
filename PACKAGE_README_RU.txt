BLACK HYDRA 1.2.4+35 — ИСХОДНЫЙ КОМПЛЕКТ

Это архив исходного проекта, а не готовый установщик.

Навигация приложения упрощена до двух режимов: КЛИЕНТ и СЕРВЕР. Бывший экран «Пульт» стал главной страницей клиента. Сохранены авторизация, PIN/AES-GCM-хранилище, WebSocket-команды, управление, файловый менеджер, буфер обмена, терминал, PCM-аудио и исходники Android, Linux, Windows, macOS и iOS.

## Изменения 1.2.4+35

- Production WebRTC сигналинг использует trickle ICE: SDP передаётся сразу, ICE-кандидаты — отдельными сообщениями по уже авторизованному WebSocket.
- Профиль `low_latency`: запрос 1280×720, target 60 FPS, max 8 Мбит/с. Для Linux добавлены legacy constraints, которые читает flutter_webrtc 1.7.0 native screen capturer (в +34 он оставался на 30 FPS по умолчанию). Реальная частота после изменения требует проверки на HOST.
- Резервный JPEG preview планирует попытку примерно раз в секунду. Это не live video; медленный захват пропускает следующий tick.
- Исправлен конфликт Pub Solver: `file_picker ^8.3.7` совместим с `desktop_drop ^0.8.4`; `desktop_drop 0.9.x` использовать вместе с этим file_picker нельзя из-за конфликта `cross_file`.
- Скрепка вынесена в панель предпросмотра и компактную альбомную панель; существующая кнопка во вкладке «Файлы» сохранена. Android/iOS используют native picker, Linux/Windows/macOS — `file_picker`. Drag-and-drop на Linux/Windows/macOS и Android preview; на iOS остаётся Document Picker.
- Большие перетаскиваемые файлы потоково копируются во временное хранилище и отправляются существующим resumable-протоколом.

## Важные ограничения

- Trickle ICE уменьшает ожидание полного ICE gathering при установлении сессии, но не гарантирует конкретную end-to-end задержку кадра. 60 FPS и 8 Мбит/с — целевые/верхние параметры запроса, а не гарантия фактической частоты кадров или аппаратного кодирования.
- По умолчанию настроен STUN, но не TURN. В некоторых сетях нужен VPN или отдельная конфигурация TURN.
- GTK runner Linux стал single-instance; обычный CMake bundle содержит desktop entries и иконку, installer рекомендует запуск из меню KDE.
- Постоянное разрешение XDG Portal и полноценный Direct/libei input для Wayland пока не реализованы. Системное первое согласие не обходится; сохранённое восстановление требует отдельной интеграции RemoteDesktop + ScreenCast + PipeWire + EIS.
- Аудио/PCM протокол не менялся. Windows WASAPI Loopback и универсальное desktop PCM playback остаются отдельными задачами.
- Sunshine/Moonlight не встраиваются и не используются как зависимость: BLACK HYDRA остаётся самостоятельным приложением.

## Установка и проверка

После распаковки перейдите в каталог проекта и обязательно выполните `flutter pub get` (добавлена зависимость `desktop_drop`). Затем: `dart format`, `flutter analyze`, `flutter test --no-pub --concurrency=1`, `flutter build linux --release`. Android, Windows, macOS и iOS требуют отдельной сборки на соответствующей платформе и реального тестирования.

Исходная +34 на CachyOS пользователя прошла 360/360 Flutter tests и Linux Release build. Изменения +35 в среде подготовки не запускались через Flutter/Dart SDK; сначала выполни `flutter pub get`, `dart format`, тесты и Linux Release build локально. Не считать +35 проверенной до этого прогона.

Полный список файлов: `PROJECT_FILES.txt`. Полный SHA-256 манифест: `SOURCE_MANIFEST_SHA256.txt`.

Технический статус KDE Wayland и фактического FPS: `docs/PORTAL_DIRECT_AND_VIDEO_1.2.4+35_RU.md`.
