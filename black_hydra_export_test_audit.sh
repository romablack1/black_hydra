#!/usr/bin/env bash
set -Eeuo pipefail

# Read-only project audit exporter for BLACK HYDRA.
# It does not modify source files, Git refs, branches, commits or stashes.
# It creates one audit directory under audit_reports/test_blueprint/.

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ОШИБКА: запусти скрипт изнутри Git-репозитория BLACK HYDRA." >&2
  exit 2
}
cd "$ROOT"

STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$ROOT/audit_reports/test_blueprint/$STAMP"
mkdir -p "$OUT"

section() {
  printf '\n\n========== %s ==========\n' "$1"
}

{
  echo "BLACK HYDRA — LOCAL TEST AUDIT SNAPSHOT"
  echo "Created: $(date --iso-8601=seconds 2>/dev/null || date)"
  echo "Root: $ROOT"
  echo ""
  section "GIT STATE"
  git --version
  git status --short --branch
  echo ""
  echo "HEAD:"
  git log -1 --format='%H%n%P%n%ad%n%s' --date=iso-strict
  echo ""
  echo "Recent history:"
  git log -20 --oneline --decorate --all
  echo ""
  echo "Upstream:"
  git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || echo "(upstream не настроен)"
  echo ""
  echo "Tracked diff summary (working tree vs HEAD):"
  git diff HEAD --stat || true
  echo ""
  echo "Staged diff summary:"
  git diff --cached --stat || true

  section "TOOLCHAIN"
  flutter --version 2>&1 || true
  dart --version 2>&1 || true
  python3 --version 2>&1 || true
  git status --porcelain=v1 -uall

  section "PROJECT AND TEST INVENTORY"
  for dir in lib test android linux windows macos ios platform_templates scripts tool docs .github; do
    if [[ -d "$dir" ]]; then
      echo "--- $dir ---"
      find "$dir" -type f \
        ! -path '*/.dart_tool/*' \
        ! -path '*/build/*' \
        ! -path '*/.gradle/*' \
        ! -name '*.bak' \
        ! -name '*.orig' \
        ! -name '*.rej' \
        -printf '%p\n' | sort
    fi
  done

  section "FLUTTER TEST FILES"
  if [[ -d test ]]; then
    find test -type f -name '*_test.dart' -print | sort
    echo ""
    printf 'Test-file count: '
    find test -type f -name '*_test.dart' | wc -l
    echo ""
    echo "Test declarations (quick inventory):"
    grep -RniE '^\s*(test|testWidgets|group)\s*\(' test \
      --include='*.dart' 2>/dev/null || true
  fi

  section "PLATFORM AND BUILD CONFIG"
  for file in pubspec.yaml pubspec.lock analysis_options.yaml \
              android/app/build.gradle.kts android/build.gradle.kts \
              android/settings.gradle.kts android/gradle.properties \
              linux/CMakeLists.txt windows/CMakeLists.txt \
              macos/Podfile .gitignore; do
    if [[ -f "$file" ]]; then
      echo "--- $file ---"
      sed -n '1,240p' "$file"
    fi
  done

  section "CI WORKFLOWS"
  if [[ -d .github/workflows ]]; then
    find .github/workflows -maxdepth 2 -type f -print | sort
    grep -RniE 'flutter test|flutter analyze|windows-latest|macos-latest|ubuntu-latest|gradle' \
      .github/workflows 2>/dev/null || true
  else
    echo "Каталог .github/workflows отсутствует."
  fi

  section "CURRENT COVERAGE FILES"
  if [[ -f coverage/lcov.info ]]; then
    echo "coverage/lcov.info exists"
    wc -l coverage/lcov.info
  else
    echo "coverage/lcov.info отсутствует."
  fi

  section "RECENT TEST RUN RESULTS"
  if [[ -d audit_reports/test_runs ]]; then
    find audit_reports/test_runs -mindepth 2 -maxdepth 2 -name RESULT.txt -print | sort | tail -n 8 |
      while IFS= read -r result; do
        echo "--- $result ---"
        cat "$result"
      done
  else
    echo "audit_reports/test_runs отсутствует."
  fi
} > "$OUT/audit-report.txt" 2>&1

# Generate precise LCOV gaps plus small source snippets, without dumping whole files.
python3 - "$ROOT" "$OUT/coverage-gaps.txt" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
out = Path(sys.argv[2])
lcov = root / "coverage/lcov.info"

if not lcov.is_file():
    out.write_text("coverage/lcov.info отсутствует.\n", encoding="utf-8")
    raise SystemExit(0)

