#!/usr/bin/env bash
set -Eeuo pipefail
PROJECT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT"
mkdir -p reports/jobs
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$PROJECT/reports/jobs/webrtc-lifecycle-checks-$STAMP.log"
STATUS="$LOG.status"
PIDFILE="$LOG.pid"

nohup bash -c '
  PROJECT="$1"
  LOG="$2"
  STATUS="$3"
  cd "$PROJECT" || { printf "90\n" > "$STATUS"; exit 90; }
  set +e
  {
    echo "========== DART FORMAT =========="
    dart format lib/services/remote_webrtc_session.dart lib/screens/remote_tools_screen.dart test/extended/remote_webrtc_session_lifecycle_test.dart
    RC=$?
    echo "FORMAT_EXIT=$RC"
    if [ "$RC" -ne 0 ]; then exit "$RC"; fi

    echo
    echo "========== WEBRTC LIFECYCLE TEST =========="
    flutter test --no-pub --concurrency=1 test/extended/remote_webrtc_session_lifecycle_test.dart
    RC=$?
    echo "LIFECYCLE_TEST_EXIT=$RC"
    if [ "$RC" -ne 0 ]; then exit "$RC"; fi

    echo
    echo "========== REMOTE TOOLS FULL CONTRACT =========="
    flutter test --no-pub --concurrency=1 test/extended/remote_tools_screen_full_contract_test.dart
    RC=$?
    echo "REMOTE_TOOLS_FULL_EXIT=$RC"
    if [ "$RC" -ne 0 ]; then exit "$RC"; fi

    echo
    echo "========== REMOTE TOOLS CLIENT CONTRACT =========="
    flutter test --no-pub --concurrency=1 test/extended/remote_tools_screen_client_contract_test.dart
    RC=$?
    echo "REMOTE_TOOLS_CLIENT_EXIT=$RC"
    if [ "$RC" -ne 0 ]; then exit "$RC"; fi

    echo
    echo "========== ALL TARGETED CHECKS PASSED =========="
  } > "$LOG" 2>&1
  RC=$?
  printf "%s\n" "$RC" > "$STATUS"
  exit "$RC"
' _ "$PROJECT" "$LOG" "$STATUS" >/dev/null 2>&1 </dev/null &

PID=$!
printf '%s\n' "$PID" > "$PIDFILE"
echo "Проверки запущены в фоне."
echo "PID: $PID"
echo "LOG: $LOG"
echo "STATUS: $STATUS"
echo "Посмотреть: tail -n 60 '$LOG'"
