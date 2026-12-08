#!/usr/bin/env bash
# Exclude generated reports from GitHub without deleting local copies.
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "[ERROR] Запусти из Git-репозитория BLACK HYDRA."
  exit 2
}
cd "$ROOT"
STAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP="$HOME/BLACK_HYDRA_MERGE_WORK/ROLLBACKS/CLEANUP_GIT_ARTIFACTS_$STAMP"
mkdir -p "$BACKUP"

cp -a .gitignore "$BACKUP/gitignore.before" 2>/dev/null || :
git bundle create "$BACKUP/repository.bundle" --all
git diff --binary HEAD > "$BACKUP/worktree-tracked.patch"
git status --short --branch > "$BACKUP/git-status.before.txt"

python3 - <<'PY'
from pathlib import Path
p = Path('.gitignore')
old = p.read_text(encoding='utf-8') if p.exists() else ''
rules = [
    '',
    '# BLACK HYDRA local build and audit outputs (keep locally, do not publish)',
    '/build/',
    '/.dart_tool/',
    '/.flutter-plugins',
    '/.flutter-plugins-dependencies',
    '/.packages',
    '/coverage/',
    '/audit_reports/',
    '/reports/',
    '/SOURCES_DART.txt',
    '/SOURCES_IOS.txt',
    '/SOURCES_KOTLIN.txt',
    '/ANDROID_HOST_SOURCES_FULL.txt',
    '/FILE_TRANSFER_SOURCES_FULL.txt',
    '/PROJECT_FILES.txt',
    '/SOURCE_EXPORTS/',
    '# Local credentials and signing material',
    '/server/guacamole/.env',
    '/android/key.properties',
    '*.jks',
    '*.keystore',
]
with p.open('a', encoding='utf-8') as f:
    for rule in rules:
        if rule and rule not in old:
            f.write(rule + '\n')
print('[OK] .gitignore дополнен точечными правилами.')
PY

# Remove generated files from the index if they were tracked; keep working copies.
git rm -r --cached --ignore-unmatch \
  audit_reports coverage \
  SOURCES_DART.txt SOURCES_IOS.txt SOURCES_KOTLIN.txt \
  ANDROID_HOST_SOURCES_FULL.txt FILE_TRANSFER_SOURCES_FULL.txt \
  PROJECT_FILES.txt SOURCE_EXPORTS >/dev/null || true

echo
echo "[OK] Локальные файлы не удалены."
echo "[BACKUP] $BACKUP"
echo
echo "========== GIT STATUS =========="
git status --short --branch
echo
echo "Проверь staged deletions: генерируемые файлы удаляются только из Git-индекса."
echo "Никакой commit или push не выполнялся."
