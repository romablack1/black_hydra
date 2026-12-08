# BLACK HYDRA 1.2.4+39 — V12: исправление области Flutter Analyze

## Диагноз по логу Phase 4

`flutter analyze --no-pub` запускался от корня `PROJECT_SOURCE`. Анализатор захватил не только активные файлы приложения, но и:

- сохранённые каталоги резервных копий `_black_hydra_*`, `_kwin_*`, `_phase3_*`;
- `AI_HANDOFF/KWIN_NATIVE_OVERLAY/tests/fixtures/**` — исходные Dart-фрагменты/фикстуры, не являющиеся отдельным Flutter application package;
- `third_party/flutter_webrtc_local/example/**` — самостоятельный пример flutter_webrtc со своими зависимостями.

В приложенном логе найдено 258 errors и 6 warnings, но **ни одной ошибки и ни одного предупреждения с путём `lib/` или `test/`**. Phase 4 остановился из-за анализа посторонних деревьев.

## Исправление

V12 меняет только команду Phase-4 analyzer с `flutter analyze --no-pub` на `flutter analyze lib test --no-pub`. Все текущие flags, перенаправления логов и подсчёт ошибок/предупреждений сохраняются. Исполняемый патчер:

- ищет один Phase-4 runner, содержащий `ANALYZE_RC` и `flutter analyze`;
- требует ровно одну команду анализатора;
- сохраняет backup runner;
- работает идемпотентно;
- не меняет `lib/`, `test/`, C++, CMake или установленное приложение;
- отказывает без изменений при неизвестной/неоднозначной структуре.

## Запуск

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE4_ANALYZE_SCOPE_HOTFIX_V12.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE4_ANALYZE_SCOPE_HOTFIX_V12.zip"
unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v12.sh" "$PROJECT"
```

Скрипт сначала тестирует и применяет V12, затем запускает полный V11 flow заново. Предыдущие проверки будут повторены; Phase 4 проанализирует только действующие `lib/` и `test/`, затем сможет продолжить полный test/build pipeline.

## Границы

V12 исправляет ложное падение статического анализа. Это не является доказательством реального KWin LIVE/PipeWire runtime или EIS ввода. Эти проверки остаются отдельным этапом.
