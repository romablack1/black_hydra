#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOMAIN="${HYDRA_DOMAIN:-example.invalid}"

section() { printf '\n========== %s ==========\n' "$1"; }
check_cmd() {
  local name="$1"; shift
  if command -v "$name" >/dev/null 2>&1; then
    printf '[FOUND] %s: %s\n' "$name" "$(command -v "$name")"
  else
    printf '[MISSING] %s\n' "$name"
  fi
}

section "BLACK HYDRA REMOTE STACK — READ ONLY"
printf 'Project: %s\nDomain:  %s\n' "$ROOT" "$DOMAIN"
printf 'This script does not install, start, stop, or modify services.\n'

section "TOOLS"
for cmd in curl ss getent docker caddy sunshine moonlight vainfo; do check_cmd "$cmd"; done

section "DNS"
if command -v getent >/dev/null 2>&1; then
  getent ahostsv4 "$DOMAIN" | awk '!seen[$1]++ {print "IPv4: " $1}' || true
fi

section "LOCAL HTTP ENDPOINTS"
if command -v curl >/dev/null 2>&1; then
  for url in \
    "http://127.0.0.1:9090/" \
    "http://127.0.0.1:8080/guacamole/" \
    "https://${DOMAIN}/guacamole/"; do
    code="$(curl -k -sS -o /dev/null -w '%{http_code}' --connect-timeout 2 --max-time 4 "$url" 2>/dev/null || true)"
    [[ -n "$code" ]] || code="NO_RESPONSE"
    printf '%-48s %s\n' "$url" "$code"
  done
fi

section "LISTENING PORTS"
if command -v ss >/dev/null 2>&1; then
  ss -lntup 2>/dev/null | awk 'NR==1 || $0 ~ /:(443|8080|9090|47984|47989|47990|48010|47998|47999|48000|48002)([[:space:]]|$)/'
fi

section "SUNSHINE USER SERVICE"
if command -v systemctl >/dev/null 2>&1; then
  systemctl --user is-active app-dev.lizardbyte.app.Sunshine 2>/dev/null || true
  systemctl --user is-enabled app-dev.lizardbyte.app.Sunshine 2>/dev/null || true
fi

section "GUACAMOLE CONTAINERS"
if command -v docker >/dev/null 2>&1 && [[ -f "$ROOT/server/guacamole/docker-compose.yml" ]]; then
  (cd "$ROOT/server/guacamole" && docker compose ps --format 'table {{.Service}}\t{{.State}}\t{{.Publishers}}') 2>&1 || true
else
  printf '[INFO] Docker or Guacamole compose file not found.\n'
fi

section "AMD VAAPI ENCODER (OPTIONAL)"
if command -v vainfo >/dev/null 2>&1; then
  for dev in /dev/dri/renderD*; do
    [[ -e "$dev" ]] || continue
    printf '%s\n' "--- $dev ---"
    vainfo --display drm --device "$dev" 2>&1 | grep -E 'Driver version|VAProfileH264High|VAEntrypointEncSlice' | head -n 12 || true
  done
else
  printf '[INFO] vainfo is not installed. No encoder assumption is made.\n'
fi

section "DONE"
printf 'Read-only diagnostics completed. HTTP 403 can be an application auth response; check logs and the actual service mapping before changing Caddy.\n'
