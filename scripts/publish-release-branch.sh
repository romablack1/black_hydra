#!/usr/bin/env bash
# Interactive, backup-first publish of the current worktree to a release branch.
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "[ERROR] Запусти из Git-репозитория BLACK HYDRA."
  exit 2
}
cd "$ROOT"
VERSION="$(sed -n 's/^Version: *//p' VERSION.txt 2>/dev/null | head -n 1)"
if [[ -z "$VERSION" ]]; then
  VERSION="$(sed -n 's/^version: *//p' pubspec.yaml | head -n 1 | tr -d '\"' | tr -d "'")"
fi
VERSION="${VERSION:-1.2.4+29}"
STAMP="$(date +%Y%m%d_%H%M%S)"
BRANCH="release/${VERSION}-${STAMP}"
BACKUP="$HOME/BLACK_HYDRA_MERGE_WORK/ROLLBACKS/GITHUB_PUBLISH_$STAMP"
mkdir -p "$BACKUP"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "[INFO] Рабочее дерево содержит изменения — сохраняю резервную копию."
else
  echo "[INFO] Рабочее дерево чистое."
fi

git bundle create "$BACKUP/repository.bundle" --all
git diff --binary HEAD > "$BACKUP/worktree-tracked.patch"
tar -C "$ROOT" \
  --exclude='./.git' --exclude='./build' --exclude='./.dart_tool' \
  --exclude='./.flutter-plugins' --exclude='./.flutter-plugins-dependencies' \
  -czf "$BACKUP/worktree-with-untracked.tar.gz" .
git status --short --branch > "$BACKUP/status.before.txt"

# Fetch updates for visibility only; do not rebase or reset the user's tree.
git fetch origin
CURRENT_BRANCH="$(git branch --show-current)"
if [[ -z "$CURRENT_BRANCH" ]]; then
  echo "[ERROR] Detached HEAD — остановка без переключения."
  exit 3
fi
if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
  echo "[ERROR] Ветка уже существует: $BRANCH"
  exit 4
fi

git switch -c "$BRANCH"

git add -A
git diff --cached --check

echo
echo "========== BRANCH =========="
echo "$BRANCH (created from $CURRENT_BRANCH / current HEAD)"
echo
echo "========== STAGED STAT =========="
git diff --cached --stat
echo
echo "========== STAGED FILES =========="
git diff --cached --name-status
echo
echo "========== LOCAL ADDRESS CHECK =========="
if git diff --cached --no-ext-diff | grep -Ein 'echips-hydra\.ddns\.net|94\.19\.215\.158'; then
  echo "[STOP] Найден персональный DDNS hostname/IP в staged diff. Удали его из публикуемых файлов и повтори."
  exit 5
else
  echo "[OK] Известный домашний DDNS hostname/IP не найден в staged diff."
fi

echo
echo "Резервная копия: $BACKUP"
echo "Проверь весь staged diff, особенно конфиги, тестовые данные и секреты."
read -r -p "Для commit и push введи PUBLISH: " ANSWER
if [[ "$ANSWER" != "PUBLISH" ]]; then
  echo "[STOP] Commit/push отменены. Ветка и staged изменения сохранены локально."
  exit 0
fi

git commit -m "release: BLACK HYDRA $VERSION"
git push -u origin "$BRANCH"
echo
echo "[OK] Исходники и документация отправлены в ветку $BRANCH."
echo "Открой GitHub и создай Pull Request в main."
echo "Бинарные сборки добавляй к GitHub Release отдельно, не в Git tree."
