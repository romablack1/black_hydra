#!/usr/bin/env bash
set +e
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)"
[[ -n "$ROOT" && -d "$ROOT" ]] || { echo 'ERROR: каталог Guacamole не найден.' >&2; exit 1; }
cd "$ROOT" || exit 1
command -v docker >/dev/null 2>&1 || { echo 'ERROR: Docker не найден.' >&2; exit 1; }
docker compose ps
result=$?
if [[ $result -ne 0 ]]; then
  echo "ERROR: docker compose ps завершился с кодом $result." >&2
  exit "$result"
fi
if command -v curl >/dev/null 2>&1; then
  echo
  curl -sS -o /dev/null -w 'Guacamole HTTP status: %{http_code}\n' --max-time 5 http://127.0.0.1:8080/guacamole/
  curl_result=$?
  if [[ $curl_result -ne 0 ]]; then
    echo "WARN: локальная HTTP-проверка не прошла (curl code $curl_result)." >&2
  fi
fi
