#!/usr/bin/env bash
# Regression and release gate for the BLACK HYDRA staging copy.
# Analyzer infos are recorded but do not hide real errors/warnings.
set +e
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd -P)"
EXPECTED="$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1"
if [[ "$ROOT" != "$EXPECTED" ]]; then
  echo "ERROR: проверки разрешены только в staging-каталоге: $EXPECTED" >&2
  echo "Текущий каталог: $ROOT" >&2
  exit 2
fi
if [[ ! -f "$ROOT/pubspec.yaml" ]]; then
  echo 'ERROR: pubspec.yaml не найден.' >&2
  exit 1
fi
cd "$ROOT" || exit 1
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG_DIR="$ROOT/reports/verify-next-stage-$STAMP"
mkdir -p "$LOG_DIR" || exit 1
SUMMARY="$LOG_DIR/SUMMARY.txt"
: > "$SUMMARY"
FAILURES=0

record() {
  local name="$1" result="$2" detail="$3"
  printf '%-30s %s %s\n' "$name" "$result" "$detail" | tee -a "$SUMMARY"
  if [[ "$result" == FAIL* ]]; then FAILURES=$((FAILURES + 1)); fi
}
run_strict() {
  local name="$1"; shift
  local output="$LOG_DIR/${name}.log"
  printf '\n========== %s ==========' "$name"
  printf '\nКоманда:'; printf ' %q' "$@"; printf '\n'
  "$@" > "$output" 2>&1
  local rc=$?
  printf '%s\n' "$rc" > "$LOG_DIR/${name}.exit"
  if [[ $rc -eq 0 ]]; then record "$name" PASS '(exit 0)'; else record "$name" FAIL "(exit $rc)"; fi
  tail -n 25 "$output"
}
run_analyze() {
  local name="$1" target="$2"
  local output="$LOG_DIR/${name}.log"
  printf '\n========== %s ==========' "$name"
  flutter analyze --no-pub "$target" > "$output" 2>&1
  local rc=$?
  printf '%s\n' "$rc" > "$LOG_DIR/${name}.exit"
  local errors warnings infos summary_line
  errors="$(grep -Ec 'error •| error - ' "$output")"; [[ "$errors" =~ ^[0-9]+$ ]] || errors=0
  warnings="$(grep -Ec 'warning •| warning - ' "$output")"; [[ "$warnings" =~ ^[0-9]+$ ]] || warnings=0
  infos="$(grep -Ec 'info •| info - ' "$output")"; [[ "$infos" =~ ^[0-9]+$ ]] || infos=0
  summary_line="errors=$errors warnings=$warnings infos=$infos flutter_exit=$rc"
  if [[ "$errors" -eq 0 && "$warnings" -eq 0 ]] && grep -Eq 'issues found|No issues found|No issues' "$output"; then
    record "$name" PASS "$summary_line (infos are non-fatal)"
  else
    record "$name" FAIL "$summary_line"
  fi
  grep -E 'error •|warning •|issues found|No issues found|No issues' "$output" | tail -n 35
}

if ! command -v flutter >/dev/null 2>&1 || ! command -v dart >/dev/null 2>&1; then
  echo 'ERROR: Flutter/Dart SDK отсутствует.' >&2
  exit 127
fi

run_strict flutter_version flutter --version
run_strict dart_version dart --version

# Formatter can touch many active source files. It creates a separate rollback first.
run_strict format_active_sources bash scripts/format-active-sources.sh
run_strict pub_get flutter pub get

# Check server scripts and the Compose file without starting services or changing Caddy.
SHELL_LOG="$LOG_DIR/guacamole_shell_syntax.log"
: > "$SHELL_LOG"
SHELL_FAIL=0
for script in server/guacamole/scripts/*.sh; do
  [[ -f "$script" ]] || continue
  bash -n "$script" >> "$SHELL_LOG" 2>&1
  rc=$?
  printf '%s: %s\n' "$script" "$rc" >> "$SHELL_LOG"
  [[ $rc -eq 0 ]] || SHELL_FAIL=1
done
if [[ -f scripts/krdp-status.sh ]]; then
  bash -n scripts/krdp-status.sh >> "$SHELL_LOG" 2>&1
  rc=$?
  printf '%s: %s\n' scripts/krdp-status.sh "$rc" >> "$SHELL_LOG"
  [[ $rc -eq 0 ]] || SHELL_FAIL=1
fi
if [[ $SHELL_FAIL -eq 0 ]]; then record guacamole_shell_syntax PASS '(Guacamole/KRDP scripts bash -n; no services started)'; else record guacamole_shell_syntax FAIL '(see log)'; fi

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  docker compose --env-file server/guacamole/.env.example -f server/guacamole/docker-compose.yml config --quiet > "$LOG_DIR/guacamole_compose_config.log" 2>&1
  rc=$?
  if [[ $rc -eq 0 ]]; then record guacamole_compose_config PASS '(compose config only; no deployment)'; else record guacamole_compose_config FAIL "(exit $rc; see log)"; fi
else
  record guacamole_compose_config SKIP '(Docker Compose не установлен)'
fi

run_strict format_check dart format --output=none --set-exit-if-changed lib test
run_strict flutter_tests flutter test --no-pub --concurrency=1
run_analyze flutter_analyze_lib lib/
run_analyze flutter_analyze_test test/
run_strict diff_check git diff --check
run_strict android_apk_release flutter build apk --release --no-pub
run_strict linux_release flutter build linux --release --no-pub

printf '\n========== SUMMARY ==========\n'
cat "$SUMMARY"
printf '\nПолные логи: %s\n' "$LOG_DIR"
printf 'Эта проверка не устанавливает APK, не запускает приложение и не проверяет физические устройства/внешние сервисы.\n'
if [[ $FAILURES -gt 0 ]]; then
  echo "Проверок с ошибками: $FAILURES" >&2
  exit 1
fi
echo 'PASS: все автоматически выполняемые проверки завершились успешно.'
