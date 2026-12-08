# BLACK HYDRA — комплект сборки и публикации 1.2.4+25

**Платформы:** Linux, Android, Windows, macOS и iOS.  
**AI/SearXNG:** в этот комплект и приложение не добавляются.

## ВАЖНО: исправленная структура ZIP

В архиве `apply_toolkit.sh`, `README_TOOLKIT_RU.md`, `docs/` и `scripts/` лежат **в корне ZIP**, без дополнительной вложенной папки. Поэтому распаковка через `-d BLACK_HYDRA_RELEASE_TOOLKIT_1.2.4+25` создаёт правильный путь:

`~/Загрузки/BLACK_HYDRA_RELEASE_TOOLKIT_1.2.4+25/apply_toolkit.sh`

## Установка в staging

```bash
cd "$HOME/Загрузки" || exit 1
mkdir -p BLACK_HYDRA_RELEASE_TOOLKIT_1.2.4+25
unzip -o BLACK_HYDRA_RELEASE_TOOLKIT_1.2.4+25.zip -d BLACK_HYDRA_RELEASE_TOOLKIT_1.2.4+25
bash "$HOME/Загрузки/BLACK_HYDRA_RELEASE_TOOLKIT_1.2.4+25/apply_toolkit.sh" \
  "$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1"
```

После установки проверить наличие файлов:

```bash
cd "$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1" || exit 1
for f in \
  scripts/run-linux-android-release-bg.sh \
  scripts/status-release-job.sh \
  scripts/cleanup-generated-artifacts.sh \
  scripts/publish-release-branch.sh \
  docs/BUILD_ALL_PLATFORMS_RU.md \
  docs/GIT_CLEANUP_AND_PUBLISH_RU.md \
  docs/PROJECT_STATE_1.2.4+25_RU.md; do
  test -s "$f" && echo "[OK] $f" || echo "[MISSING] $f"
done
```

## Содержимое

- `docs/PROJECT_STATE_1.2.4+25_RU.md` — сводка того, что уже делали, текущие факты и оставшиеся пункты.
- `docs/BUILD_ALL_PLATFORMS_RU.md` — сборка и запуск Linux, Android, Windows, macOS, iOS.
- `docs/GIT_CLEANUP_AND_PUBLISH_RU.md` — безопасная очистка Git и публикация.
- `scripts/run-linux-android-release-bg.sh` — тесты, анализ и Linux/Android Release в фоне с логами.
- `scripts/status-release-job.sh` — статус фоновой задачи.
- `scripts/cleanup-generated-artifacts.sh` — исключение локальных отчётов и кешей из будущих коммитов без удаления локальных копий.
- `scripts/publish-release-branch.sh` — backup-first публикация текущего состояния в отдельную ветку, с ручным подтверждением.

## Ограничения

- Подтверждённая версия по представленным логам — `1.2.4+25`.
- Linux и Android собирались на текущем CachyOS; Windows собирается на Windows; macOS/iOS — на Mac с Xcode.
- Наличие сборочных файлов не подтверждает работу на физическом устройстве. Windows, macOS и iOS остаются отдельными этапами проверки.
- Исправление ловушки выхода из Remote Control не засчитывается как выполненное без применённого изменения исходника и успешной регрессии.
- `audit_reports/` и локальные rollback-копии не удалять. Их можно исключить из GitHub, оставляя на диске.
