# BLACK HYDRA 1.2.4+29 — повторное исправление UI

## Что показал запуск 1.2.4+28

- Тест `unsupported URL scheme is rejected before opening a socket` нашёл две копии одной и той же ошибки: inline-карточку и запись event log.
- Тест `client is the single main page in phone portrait` по-прежнему зафиксировал `RenderFlex overflowed by 36 pixels on the right` при ширине 360 px.
- Итоговая надпись `EXIT CODE: 0` в использованном командном блоке была недостоверной: успешный `echo` после теста затирал код завершения. В следующем прогоне нужно отдельно сохранять код `flutter test`.

## Изменения 1.2.4+29

- `_buildScreenPreview()` использует `Wrap` для набора Direct/Trackpad, масштаба и быстрых кнопок, а в широкой строке блок ограничивается `Flexible`.
- Запись ошибки из event log убрана, но отдельный SnackBar всё ещё дублировал сообщение в карточке соединения; остаточное дублирование исправлено в +30.
- Сетевое поведение и серверная часть не менялись.

## Проверка

Проверить сначала `flutter analyze`, затем `flutter test --no-pub --concurrency=1`. Analyzer может вернуть код 1 из-за info-level lint notices; ориентируйся на уровни `error` и `warning`. Результат тестов сохраняй отдельно от analyzer. Сборку не начинай, пока тесты не пройдут.
