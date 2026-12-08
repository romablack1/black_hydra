# BLACK HYDRA — Phase 3 UI hash hotfix V5

## Что исправляет V5

Phase 3 ранее останавливался на строгой проверке SHA-256 файла `lib/screens/remote_tools_screen.dart`:

`66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6`

Этот хеш не выдуман и не взят из одного только сообщения об ошибке: он независимо совпал с файлом `BLACK_HYDRA_HANDOFF_1.2.4+39_20261207_210753.zip`, загруженным ранее. В этой ревизии уже присутствуют callback первого видеокадра и `firstFrameRendered`; Phase 3 должен добавить нормализованные координаты direct mouse move/click, не дублируя эти участки.

V5 добавляет только этот точный SHA-256 в `KNOWN_UI_BASE_SHA256` существующего Phase-3 patcher. Два уже разрешённых хеша сохраняются. Проверки структурных якорей в `patch_ui()` не ослабляются. Dart-файл не меняется самим hotfix-скриптом.

Перед запуском V5 должен быть распакован V4 (он добавлял известный SHA-256 Phase-2 EIS Dart service).

## Запуск

```bash
set -Eeuo pipefail
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE3_UI_HASH_HOTFIX_V5.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE3_UI_HASH_HOTFIX_V5.zip"
test -f "$ZIP"
unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v5.sh" "$PROJECT"
```

## Ожидаемые проверки

1. V4 подтверждает допустимость exact Phase-2 service fixture hash и сохраняет старую ревизию patcher в backup.
2. V5 добавляет только точный UI hash и также создаёт backup patcher.
3. Регрессионный тест сверяет SHA-256 текущего UI с handoff-архивом и проверяет, что `patch_ui()` даёт заранее сверенный целевой SHA-256, не дублируя first-frame callback.
4. Старый Phase-3 runner выполняет тесты, применяет normalized input patch с собственным backup и запускает Phase 4.

Если входной исходник отличается, hotfix завершается без перезаписи. Установленный BLACK HYDRA не заменяется; эта процедура проверяет исходники и сборки.
