#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER="${FLUTTER_BIN:-$HOME/dev/flutter/bin/flutter}"
DART="${DART_BIN:-$HOME/dev/flutter/bin/dart}"

if [[ ! -x "$FLUTTER" ]]; then FLUTTER="$(command -v flutter || true)"; fi
if [[ -z "$FLUTTER" || ! -x "$FLUTTER" ]]; then
  echo "Flutter не найден. Укажи FLUTTER_BIN=/путь/к/flutter/bin/flutter" >&2
  exit 1
fi
if [[ ! -x "$DART" ]]; then DART="$(dirname "$FLUTTER")/dart"; fi
if [[ ! -x "$DART" ]]; then
  echo "Dart не найден рядом с Flutter: $DART" >&2
  exit 1
fi

cd "$ROOT"
printf '\n========== DEPENDENCIES ==========\n'
"$FLUTTER" pub get

printf '\n========== ANALYZE ==========\n'
"$FLUTTER" analyze lib test

printf '\n========== FORMAT PATCHED DART ==========\n'
"$DART" format lib/services/host_server.dart lib/services/host_server_helpers.dart test/extended/host_server_preview_lifecycle_test.dart

printf '\n========== TARGETED TESTS ==========\n'
"$FLUTTER" test test/extended/host_server_preview_lifecycle_test.dart
"$FLUTTER" test test/extended/android_webrtc_permissions_contract_test.dart

printf '\n========== ANDROID RELEASE APK ==========\n'
"$FLUTTER" build apk --release

printf '\n========== LINUX RELEASE BUNDLE ==========\n'
"$FLUTTER" build linux --release

printf '\n========== OUTPUTS ==========\n'
ls -lh build/app/outputs/flutter-apk/app-release.apk build/linux/x64/release/bundle/black_hydra
printf '\nAndroid APK: %s\n' "$ROOT/build/app/outputs/flutter-apk/app-release.apk"
printf 'Linux bundle: %s\n' "$ROOT/build/linux/x64/release/bundle"
printf '\nBuilds completed. Device/network end-to-end testing is still required.\n'
