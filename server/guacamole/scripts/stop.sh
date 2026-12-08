#!/usr/bin/env bash
set +e
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)"
[[ -n "$ROOT" && -d "$ROOT" ]] || { echo 'ERROR: каталог Guacamole не найден.' >&2; exit 1; }
cd "$ROOT" || exit 1
command -v docker >/dev/null 2>&1 || { echo 'ERROR: Docker не найден.' >&2; exit 1; }
docker compose down
result=$?
if [[ $result -ne 0 ]]; then
  echo "ERROR: docker compose down завершился с кодом $result." >&2
  exit "$result"
fi
# Named volumes are intentionally retained. This does not delete database data.
echo 'Контейнеры остановлены. База и записи сохранены.'
