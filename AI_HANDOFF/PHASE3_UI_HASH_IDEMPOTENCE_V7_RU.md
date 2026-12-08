# BLACK HYDRA — Phase 3 UI hash test idempotence hotfix V7

## Причина

Повторный запуск `run_phase3_phase4_v6.sh` остановился в тесте:

`AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_ui_hash_hotfix.py`

Тест жёстко требовал исходный SHA-256 `66b81ebc...`, хотя Phase 3 уже успешно преобразовала `lib/screens/remote_tools_screen.dart` в целевой SHA-256 `f492cf2d...`. Сам UI уже находится в ожидаемом пропатченном состоянии; неверно именно предположение теста, что он всегда будет исходным.

## Что меняет V7

- Меняет только одну проверку в тесте V5: принимает **только** исходный +39 SHA `66b81...` или точный Phase-3 target SHA `f492...`.
- Не меняет `remote_tools_screen.dart`, патчер нормализованного ввода, KWin installer или установленное приложение.
- Неизвестный SHA UI по-прежнему приводит к остановке до изменения теста.
- Делает исправление идемпотентным: повторный запуск сообщает `PHASE3_UI_HASH_TEST_IDEMPOTENCE_ALREADY_FIXED`.
- Создаёт резервную копию тестового файла перед изменением.

## Запуск

Распаковать ZIP в корень `PROJECT_SOURCE`, затем выполнить:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE3_UI_HASH_IDEMPOTENCE_V7.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE3_UI_HASH_IDEMPOTENCE_V7.zip"
unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v7.sh" "$PROJECT"
```

Далее V7 запускает уже имеющийся V6 wrapper, который проверяет KWin installer и продолжает V5 Phase 3/4 validation. Установленный бинарник не заменяется.

## Что ещё не доказано

Этот фикс устраняет только ложное падение повторного теста. Он не подтверждает завершение Flutter analyze, Dart tests, Debug/Release builds, Phase 4 или живой KWin/Wayland/EIS runtime.
