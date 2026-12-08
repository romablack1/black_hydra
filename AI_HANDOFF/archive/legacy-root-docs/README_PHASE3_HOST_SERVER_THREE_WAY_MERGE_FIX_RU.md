# BLACK HYDRA — Phase 3 host_server three-way merge hotfix

Дата: 08.12.2026

## Почему Phase 3 остановилась

`apply_part2.py` требовал точный SHA256 `333d4e...` для `lib/services/host_server.dart`. Файл проекта пользователя имел SHA256 `8af104...`, поэтому patcher корректно отказался заменять его целиком. Однако Part 2 должен быть применён поверх фактической ревизии HOST, сохранив ранее внесённые изменения и исправления.

## Что меняется

- `apply_part2.py` теперь объединяет Part 2 host-server delta через `git merge-file -p`, используя точную базовую fixture из overlay.
- Если merge clean — сохраняются локальные изменения проекта и добавляются изменения RemoteDesktop/EIS.
- Если есть конфликт или git отсутствует — patcher останавливается ДО записи исходников; конфликт не разрешается автоматически.
- Прочие исходники `app_storage.dart` и `home_screen.dart` по-прежнему проверяются строгими SHA256.
- Backup/manifest и rollback Part 2 сохраняются.
- `run_phase_3.sh` предварительно проверяет наличие git и запускает regression tests merge.

## Применение

Распаковать ZIP в корень `PROJECT_SOURCE`, затем отдельно запустить:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
unzip -o "$HOME/Загрузки/BLACK_HYDRA_PHASE3_HOST_SERVER_MERGE_HOTFIX_20261208.zip" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase_3.sh" "$PROJECT"
```

Если ZIP находится в `~/Downloads`, заменить путь к архиву.

## Локальные проверки hotfix

- `test_part2_host_server_merge.py`: 5/5 PASS — точная base, +39 variant, сохранение локальных изменений, сохранение `onCaptureFailed`, безопасный отказ при конфликте.
- `test_part2_patcher.py`: PASS — apply/idempotency/rollback и merge для альтернативной +39 версии host_server.
- Part 2 native contract: PASS.
- `invokeMethod<T, P>` regression: PASS.
- generic patcher idempotency/backup: PASS.
- Phase 3 normalized EIS input tests: PASS (1 fixture test остаётся skipped без настоящего проекта; runner применит тесты в рабочем проекте).
- `py_compile` и `bash -n`: PASS.

Полная Phase 3, Flutter tests и Debug/Release сборка на CachyOS данным архивом не подтверждаются. Они будут проверены повторным запуском `run_phase_3.sh` в проекте пользователя.
