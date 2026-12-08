# BLACK HYDRA — Phase 3 portable fixture SHA-256 hotfix V4

## Причина предыдущей остановки

На запуске 08.12.2026 Phase-2 read-only preflight прошёл (`PHASE2_PART2_ALREADY_APPLIED_CONFIRMED_SKIP_REAPPLICATION_OK`). Native capture recovery был распознан как уже применённый (`KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED`). Затем portable regression suite Phase 3 упал в `test_patcher_is_idempotent_and_creates_backup`.

Traceback указывает на временный fixture-проект `/tmp/blackhydra-phase3-fixture-.../lib/services/kde_remote_desktop_input.dart`, не на установленный бинарник и не на `PROJECT_SOURCE` файл. Его SHA-256:

```text
4ffb957f432b7a7c166b870c14799d1bcd1c5d884bf00a4e889f350fee9aea99
```

Сама Phase-3 normalized-input patcher разрешала для этого Dart service только исходный SHA-256 `f5a62f2fd25a57742057b72e9109c5ddb96d00519d5eae3bb07c1f33a6cfa4dd`. Регрессия оказалась несогласованностью allow-list patcher и fixture: известный Phase-2 service вариант не был включён в набор безопасных входных ревизий.

## Что меняет V4

`apply_phase3_service_hash_hotfix.py` добавляет точный hash `4ffb...` как ещё один разрешённый вход для `kde_remote_desktop_input.dart`. Исходный `EXPECTED_SERVICE` hash и канонический `TARGET_SERVICE` остаются прежними. Другие неизвестные SHA-256 по-прежнему отклоняются без перезаписи.

Hotfix меняет только Python patcher-файл в `AI_HANDOFF`, создаёт backup в корне `PROJECT_SOURCE` и является идемпотентным. Он **не редактирует Dart service**, не меняет HostServer, не меняет C++ и не трогает установленную программу.

## Запуск

Распаковать содержимое архива V4 в корень `PROJECT_SOURCE`, чтобы заменить `AI_HANDOFF` файлами обновления, затем выполнить:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v4.sh" "$PROJECT"
```

Скрипт применит узкий allow-list fix и повторно выполнит общий Phase 3 + Phase 4 runner из V3. Каждая фаза сохраняет собственные timestamped logs/reports. При новой ошибке runner остановится; установленное приложение не заменяется.

## Что подтвердил приложенный source snapshot

ZIP `BLACK_HYDRA_PHASE3_SOURCE_SNAPSHOT_20261208_053102.zip` целый. Четыре исходных файла соответствуют SHA-256 manifest внутри архива. В частности `host_server.dart` имеет SHA-256 `fd9df3...`, ровно тот же hash, который был показан успешным Phase-2 preflight на машине пользователя. Snapshot содержит только четыре файла; он не включает `kde_remote_desktop_input.dart`, поэтому точный `4ffb...` подтверждён выводом regression test, а не содержимым snapshot.

## Граница доказательства

Этот V4 устраняет конкретную несовместимость тестовой allow-list. Он не означает, что Phase 3/4 уже прошли. Итогом следующего запуска должны быть `PHASE3_OK` и `PHASE4_OK`/`ALL_AUTOMATED_PHASES_3_AND_4_OK`; только затем переходить к runtime checklist на Plasma/Realme.
