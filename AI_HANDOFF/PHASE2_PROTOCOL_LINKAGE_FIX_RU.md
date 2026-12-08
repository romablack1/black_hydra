# BLACK HYDRA — Phase 2: исправление Wayland protocol link symbol

## Подтверждённая причина

Verbose Ninja build пользователя показал единственный unresolved symbol:

`zkde_screencast_unstable_v1_interface`

Сгенерированный `wayland-scanner private-code` файл ранее создавался как `.cpp` и компилировался C++ компилятором. Режим `private-code` генерирует C glue code; namespace-scope `const` protocol descriptors при компиляции как C++ могут получить внутреннее связывание, из-за чего translation unit захвата видит объявление, но linker не может разрешить внешний символ.

## Исправление

- Вывод `wayland-scanner private-code` переименован с `...-protocol.cpp` на `...-protocol.c`.
- В CMake явно включён язык C (`enable_language(C)`), поскольку корневой Flutter Linux проект часто объявляет только CXX.
- C-файл добавляется к `target_sources(${PLUGIN_NAME} PRIVATE ...)`, поэтому его object входит в `libflutter_webrtc_plugin.so`.
- Удалён прежний workaround `-Wno-error=unused-const-variable`, который относился к C++ translation unit.
- `run_phase_2.sh` теперь дополнительно проверяет наличие protocol `.c.o` и отсутствие unresolved `zkde_screencast_unstable_v1_interface` в dynamic undefined symbols plugin .so.
- Patcher сохраняет резервные копии и идемпотентен.

## Проверки

На стороне комплекта выполняются fixture apply/idempotency/backup, overlay patcher/rollback, source-contract, Python/Bash syntax и отдельная проверка CMake C/CXX linking.

Полная сборка на целевой машине пользователя ещё должна быть повторена. Успех не объявляется до `PHASE2_KWIN_DEBUG_COMPILE_OK` и `RC=0` в реальном логе CachyOS.
