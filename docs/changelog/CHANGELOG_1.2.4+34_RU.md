# BLACK HYDRA 1.2.4+34

## Исправление графа зависимостей и drag-and-drop

- Исправлен Pub Solver конфликт: сохранён `file_picker ^8.3.7`, `desktop_drop` закреплён на совместимой ветке `^0.8.4`; `dependency_overrides` не используется.
- Код переведён на API `desktop_drop 0.8.x`: `DropTarget.enable`, `onDragEntered/onDragExited/onDragDone`, `DropDoneDetails.files`, `DropItemFile` и `extraAppleBookmark`.
- Linux/Windows/macOS получают системный drag-and-drop; Android отмечен upstream как preview. На iOS drop-зона скрыта, скрепка продолжает открывать нативный Document Picker.
- В `RemoteToolsScreen` добавлен `enableNativeFileDrop` (по умолчанию `true`), чтобы widget-тесты могли отключить нативный plugin bridge.
- Сохранены trickle ICE, профиль запроса видео 720p/60 FPS/8 Мбит/с, секундный JPEG fallback, потоковое staging больших файлов, скрепка, resumable upload, аудио и существующий протокол.

## Проверки

- Статически проверены YAML, версии зависимостей, API-контракт drag-and-drop, тестовый seam, SHA-256 исходных файлов и целостность ZIP.
- В среде подготовки нет Flutter/Dart SDK; `flutter pub get`, `flutter analyze`, тесты и платформенные сборки +34 не запускались. Не считать версию прошедшей Flutter-проверку до локального прогона.
