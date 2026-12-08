# BLACK HYDRA 1.2.4+39 — V11 recovery-patcher compatibility

## Что исправлено

V10 корректно перенёс получение `FlutterWebRTCEventChannel.instance.handleEvents.stream` из конструктора `HydraWebRtcSession` в момент фактического запуска screen capture. V9 recovery-patcher при этом продолжал проверять только старую строку `_nativeEventSubscription ??= _nativeEvents.listen(...)` и останавливал Phase 3 на preflight-проверке.

V11 согласует V9 recovery tooling с V10:

- `_already_applied()` принимает ровно один из двух известных вариантов подписки: прежний V9 либо ленивый V10;
- новый recovery-код создаёт только ленивый вариант, сохраняет `nativeEvents` injection и проверяет, что конструктор не обращается к platform EventChannel;
- V9 first-frame repair script распознаёт обе версии подписки;
- неизвестные и дублирующиеся варианты по-прежнему завершаются fail-closed;
- перед заменой трёх служебных Python-патчеров создаются резервные копии.

## Что не меняется

V11 не меняет Dart-файлы BLACK HYDRA, C++/CMake/native KWin-код, настройки рабочего стола и установленное приложение. Обновляются только три скрипта в `AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/`.

## Запуск

После распаковки V11 поверх текущего `PROJECT_SOURCE` выполнить:

```bash
bash "$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE/AI_HANDOFF/scripts/run_phase3_phase4_v11.sh" "$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
```

Скрипт сначала проверяет совместимость и регрессии, затем продолжает уже существующую цепочку Phase 3 → Phase 4. При неизвестной версии патчера он останавливается до изменений. Резервные копии установленных Python-патчеров находятся в `_phase3_runtime_recovery_v11_backup_*`.

## Границы проверки

Успех этих проверок подтверждает совместимость патчеров и прохождение последующих build/test шагов, но сам по себе ещё не доказывает реальное получение KWin/PipeWire кадров или работу EIS ввода в живой Plasma Wayland-сессии. Установленное приложение не заменяется.
