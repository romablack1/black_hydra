#!/usr/bin/env bash
set -euo pipefail
JOB_DIR="$HOME/BLACK_HYDRA_MERGE_WORK/JOBS"
LOG="${1:-}"
if [[ -z "$LOG" ]]; then
  LOG="$(find "$JOB_DIR" -maxdepth 1 -type f -name 'BLACK_HYDRA_LINUX_ANDROID_*.log' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2-)"
fi
if [[ -z "$LOG" || ! -f "$LOG" ]]; then
  echo "Лог фоновой сборки не найден: $JOB_DIR"
  exit 2
fi
STATUS="$LOG.status"
PIDFILE="$LOG.pid"
echo "LOG: $LOG"
if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "PROCESS: running (PID $(cat "$PIDFILE"))"
elif [[ -f "$STATUS" ]]; then
  echo "PROCESS: finished; exit code $(cat "$STATUS")"
else
  echo "PROCESS: stopped or interrupted; status file missing"
fi
echo
echo "========== LAST 70 LINES =========="
tail -n 70 "$LOG"
