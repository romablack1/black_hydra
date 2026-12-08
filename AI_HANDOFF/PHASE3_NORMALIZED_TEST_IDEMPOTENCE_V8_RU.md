# BLACK HYDRA — Phase 3 normalized-input test idempotence V8

## Причина нового падения

После V5/V6/V7 `lib/screens/remote_tools_screen.dart` уже имеет ожидаемый target SHA-256 `f492cf2d...`, а все Phase-3 файлы normalized-input patcher уже применены. В тесте `test_patcher_is_idempotent_and_creates_backup` временная копия создаётся из текущего проекта, который уже обновлён. Поэтому первый запуск patcher корректно печатает `PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED` и не создаёт backup. Старый тест ошибочно требовал только `PHASE3_NORMALIZED_INPUT_PATCHED` и ровно одну резервную копию.

## Что меняет V8

- При первом запуске тест принимает ровно один из двух успешных исходов: `PATCHED` (один backup, его содержимое сверяется с исходными байтами) или `ALREADY_APPLIED` (ноль backup, Dart/C++ файлы сверяются с каноническими target-файлами).
- Повторный запуск в обоих случаях обязан вернуть `ALREADY_APPLIED` и не менять число резервных копий.
- Неизвестный результат не принимается.
- Исправляется только regression test; production Dart/C++ источники и основной Phase-3 patcher не меняются.
- Создаётся backup теста перед правкой, фиксер идемпотентен и fail-closed для неизвестной ревизии.

## Запуск

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE3_TEST_IDEMPOTENCE_V8.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE3_TEST_IDEMPOTENCE_V8.zip"
unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v8.sh" "$PROJECT"
```

V8 выполняет свой regression test, исправляет текущий Phase-3 test, затем последовательно запускает V7 → V6 → V5 → Phase 3/4. Установленное приложение не заменяется.
