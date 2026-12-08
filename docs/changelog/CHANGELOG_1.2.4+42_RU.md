# BLACK HYDRA 1.2.4+42 — Direct fallback и независимый курсор

## Исправлено

- Direct теперь определяет возможности KDE EIS по capability mask: absolute pointer, relative pointer и touch различаются.
- Если EIS не предоставляет absolute pointer, Direct автоматически переходит на относительное движение курсора через EIS pointer вместо отказа и постоянной просьбы переключиться на Trackpad.
- Если портал предоставляет EIS Touch, Direct использует touch-жесты для tap/swipe.
- Ожидание ACK для клика увеличено до 12 секунд. Тайм-аут не доказывает, что действие не было выполнено: при позднем ACK пользователь предупреждается не повторять потенциально уже выполненный клик.
- Исправлено сохранение отложенных cursor metadata при подготовке WebRTC video track.
- Удалённая панель над экраном больше не показывает кнопки fullscreen, attachment и keyboard; соответствующие функции остаются в основных вкладках/экране.
- Добавлены Flutter regression tests для Direct relative-pointer fallback, EIS capabilities и PipeWire cursor overlay.

## Независимый курсор

- KWin использует POINTER_METADATA, PipeWire передаёт SPA_META_Cursor отдельно от видеопикселей.
- Native capture проверяет размер метаданных и bitmap до чтения.
- HOST отправляет cursor updates отдельными событиями по аутентифицированному WebSocket.
- CLIENT рисует отдельный cursor overlay поверх видео и локально предсказывает движение во время жеста.
- BLACK_HYDRA_CURSOR_MODE=embedded возвращает прежний встроенный курсор.

## Сеть

Координаты отправляются только при изменении; bitmap передаётся при смене формы курсора. Это отдельные компактные WebSocket-события, не видеокадры. Изображение курсора передаётся только при смене bitmap.

## Проверка

CI запускает точечные Flutter tests и мультиплатформенные release builds. Реальное поведение KWin/PipeWire и EIS необходимо проверить на KDE Plasma Wayland.
