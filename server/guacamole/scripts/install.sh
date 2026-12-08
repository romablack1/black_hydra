#!/usr/bin/env bash
# BLACK HYDRA Guacamole installer. Safe to rerun; never deletes database volumes.
set +e

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)"
if [[ -z "$ROOT" || ! -d "$ROOT" ]]; then
  printf 'ERROR: не удалось определить каталог Guacamole.\n' >&2
  exit 1
fi
cd "$ROOT" || {
  printf 'ERROR: не удалось перейти в %s\n' "$ROOT" >&2
  exit 1
}

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}
run_checked() {
  "$@"
  local result=$?
  if [[ $result -ne 0 ]]; then
    fail "Команда завершилась с кодом $result: $*"
  fi
}
command -v docker >/dev/null 2>&1 || fail 'Docker не найден. Установи и запусти Docker Engine.'
docker compose version >/dev/null 2>&1 || fail 'Не найден Docker Compose plugin (docker compose).'
command -v openssl >/dev/null 2>&1 || fail 'Не найден openssl для генерации секрета PostgreSQL.'

if [[ ! -f .env ]]; then
  umask 077
  db_password="$(openssl rand -hex 32)"
  [[ $? -eq 0 && ${#db_password} -ge 64 ]] || fail 'Не удалось создать случайный пароль PostgreSQL.'
  temp_env="$(mktemp .env.XXXXXX)" || fail 'Не удалось создать временный .env.'
  cat > "$temp_env" <<ENV
POSTGRESQL_DATABASE=guacamole_db
POSTGRESQL_USERNAME=guacamole_user
POSTGRESQL_PASSWORD=${db_password}
ENV
  if [[ $? -ne 0 ]]; then
    rm -f "$temp_env"
    fail 'Не удалось записать временный .env.'
  fi
  chmod 600 "$temp_env" || {
    rm -f "$temp_env"
    fail 'Не удалось установить права 600 для .env.'
  }
  mv "$temp_env" .env || {
    rm -f "$temp_env"
    fail 'Не удалось переместить временный файл .env.'
  }
  printf 'Создан .env с уникальным случайным паролем PostgreSQL (права 600).\n'
else
  chmod 600 .env || fail 'Не удалось установить права 600 для существующего .env.'
  if ! grep -Eq '^POSTGRESQL_DATABASE=.+$' .env ||
     ! grep -Eq '^POSTGRESQL_USERNAME=.+$' .env ||
     ! grep -Eq '^POSTGRESQL_PASSWORD=.+$' .env; then
    fail 'В .env отсутствуют обязательные параметры PostgreSQL.'
  fi
  if grep -Eq '^POSTGRESQL_PASSWORD=(CHANGE_ME)?$' .env; then
    fail '.env содержит шаблонный/пустой пароль. Сначала установи случайный пароль.'
  fi
fi

mkdir -p initdb backups || fail 'Не удалось создать каталоги initdb/backups.'
if [[ ! -s initdb/01-initdb.sql ]]; then
  printf 'Получение официального образа Guacamole 1.6.0 для генерации схемы PostgreSQL…\n'
  run_checked docker pull guacamole/guacamole:1.6.0
  temp_sql="$(mktemp)" || fail 'Не удалось создать временный SQL-файл.'
  docker run --rm guacamole/guacamole:1.6.0 /opt/guacamole/bin/initdb.sh --postgresql > "$temp_sql"
  result=$?
  if [[ $result -ne 0 || ! -s "$temp_sql" ]]; then
    rm -f "$temp_sql"
    fail "Генератор Guacamole не создал SQL-схему (код $result)."
  fi
  install -m 600 "$temp_sql" initdb/01-initdb.sql
  result=$?
  rm -f "$temp_sql"
  [[ $result -eq 0 ]] || fail 'Не удалось сохранить SQL-схему.'
fi

run_checked docker compose config --quiet
run_checked docker compose pull
run_checked docker compose up -d
printf '\nGuacamole deployment запущен.\n'
printf 'Локальная проверка: http://127.0.0.1:8080/guacamole/\n'
printf 'После ручной настройки Caddy: https://example.invalid/guacamole/\n'
printf 'Первый вход БД-аутентификации: guacadmin / guacadmin — немедленно смени пароль.\n'
printf 'Порт 8080 привязан только к loopback; guacd 4822 и PostgreSQL не опубликованы.\n'
printf 'База находится в Docker volume postgres_data; повторный запуск не удаляет её.\n'
