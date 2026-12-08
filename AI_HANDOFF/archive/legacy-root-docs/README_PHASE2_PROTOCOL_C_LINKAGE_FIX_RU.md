# BLACK HYDRA — Phase 2 Hotfix V2

Исправляет linker error `undefined reference to zkde_screencast_unstable_v1_interface`.

## Причина

`wayland-scanner private-code` генерирует C glue code. Предыдущий overlay сохранял его в `...-protocol.cpp`, из-за чего он компилировался C++-компилятором и мог получить внутреннее связывание для protocol `const` descriptors. Символ объявлен в client header как внешний, но не определён для linker.

## Что меняется

- Генерация `...-protocol.c` и включение C-языка в CMake.
- C-файл явно включён в `flutter_webrtc_plugin` через `target_sources`.
- Исправлен compatibility patcher для уже применённого overlay +39.
- Добавлены проверки object-файла protocol C и отсутствия unresolved interface symbol в `libflutter_webrtc_plugin.so`.
- Резервные копии при изменении файлов; повторное применение безопасно.

## Применение

Распаковать архив в корень `PROJECT_SOURCE`, затем запустить:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_2.sh" "$PROJECT"
```

Скрипт не устанавливает приложение и не заменяет `~/.local/opt/black-hydra/black_hydra`.

## Критерий успеха

Только если в логе есть `WAYLAND_PROTOCOL_OBJECT=...protocol.c.o`, `KWIN_PROTOCOL_INTERFACE_SYMBOL_RESOLVED_OK`, `PHASE2_KWIN_DEBUG_COMPILE_OK`, а отчёт заканчивается `RC=0`.

Это подтверждает компиляцию/линковку Debug plugin, но не заменяет проверку реального KWin stream в Plasma Wayland.
