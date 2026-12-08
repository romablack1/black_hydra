# BLACK HYDRA 1.2.4+39 — стабилизация Linux renderer

## Что изменено

- В Linux runner отключён Impeller через официальный `fl_dart_project_set_enable_impeller(project, FALSE)`.
- Это изменение ограничено Linux runner. Android, Windows, macOS и iOS код рендеринга не менялся.
- Сохранено исправление +38: JPEG/WSS preview продолжает обновляться до фактического установления WebRTC и возобновляется при неуспехе.
- Не менялись PIN, AES-256-GCM, аутентификация, команды управления, передача файлов, логотип и интерфейс.

## Почему

В переданном core dump от 2026-12-07 текущий поток падения находится в `libgallium-26.3.1` и проходит через `libflutter_linux_gtk.so`; журнал запуска подтверждает `Using the Impeller rendering backend (OpenGLESSDF)`. Это делает Impeller/Mesa наиболее вероятным направлением исправления. Flutter официально поддерживает отключение Impeller на Linux через `fl_dart_project_set_enable_impeller(project, FALSE)`.

## Ограничения

Это целевой обход проблемного Linux Impeller/Gallium пути, а не доказательство, что весь стек PipeWire/KDE исправлен. В логах также есть `PipeWire remote error: target not found` и `PipeWireDelegate.qml: ... itemName of null`. Похожие сообщения присутствуют в зарегистрированной KDE Plasma ScreenCast ошибке 528667; это проблема portal/backend, не Flutter-кнопки. Достижение лимита файловых дескрипторов у пользователя пока не измерено.

## Проверка обязательна

На CachyOS выполнить `scripts/build-1.2.4+39.sh`, установить Linux bundle и проверить: запуск приложения, JPEG preview, один ручной LIVE запуск, закрытие/отмена chooser, повторное подключение. После этого проверить `coredumpctl list` и журнал `xdg-desktop-portal-kde`. Сборка и тестирование в этой среде не выполнялись: Flutter SDK здесь отсутствует.
