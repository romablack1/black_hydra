# BLACK HYDRA +39 — PHASE 1: исправление flutter_webrtc invokeMethod

## Причина

Локальный `flutter_webrtc 1.7.0` объявляет `WebRTC.invokeMethod<T, P>`, то есть требует два generic-параметра: `T` — тип результата, `P` — тип аргументов метода. В первоначальном `kde_remote_desktop_input.dart` были указаны только `T` во всех четырёх вызовах. Из-за этого Dart compilation падала при загрузке несвязанных тестов и до C++ сборки дело не доходило.

## Что изменено

- Исправлены все четыре вызова `invokeMethod` в `native/kde_remote_desktop_input.dart`.
- Обновлена копия сервиса в `application/lib/services/kde_remote_desktop_input.dart`.
- Добавлен идемпотентный patcher `patcher/fix_webrtc_invoke_method_generics.py` для уже собранного `PROJECT_SOURCE`. Он проверяет ожидаемую сигнатуру локального plugin, создаёт резервные копии в `AI_HANDOFF/KWIN_EIS_OVERLAY_BACKUP/` и не делает широких замен.
- Добавлены статические и fixture-тесты; `build_both_parts.sh` теперь вызывает fixer и тесты перед Flutter checks.
- `test_part2_patcher.py` проверяет, что Part 2 устанавливает уже исправленный Dart-код.

## Применение к существующему PROJECT_SOURCE

Распакуй архив в корень `PROJECT_SOURCE` с заменой файлов внутри `AI_HANDOFF/KWIN_EIS_OVERLAY`, затем выполни:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
python3 "$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/fix_webrtc_invoke_method_generics.py" --project "$PROJECT"
```

Скрипт не трогает установленный `~/.local/opt/black-hydra/black_hydra`. Изменения в исходниках резервируются.

## Проверки, выполненные при подготовке архива

- `test_part2_invoke_method_generics.py` — PASS
- `test_fix_webrtc_invoke_method_generics.py` — PASS (обычный и fresh-project сценарии; backup и повторный запуск)
- `test_part2_native_contract.py` — PASS
- `test_part2_patcher.py` — PASS (применение, идемпотентность, rollback)
- Python `py_compile` — PASS
- `bash -n build_both_parts.sh` — PASS
- ZIP integrity — проверяется после упаковки

## Что эта фаза НЕ доказывает

В текущей среде подготовки нет Flutter/Dart SDK и нет development pkg-config набора пользователя. Поэтому здесь не выполнялся `flutter test`, `flutter analyze`, `flutter build linux`, и не утверждается, что native C++ capture/EIS уже собирается. Это следующий compile gate.
