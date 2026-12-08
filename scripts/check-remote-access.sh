#!/usr/bin/env bash
set -Eeuo pipefail

DOMAIN="${1:-example.invalid}"
section() { printf '\n========== %s ==========\n' "$1"; }

section "BLACK HYDRA REMOTE ACCESS PREFLIGHT"
printf 'Domain: %s\n' "$DOMAIN"

section "DNS"
if command -v getent >/dev/null 2>&1; then
  getent ahostsv4 "$DOMAIN" | awk '!seen[$1]++ {print "IPv4: " $1}' || true
else
  echo "getent not found"
fi

section "LOCAL HOST"
if command -v ss >/dev/null 2>&1; then
  ss -lntp 2>/dev/null | awk 'NR==1 || /:9090([[:space:]]|$)|:443([[:space:]]|$)/'
fi
if command -v curl >/dev/null 2>&1; then
  for url in http://127.0.0.1:9090/ https://127.0.0.1/; do
    code="$(curl -k -sS -o /dev/null -w '%{http_code}' --connect-timeout 2 --max-time 4 "$url" 2>/dev/null || true)"
    [[ -n "$code" ]] || code="NO_RESPONSE"
    printf '%-32s %s\n' "$url" "$code"
  done
fi

section "CADDY"
if command -v caddy >/dev/null 2>&1; then
  printf 'Binary: %s\n' "$(command -v caddy)"
  if command -v systemctl >/dev/null 2>&1; then
    printf 'Service: '
    systemctl is-active caddy 2>/dev/null || true
  fi
  if [[ -f /etc/caddy/Caddyfile ]]; then
    echo 'Caddyfile exists; validating without changing it:'
    sudo -n caddy validate --config /etc/caddy/Caddyfile 2>&1 || echo 'Could not validate without interactive sudo; inspect manually.'
  else
    echo 'No /etc/caddy/Caddyfile found.'
  fi
else
  echo 'Caddy binary not found. HTTPS/WSS hostname endpoint is not ready unless another reverse proxy provides it.'
fi

section "EXTERNAL HTTPS/WSS ENDPOINT"
if command -v curl >/dev/null 2>&1; then
  code="$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 6 "https://${DOMAIN}/" 2>/dev/null || true)"
  [[ -n "$code" ]] || code="NO_RESPONSE"
  printf 'https://%s/ -> %s\n' "$DOMAIN" "$code"
  echo 'An HTTP 401/403 can still mean the TLS reverse proxy reached Hydra; timeout/refused/TLS error means the public endpoint is not ready.'
fi

section "IMPORTANT"
echo 'Do not expose TCP/9090 directly to the public Internet. Use HTTPS/WSS reverse proxy on TCP/443 or a trusted private VPN.'
echo 'This script is read-only; it does not start services or change router/firewall settings.'
