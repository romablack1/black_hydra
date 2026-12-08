# BLACK HYDRA 1.2.4+32 — попытка, не прошедшая Pub Solver

В исходниках этой попытки были подготовлены trickle ICE, профиль 720p/60 FPS, секундный JPEG fallback и drag-and-drop на `desktop_drop 0.9.2`.

Однако `desktop_drop 0.9.2` использует `cross_file 0.4.x`, а существующий `file_picker 8.3.7` требует `cross_file 0.3.x`. На локальной проверке пользователя `flutter pub get` завершился ошибкой. Поэтому +32 не дошла до форматирования, анализа, тестов или сборки и не считается проверенным релизом.

Совместимая реализация drag-and-drop перенесена в +34 на API `desktop_drop 0.8.4`, без `dependency_overrides`.
