#!/usr/bin/env bash
# Detached, logged validation + Linux/Android release build.
set -u

SCRIPT="$(readlink -f "$0")"
PROJECT="$(git -C "$(dirname "$SCRIPT")/.." rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$PROJECT" ]]; then
  echo "[ERROR] Не найден Git root. Запусти скрипт из копии BLACK HYDRA."
  exit 2
fi

JOB_DIR="$HOME/BLACK_HYDRA_MERGE_WORK/JOBS"
mkdir -p "$JOB_DIR"
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$JOB_DIR/BLACK_HYDRA_LINUX_ANDROID_${STAMP}.log"
STATUS="$LOG.status"
PIDFILE="$LOG.pid"

if [[ "${1:-}" != "--worker" ]]; then
  nohup bash "$SCRIPT" --worker "$PROJECT" "$LOG" "$STATUS" \
    >/dev/null 2>&1 </dev/null &
  PID=$!
  printf '%s\n' "$PID" > "$PIDFILE"
  printf 'Запущен фоновый job.\nPID: %s\nLOG: %s\nSTATUS: %s\n' "$PID" "$LOG" "$STATUS"
  printf 'Статус: bash "%s/scripts/status-release-job.sh"\n' "$PROJECT"
  exit 0
fi

PROJECT="${2:?project path missing}"
LOG="${3:?log path missing}"
STATUS="${4:?status path missing}"
mkdir -p "$(dirname "$LOG")"
: > "$LOG"
rm -f "$STATUS"
cd "$PROJECT" || { echo 90 > "$STATUS"; exit 90; }

FAILURES=0
step() {
  local name="$1"; shift
  {
    echo
    echo "========== $name =========="
    printf 'Command:'; printf ' %q' "$@"; echo
  } >> "$LOG"
  "$@" >> "$LOG" 2>&1
  local rc=$?
  if [[ $rc -eq 0 ]]; then
    echo "RESULT: PASS (exit $rc)" | tee -a "$LOG"
  else
    echo "RESULT: FAIL (exit $rc)" | tee -a "$LOG"
    FAILURES=$((FAILURES + 1))
  fi
  return 0
}

step "FLUTTER VERSION" flutter --version
step "DART VERSION" dart --version
step "DEPENDENCIES" flutter pub get
step "FORMAT CHECK (read-only)" dart format --output=none --set-exit-if-changed lib test
step "FULL REGRESSION TESTS" flutter test --no-pub --concurrency=1

{
  echo
  echo "========== FLUTTER ANALYZE =========="
} >> "$LOG"
flutter analyze --no-pub >> "$LOG" 2>&1
ANALYZE_RC=$?
ERROR_COUNT="$(grep -Ec 'error •' "$LOG" || true)"
WARNING_COUNT="$(grep -Ec 'warning •' "$LOG" || true)"
if [[ "${ERROR_COUNT:-0}" -eq 0 && "${WARNING_COUNT:-0}" -eq 0 ]]; then
  echo "RESULT: PASS (errors=0 warnings=0; infos may be non-fatal; flutter exit=$ANALYZE_RC)" | tee -a "$LOG"
else
  echo "RESULT: FAIL (errors=$ERROR_COUNT warnings=$WARNING_COUNT; flutter exit=$ANALYZE_RC)" | tee -a "$LOG"
  FAILURES=$((FAILURES + 1))
fi

step "GIT DIFF CHECK" git diff --check

if [[ $FAILURES -eq 0 ]]; then
  step "LINUX RELEASE BUILD" flutter build linux --release --no-pub
  step "ANDROID RELEASE APK BUILD" flutter build apk --release --no-pub
else
  echo "\n[SKIP] Сборки пропущены: есть ошибки проверки выше." | tee -a "$LOG"
fi

VERSION="$(sed -n 's/^Version:[[:space:]]*//p' VERSION.txt 2>/dev/null | head -n 1)"
if [[ -z "$VERSION" ]]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml | head -n 1 | tr -d '"' | tr -d "'")"
fi
RELEASE="$HOME/BLACK_HYDRA_RELEASES/${VERSION:-unknown-version}"

if [[ $FAILURES -eq 0 ]] && [[ -x build/linux/x64/release/bundle/black_hydra ]] && [[ -s build/app/outputs/flutter-apk/app-release.apk ]]; then
  mkdir -p "$RELEASE"
  tar -C build/linux/x64/release -czf \
    "$RELEASE/black_hydra-${VERSION}-linux-x64.tar.gz" bundle
  cp build/app/outputs/flutter-apk/app-release.apk \
    "$RELEASE/black_hydra-${VERSION}-android.apk"
  (
    cd "$RELEASE" || exit 1
    sha256sum "black_hydra-${VERSION}-linux-x64.tar.gz" \
      "black_hydra-${VERSION}-android.apk" > SHA256SUMS
  )
  {
    echo
    echo "========== RELEASE ARTIFACTS =========="
    ls -lh "$RELEASE"
    cat "$RELEASE/SHA256SUMS"
  } >> "$LOG"
else
  FAILURES=$((FAILURES + 1))
  echo "\n[FAIL] Не удалось подтвердить наличие обеих release-сборок." >> "$LOG"
fi

{
  echo
  echo "========== FINAL RESULT =========="
  echo "Failures: $FAILURES"
  echo "Release directory: $RELEASE"
  echo "Log: $LOG"
} >> "$LOG"

printf '%s\n' "$FAILURES" > "$STATUS"
exit "$FAILURES"
