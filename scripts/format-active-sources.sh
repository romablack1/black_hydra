#!/usr/bin/env bash
# Formats active Dart source/test files after preserving a rollback snapshot.
set +e
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd -P)"
EXPECTED="$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1"
if [[ "$ROOT" != "$EXPECTED" ]]; then
  echo "ERROR: форматирование разрешено только в staging-каталоге: $EXPECTED" >&2
  echo "Текущий каталог: $ROOT" >&2
  exit 2
fi
if [[ ! -f "$ROOT/pubspec.yaml" || ! -d "$ROOT/lib" || ! -d "$ROOT/test" ]]; then
  echo 'ERROR: неполный Flutter-проект.' >&2
  exit 1
fi
command -v dart >/dev/null 2>&1 || { echo 'ERROR: Dart SDK не найден.' >&2; exit 127; }
ROLLBACK_ROOT="$HOME/BLACK_HYDRA_MERGE_WORK/ROLLBACKS"
mkdir -p "$ROLLBACK_ROOT" || exit 1
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP="$ROLLBACK_ROOT/ROUND2_FORMAT_ACTIVE_SOURCES_$STAMP"
mkdir -p "$BACKUP" || exit 1

printf 'Создаю rollback active lib/test: %s\n' "$BACKUP"
tar -czf "$BACKUP/lib-test-before-format.tar.gz" -C "$ROOT" lib test
result=$?
if [[ $result -ne 0 || ! -s "$BACKUP/lib-test-before-format.tar.gz" ]]; then
  echo 'ERROR: резервная копия lib/test не создана; форматирование отменено.' >&2
  exit 1
fi
sha256sum "$BACKUP/lib-test-before-format.tar.gz" > "$BACKUP/SHA256SUMS"
printf 'Rollback сохранён и проверен: '
sha256sum -c "$BACKUP/SHA256SUMS"

cd "$ROOT" || exit 1
dart format lib test
FORMAT_STATUS=$?
if [[ $FORMAT_STATUS -ne 0 ]]; then
  echo "ERROR: dart format завершился с кодом $FORMAT_STATUS. Rollback: $BACKUP" >&2
  exit "$FORMAT_STATUS"
fi
dart format --output=none --set-exit-if-changed lib test
CHECK_STATUS=$?
echo "Форматирование: $FORMAT_STATUS"
echo "Повторная проверка: $CHECK_STATUS"
echo "Rollback: $BACKUP"
exit "$CHECK_STATUS"
