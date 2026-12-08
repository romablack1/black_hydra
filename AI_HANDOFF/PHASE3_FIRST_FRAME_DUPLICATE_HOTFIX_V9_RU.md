# BLACK HYDRA 1.2.4+39 — V9: исправление дублирования first-frame

## Причина остановки

Исходный `+39` уже содержал единственные объявления `_firstFrameRendered`, `onFirstFrameRendered`, getter `firstFrameRendered`, регистрацию `RTCVideoRenderer.onFirstFrameRendered` и обработчик `_handleFirstFrameRendered`.

Старый Phase-3 patcher ошибочно добавлял часть этого контракта повторно. В результате в `remote_webrtc_session.dart` появлялись повторные callback/getter/handler, повторная регистрация renderer callback и повторный reset-флаг. Маленький synthetic fixture этого не отражал, поэтому старые regression-тесты пропустили проблему.

## Что делает V9

1. Прогоняет три регрессионных теста на реальном `+39` fixture: нормальный первый запуск, повторный запуск и восстановление именно известного V8-повреждения.
2. Создаёт резервную копию `remote_webrtc_session.dart` и recovery patcher.
3. Удаляет только известные дубликаты V8, оставляя исходную реализацию `+39`, нативный KWin failure event, JPEG recovery и Phase-3 reset/detach.
4. Устанавливает исправленный patcher: он проверяет уникальность уже существующего first-frame контракта и больше не вставляет его повторно.
5. Передаёт управление `run_phase3_phase4_v8.sh`, чтобы продолжить исходную последовательность проверок и сборок.

Не меняет установленное приложение и не устанавливает APK/бинарник. При неизвестной структуре исходника завершится с ошибкой без перезаписи файлов.

## Запуск

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE3_FIRST_FRAME_V9.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE3_FIRST_FRAME_V9.zip"
unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v9.sh" "$PROJECT"
```

Ожидаемый результат V9 preflight: `Ran 3 tests ... OK`, затем `V9_FIRST_FRAME_DUPLICATES_REPAIRED` (или `...ALREADY_APPLIED` при повторном запуске), затем продолжение V8. Успешная статическая сборка всё ещё не доказывает runtime-захват KWin/PipeWire или EIS-ввод — это отдельный живой тест.
