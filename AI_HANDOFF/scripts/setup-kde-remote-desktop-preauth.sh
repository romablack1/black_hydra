#!/usr/bin/env bash
# Explicit per-user KDE portal pre-authorization for BLACK HYDRA EIS input.
# This does not disable KWin's separate zkde_screencast_unstable_v1 permission.
set -Eeuo pipefail

APP_ID="com.blackhydra.black_hydra"
TABLE="kde-authorized"
TYPE="remote-desktop"
MODE="${1:-grant}"

if [[ "$MODE" != "grant" && "$MODE" != "revoke" ]]; then
  echo "Usage: $0 [grant|revoke]" >&2
  exit 2
fi

if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
  echo "ERROR: Run this from the logged-in KDE user session (no DBUS_SESSION_BUS_ADDRESS)." >&2
  exit 3
fi

if ! command -v flatpak >/dev/null 2>&1; then
  echo "ERROR: flatpak CLI is required to manage the XDG Portal permission store." >&2
  exit 4
fi

# Require the KDE-specific table to exist. Do not create a broad/empty app_id entry.
if ! flatpak permission-show "$TABLE" >/dev/null 2>&1; then
  echo "ERROR: KDE permission table '$TABLE' is unavailable." >&2
  echo "Requires KDE Plasma 6.3+ with the KDE XDG portal pre-authorization feature." >&2
  exit 5
fi

VALUE=yes
if [[ "$MODE" == "revoke" ]]; then VALUE=no; fi

echo "App ID: $APP_ID"
echo "Permission table: $TABLE / $TYPE"
echo "Requested value: $VALUE"
flatpak permission-set "$TABLE" "$TYPE" "$APP_ID" "$VALUE"

echo
echo "Current KDE permission entries:"
flatpak permission-show "$TABLE"

if [[ "$MODE" == "grant" ]]; then
  echo
echo "BLACK HYDRA RemoteDesktop pre-authorization set for this app ID only."
  echo "This grants persistent remote input access through the KDE RemoteDesktop portal."
  echo "It does not grant KWin Screencast; that uses the separate .desktop interface key."
else
  echo
echo "BLACK HYDRA RemoteDesktop pre-authorization set to 'no'."
fi
