# Caddy: BLACK HYDRA HOST + Guacamole

Этот файл — пример маршрутизации для домашнего узла, где Caddy уже завершает HTTPS на `example.invalid`.

## Целевая схема

- `https://example.invalid/` и все собственные API/WebSocket BLACK HYDRA → `127.0.0.1:9090`.
- `https://example.invalid/guacamole/` → Guacamole Web на `127.0.0.1:8080`.
- Guacamole Web самостоятельно соединяется с `guacd`; `guacd` соединяется с KRDP/RDP внутри доверенной домашней сети.

## Пример Caddyfile

Перед применением сначала убедись, что Guacamole действительно запущен и отвечает локально на `127.0.0.1:8080/guacamole/`. Не заменяй рабочий Caddyfile вслепую: сохрани копию и проверь конфигурацию через `caddy validate`.

```caddyfile
example.invalid {
    @guacamole path /guacamole /guacamole/*

    handle @guacamole {
        reverse_proxy 127.0.0.1:8080
    }

    handle {
        reverse_proxy 127.0.0.1:9090
    }
}
```

Caddy `reverse_proxy` автоматически поддерживает WebSocket Upgrade. Не используй `handle_path` для `/guacamole/`, если внутренний Guacamole развернут именно на стандартном пути `/guacamole/`: `handle_path` удаляет совпавший префикс.

## Безопасный порядок проверки

1. `bash scripts/health.sh` в каталоге `server/guacamole/` (read-only checks).
2. Дополнительно `docker compose ps` в каталоге серверного комплекта.
3. Проверить локальный Guacamole Web: `curl -I http://127.0.0.1:8080/guacamole/`.
4. Проверить собственный HOST: `curl -I http://127.0.0.1:9090/` (ответ может быть панелью или авторизационным отказом — важно, что слушатель существует).
5. Сохранить резервную копию Caddyfile.
6. Внести отдельный `handle @guacamole` и сохранить fallback `handle` на 9090.
7. `sudo caddy validate --config /etc/caddy/Caddyfile`.
8. Только после успешной валидации выполнить `sudo systemctl reload caddy`.
9. Проверить `https://example.invalid/guacamole/` и отдельно основной API/WebSocket BLACK HYDRA.

## Что не выставлять в Интернет

Не публикуй напрямую `9090`, `8080`, `4822` (guacd), `3389` (RDP/KRDP), PostgreSQL и панель Sunshine `47990`. Внешней точкой входа остаётся Caddy HTTPS на 443. Внутренние backend-порты должны слушать loopback или закрытую Docker-сеть.

## Порты и локальные сервисы пользователя

В текущей конфигурации `8088` занят SearXNG. Серверный портал из отдельного старого комплекта Guacamole тоже описывался с локальным `8088`; эти два сервиса нельзя запускать на одном и том же адресе/порту. Порт веб-приложения Guacamole `8080` — другой сервис. Перед запуском старого комплекта проверь его Compose port mapping и измени локальный порт портала, если он конфликтует.

Этот документ не меняет Caddy, Docker, firewall или проброс портов автоматически.
