#!/usr/bin/env bash
# Read-only Guacamole health check. Does not start/stop containers or print secrets.
set +e
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)"
if [[ -z "$ROOT" || ! -d "$ROOT" ]]; then
  echo 'ERROR: каталог Guacamole не найден.' >&2
  exit 1
fi
cd "$ROOT" || exit 1
command -v docker >/dev/null 2>&1 || { echo 'ERROR: Docker не найден.' >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo 'ERROR: curl не найден.' >&2; exit 1; }

failures=0

printf '\n========== CONTAINER STATE ==========\n'

docker compose ps
result=$?
if [[ $result -ne 0 ]]; then
  echo "ERROR: docker compose ps завершился с кодом $result." >&2
  exit "$result"
fi

printf '\n========== POSTGRESQL ==========\n'

docker compose exec -T db sh -lc 'pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null 2>&1
result=$?
if [[ $result -eq 0 ]]; then
  echo 'PASS: PostgreSQL принимает соединения внутри Compose-сети.'
else
  echo 'FAIL: PostgreSQL не готов.'
  failures=$((failures + 1))
fi

printf '\n========== GUACAMOLE WEB ==========\n'

http_code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 7 http://127.0.0.1:8080/guacamole/ 2>/dev/null)"
curl_result=$?
if [[ $curl_result -eq 0 && "$http_code" =~ ^(200|301|302|303|307|308)$ ]]; then
  echo "PASS: Guacamole Web ответил HTTP $http_code на loopback:8080."
else
  echo "FAIL: Guacamole Web недоступен или вернул HTTP ${http_code:-нет ответа} (curl $curl_result)."
  failures=$((failures + 1))
fi

printf '\n========== RESULT ==========\n'

if [[ $failures -eq 0 ]]; then
  echo 'PASS: базовые health checks прошли.'
  echo 'Примечание: это не проверка входа пользователя и не реальная RDP-сессия.'
  exit 0
fi
echo "FAIL: ошибок health check: $failures." >&2
exit 1
