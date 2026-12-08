#!/usr/bin/env bash
# Build every BLACK HYDRA target supported by the current host OS.
# For all five targets in one run, use .github/workflows/build-all-platforms.yml.
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
VERIFY=0
if (($#)); then
  case "$1" in
    --verify) VERIFY=1 ;;
    -h|--help) echo "Usage: bash scripts/build-all-platforms.sh [--verify]"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
fi

HOST=$(uname -s)
case "$HOST" in
  Linux*) TARGETS="linux android" ;;
  Darwin*)
    TARGETS="macos android"
    if [[ -d ios/Runner.xcodeproj ]]; then TARGETS="$TARGETS ios"; fi
    ;;
  MINGW*|MSYS*|CYGWIN*)
    echo 'Run .\scripts\build-all-windows.ps1 from PowerShell.'
    exit 2
    ;;
  *) echo "Unsupported build host: $HOST" >&2; exit 2 ;;
esac

FLUTTER_BIN=$(printenv FLUTTER_BIN || true)
[[ -x "$FLUTTER_BIN" ]] || FLUTTER_BIN="$HOME/dev/flutter/bin/flutter"
[[ -x "$FLUTTER_BIN" ]] || FLUTTER_BIN=$(command -v flutter || true)
DART_BIN=$(printenv DART_BIN || true)
[[ -x "$DART_BIN" ]] || DART_BIN="$(dirname "$FLUTTER_BIN")/dart"
[[ -x "$DART_BIN" ]] || DART_BIN=$(command -v dart || true)
[[ -n "$FLUTTER_BIN" && -x "$FLUTTER_BIN" ]] || { echo "Flutter not found. Set FLUTTER_BIN or add Flutter to PATH." >&2; exit 1; }
[[ -n "$DART_BIN" && -x "$DART_BIN" ]] || { echo "Dart not found. Set DART_BIN or add Dart to PATH." >&2; exit 1; }

VERSION=$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml | head -n 1 | tr -d '"' | tr -d "'")
[[ -n "$VERSION" ]] || { echo "Cannot read version from pubspec.yaml." >&2; exit 1; }
OUT="$ROOT/dist/BLACK_HYDRA_$VERSION"
mkdir -p "$OUT"

if [[ "$HOST" == Linux* ]]; then
  command -v pkg-config >/dev/null || { echo "pkg-config missing." >&2; exit 1; }
  pkg-config --exists gtk+-3.0 gio-unix-2.0 libei-1.0 || {
    echo "Missing Linux development packages. CachyOS: sudo pacman -S --needed clang cmake ninja pkgconf gtk3 glib2 libei pipewire libpulse wayland" >&2
    exit 1
  }
  pkg-config --exists libpipewire-0.3 || echo "[WARN] libpipewire dev files missing; native KWin/PipeWire backend may be disabled." >&2
fi
if [[ "$HOST" == Darwin* ]]; then
  command -v xcodebuild >/dev/null || { echo "Xcode is required for Apple builds." >&2; exit 1; }
fi

run() {
  printf '\n========== %s ==========\n' "$1"
  shift
  "$@"
}

run "Flutter dependencies" "$FLUTTER_BIN" pub get
if (( VERIFY )); then
  run "Flutter analyze" "$FLUTTER_BIN" analyze --no-fatal-infos
  run "Full tests" "$FLUTTER_BIN" test --no-pub --concurrency=1
fi

case " $TARGETS " in
  *" linux "*)
    run "Linux x64 release" "$FLUTTER_BIN" build linux --release --no-pub
    test -x build/linux/x64/release/bundle/black_hydra
    tar -C build/linux/x64/release -czf "$OUT/BLACK_HYDRA_${VERSION}_linux_x64.tar.gz" bundle
    ;;
esac
case " $TARGETS " in
  *" android "*)
    run "Android APK" "$FLUTTER_BIN" build apk --release --no-pub
    run "Android App Bundle" "$FLUTTER_BIN" build appbundle --release --no-pub
    install -m 0644 build/app/outputs/flutter-apk/app-release.apk "$OUT/BLACK_HYDRA_${VERSION}_android.apk"
    install -m 0644 build/app/outputs/bundle/release/app-release.aab "$OUT/BLACK_HYDRA_${VERSION}_android.aab"
    ;;
esac
case " $TARGETS " in
  *" macos "*)
    run "macOS release" "$FLUTTER_BIN" build macos --release --no-pub
    RELEASE_DIR="build/macos/Build/Products/Release"
    APP="$(find "$RELEASE_DIR" -maxdepth 1 -type d -name '*.app' -print -quit)"
    if [[ -z "$APP" ]]; then
      echo "macOS .app bundle not found in $RELEASE_DIR" >&2
      find "$RELEASE_DIR" -maxdepth 2 -print || true
      exit 1
    fi
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/BLACK_HYDRA_${VERSION}_macos_unsigned.zip"
    ;;
esac
case " $TARGETS " in
  *" ios "*)
    run "iOS unsigned release" "$FLUTTER_BIN" build ios --release --no-codesign --no-pub
    APP="build/ios/iphoneos/Runner.app"
    if [[ ! -d "$APP" ]]; then
      echo "iOS Runner.app bundle not found: $APP" >&2
      find build/ios -maxdepth 4 -print || true
      exit 1
    fi
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/BLACK_HYDRA_${VERSION}_ios_unsigned_app.zip"
    ;;
esac

ARTIFACTS=()
for FILE in "$OUT"/*.apk "$OUT"/*.aab "$OUT"/*.tar.gz "$OUT"/*.zip "$OUT"/*.ipa; do
  [[ -f "$FILE" ]] && ARTIFACTS+=("$(basename "$FILE")")
done
if ((${#ARTIFACTS[@]})); then
  if command -v sha256sum >/dev/null; then
    (cd "$OUT" && sha256sum "${ARTIFACTS[@]}" > SHA256SUMS)
  elif command -v shasum >/dev/null; then
    (cd "$OUT" && shasum -a 256 "${ARTIFACTS[@]}" > SHA256SUMS)
  fi
fi

printf '\nBuild artifacts:\n'
ls -lh "$OUT"
echo "Only targets supported by this host were built."
echo "Use GitHub Actions to build Linux, Android, Windows, macOS and iOS in one run."