records = {}
current = None
for row in lcov.read_text(encoding="utf-8", errors="replace").splitlines():
    if row.startswith("SF:"):
        raw = row[3:]
        p = Path(raw)
        if p.is_absolute():
            try:
                p = p.resolve().relative_to(root.resolve())
            except ValueError:
                pass
        current = p.as_posix()
        records.setdefault(current, {})
    elif current and row.startswith("DA:"):
        fields = row[3:].split(",")
        if len(fields) >= 2:
            try:
                line, hits = int(fields[0]), int(fields[1])
            except ValueError:
                continue
            records[current][line] = max(records[current].get(line, 0), hits)

def ranges(nums):
    if not nums:
        return "-"
    result = []
    start = prev = nums[0]
    for value in nums[1:]:
        if value == prev + 1:
            prev = value
        else:
            result.append(str(start) if start == prev else f"{start}-{prev}")
            start = prev = value
    result.append(str(start) if start == prev else f"{start}-{prev}")
    return ", ".join(result)

lines = ["BLACK HYDRA — LCOV UNCOVERED LINE AUDIT", ""]
summary = []
for name, data in records.items():
    total = len(data)
    if not total:
        continue
    covered = sum(v > 0 for v in data.values())
    missed = sorted(k for k, v in data.items() if v == 0)
    summary.append((covered / total if total else 0, name, covered, total, missed))

summary.sort(key=lambda x: (x[0], x[1]))
for ratio, name, covered, total, missed in summary:
    lines.append(f"{name}: {covered}/{total} ({ratio * 100:.2f}%), missing={len(missed)}")
    if not missed:
        continue
    lines.append(f"  Lines: {ranges(missed)}")
    source_path = root / name
    if source_path.is_file():
        source = source_path.read_text(encoding="utf-8", errors="replace").splitlines()
        # Show at most 12 contexts per file; remaining missed lines stay listed above.
        for number in missed[:12]:
            lines.append(f"  --- line {number} ---")
            lo, hi = max(1, number - 1), min(len(source), number + 1)
            for index in range(lo, hi + 1):
                lines.append(f"  {index:5}: {source[index - 1]}")
    if len(missed) > 12:
        lines.append(f"  (показаны первые 12 контекстов из {len(missed)} непокрытых строк)")
    lines.append("")

out.write_text("\n".join(lines) + "\n", encoding="utf-8")
PY

# Archive current source, tests and build configuration (including untracked files).
# Common local credentials, build products, caches, Git internals and old audit logs are excluded.
INCLUDE=()
for item in lib test android linux windows macos ios platform_templates scripts tool docs .github \
            pubspec.yaml pubspec.lock analysis_options.yaml .gitignore Makefile; do
  [[ -e "$item" ]] && INCLUDE+=("$item")
done

if [[ ${#INCLUDE[@]} -eq 0 ]]; then
  echo "ОШИБКА: не найдены каталоги исходников для архива." >&2
  exit 3
fi

tar -czf "$OUT/project-source-snapshot.tar.gz" \
  --exclude='.git' \
  --exclude='.dart_tool' \
  --exclude='build' \
  --exclude='.gradle' \
  --exclude='.idea' \
  --exclude='.vscode' \
  --exclude='coverage' \
  --exclude='audit_reports' \
  --exclude='.env*' \
  --exclude='*.env' \
  --exclude='key.properties' \
  --exclude='local.properties' \
  --exclude='*.jks' \
  --exclude='*.keystore' \
  --exclude='*.p12' \
  --exclude='*.pfx' \
  --exclude='*.pem' \
  --exclude='*.mobileprovision' \
  --exclude='*.p8' \
  --exclude='*.bak' \
  --exclude='*.orig' \
  --exclude='*.rej' \
  "${INCLUDE[@]}"

if [[ -f coverage/lcov.info ]]; then
  cp coverage/lcov.info "$OUT/lcov.info"
fi

(
  cd "$OUT"
  sha256sum audit-report.txt coverage-gaps.txt project-source-snapshot.tar.gz
  if [[ -f lcov.info ]]; then
    sha256sum lcov.info
  fi
) > "$OUT/SHA256SUMS.txt"

cat <<EOF

BLACK HYDRA — снимок для анализа тестового покрытия создан.
Папка: $OUT

Файлы:
  audit-report.txt             Git, ветка, история, тесты, toolchain и конфигурация
  coverage-gaps.txt            Непокрытые строки LCOV и контекст исходников
  project-source-snapshot.tar.gz Текущие исходники и тесты, включая незакоммиченные/untracked файлы
  lcov.info                     Текущий LCOV (если был)
  SHA256SUMS.txt                Контрольные суммы экспортированных файлов

Скрипт не коммитил, не пушил, не переключал ветки и не удалял stash.
Перед отправкой архива проверь, что в исходниках нет секретов/паролей.
EOF
