# BLACK HYDRA — Phase 2 native compile hotfix

## Что означали ошибки из пользовательского лога

1. `kde_remote_desktop_eis.cc: fatal error: 'ei.h' file not found` — неверное имя заголовка в исходнике. Публичный заголовок libei 1.6.x называется `libei.h`; pkg-config модуль остаётся `libei-1.0`. В Arch/CachyOS пакет `libei` содержит `usr/include/libei-1.0/libei.h` и `libei-1.0.pc`.
2. `spa_pod_builder_add_object` возвращает `void *`, поэтому запись в `const spa_pod *` требует явного `static_cast`.
3. Значения SPA Rectangle/Fraction должны ссылаться на именованные объекты с достаточным временем жизни, а не на адреса C compound literals в режиме C++.
4. wayland-scanner создаёт protocol translation unit с неиспользуемым static interface descriptor. Только для этого сгенерированного `.cpp` добавляется `-Wno-error=unused-const-variable`; остальные `-Werror` настройки проекта не отключаются.

## Что делает hotfix

- Создаёт timestamped backup трёх файлов локального `flutter_webrtc 1.7.0` перед изменением.
- Исправляет SPA POD block, libei header include и compile option только для generated protocol `.cpp`.
- Идемпотентен: повторный запуск не создаёт лишний backup, если всё уже исправлено.
- Phase 2 теперь проверяет `gio-unix-2.0` и `libei-1.0`, запускает fixture-тест и repair перед Flutter build.

## Ограничение проверки здесь

Исполнены синтаксические проверки Bash/Python, fixture-тест apply/idempotency/backup и source-contract checks. Этот пакет не был собран против системных GTK/Wayland/PipeWire/libei headers в этой среде и не доказывает полный Linux plugin build. Следующий реальный рубеж — новый пользовательский `flutter build linux --debug`.
