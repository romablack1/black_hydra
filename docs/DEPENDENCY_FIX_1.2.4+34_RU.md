# Исправление графа зависимостей BLACK HYDRA 1.2.4+34

`desktop_drop 0.9.x` обновил зависимость на `cross_file 0.4.x`. Сохранённый в BLACK HYDRA `file_picker 8.3.7` требует `cross_file 0.3.x`, поэтому `flutter pub get` не может разрешить одновременно оба пакета.

Для сохранения существующего `file_picker` выбрана совместимая версия `desktop_drop 0.8.4`. Её API отличается от 0.9.x:

| desktop_drop 0.9.x | desktop_drop 0.8.4 |
|---|---|
| `enabled` | `enable` |
| `onEnter` | `onDragEntered` |
| `onLeave` | `onDragExited` |
| `onDrop` | `onDragDone` |
| `details.items` | `details.files` |
| `DropFileItem.file` | `DropItemFile` сам является `XFile` |
| `appleBookmark` | `extraAppleBookmark` |

Не добавляйте `dependency_overrides: cross_file`: это замаскирует несовместимость API, а не исправит её.

## Платформы

В manifest версии 0.8.4 перечислены macOS, Linux, Windows, Android и Web; iOS не зарегистрирован. Android отмечен в документации плагина как preview. Поэтому BLACK HYDRA скрывает drop-zone на iOS и сохраняет для iOS нативный выбор файла через скрепку.


## Lockfile

`pubspec.lock` унаследован от базы +31. После распаковки +34 выполните `flutter pub get`, чтобы Pub Solver обновил lockfile согласно совместимому графу. Не используйте `dependency_overrides` для `cross_file`.
