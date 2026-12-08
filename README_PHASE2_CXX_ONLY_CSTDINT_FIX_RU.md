# BLACK HYDRA — Phase 2 C++-only `<cstdint>` hotfix

Дата подготовки: 8 декабря 2026 г.

## Причина

Verbose Ninja output из пользовательской сборки показал, что CMake-команда для
`zkde-screencast-unstable-v1-protocol.c` запускает `/usr/bin/clang` и получает
глобальный флаг `-include cstdint`. Это C++-заголовок; C compiler закономерно
завершает работу с `fatal error: 'cstdint' file not found`.

Источник флага — `third_party/flutter_webrtc_local/linux/CMakeLists.txt`:

```cmake
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  target_compile_options(${PLUGIN_NAME} PRIVATE -include cstdint)
endif()
```

## Исправление

Новый patcher меняет только этот plugin target compile option на два language
expression options:

```cmake
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  target_compile_options(${PLUGIN_NAME} PRIVATE
    "$<$<COMPILE_LANGUAGE:CXX>:-include>"
    "$<$<COMPILE_LANGUAGE:CXX>:cstdint>"
  )
endif()
```

`-include` и `cstdint` остаются в compile command для C++ translation units,
но не передаются C translation units, включая generated Wayland
`private-code` `.c` file. Остальные флаги, источники, линковка и файлы проекта
не меняются.

## Файлы комплекта

- `AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/fix_cxx_only_cstdint.py` — точечный
  patcher, закреплённый на локальном `flutter_webrtc 1.7.0`; создаёт backup и
  поддерживает повторный запуск.
- `AI_HANDOFF/KWIN_NATIVE_OVERLAY/tests/test_cxx_only_cstdint.py` — проверяет
  применение, backup, idempotency, фактические CMake compile commands для C и
  C++, а также собирает маленький C/C++ fixture.
- `AI_HANDOFF/scripts/run_phase_2.sh` — запускает patcher и regression test до
  полного Linux Debug build.

## Проверки, выполненные при подготовке архива

- `python3 -m py_compile` для patcher и test — PASS.
- Patcher apply + backup + repeat/idempotency — PASS.
- C compile command не содержит `-include` или `cstdint` — PASS.
- C++ compile command сохраняет `-include cstdint` — PASS.
- Минимальная CMake/Ninja сборка C и C++ fixture — PASS.
- `bash -n run_phase_2.sh` — PASS.
- ZIP integrity — проверяется после упаковки.

## Применение

Распаковать архив в корень `PROJECT_SOURCE`, затем запустить:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
unzip -o "$HOME/Загрузки/BLACK_HYDRA_PHASE2_CXX_ONLY_CSTDINT_FIX_20261208.zip" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_2.sh" "$PROJECT"
```

Hotfix изменяет только исходный CMakeLists.txt локального plugin `third_party/flutter_webrtc_local`
и служебный Phase 2 runner/test files. Перед изменением создаётся backup в
`_phase2_cxx_cstdint_backup_<timestamp>`. Установленный бинарник не заменяется.

## Границы проверки

Эта проверка доказывает корректное применение CMake language-specific flags в
небольшой fixture. Она не доказывает сборку всего `flutter_webrtc` plugin,
KWin/PipeWire runtime, передачу реальных кадров или работу EIS. Для этого нужно
повторно выполнить Phase 2 на CachyOS; Phase 2 должна завершиться `RC=0` и пройти
её post-build object/symbol checks.
