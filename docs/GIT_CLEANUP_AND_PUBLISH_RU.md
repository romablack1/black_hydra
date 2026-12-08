# BLACK HYDRA — безопасная очистка Git и публикация релиза

## Главное правило

Не выполняй `git clean -fdx`, `rm -rf audit_reports`, `git reset --hard` и не переключайся на `origin/main` с последующим слепым `stash apply`.

В `audit_reports/` находятся прошлые резервные копии исходников, payload/failed-state, логи и тестовые архивы. Они могут быть полезны для восстановления. Этот каталог можно исключить из будущих коммитов, но локальную папку не удалять.

## 1. Сначала проверить актуальное состояние

```bash
cd "$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1" || exit 1
git status --short --branch
git branch --show-current
git log -1 --oneline
git remote -v
git diff --check
```

Если репозиторий уже перешёл на release-ветку или появились конфликты, не создавай вторую ветку и не повторяй старый stash-сценарий. Сначала прочитай `git status` и текущий лог job.

## 2. Исключить генерируемое из GitHub, сохранив локальные копии

Из корня проекта:

```bash
bash scripts/cleanup-generated-artifacts.sh
```

Скрипт:

- сохраняет `.gitignore`, git bundle и diff в `~/BLACK_HYDRA_MERGE_WORK/ROLLBACKS/`;
- добавляет точечные правила `.gitignore`;
- убирает ранее отслеживаемые генерируемые отчёты из Git-индекса через `git rm --cached`;
- **не удаляет локальные** `audit_reports/`, `coverage/`, `reports/` и source-export файлы.

Файлы, которые обычно не нужны в публичном исходном репозитории:

- `build/`, `.dart_tool/`, `coverage/`, `audit_reports/`, локальные `reports/`;
- старые текстовые экспорты вроде `SOURCES_DART.txt`, `PROJECT_FILES.txt`;
- `.env`, `key.properties`, `.jks`, `.keystore`, токены и пароли.

Сохранять в репозитории:

- Dart/Kotlin/C++/Swift/PowerShell/Bash исходники;
- `pubspec.yaml`, `pubspec.lock`, Gradle, CMake и platform runner;
- тесты, документацию, `platform_templates/`, активные `server/` и `scripts/`;
- `.env.example`, но не реальный `.env`.

`MANIFEST_SHA256.txt` сохранять, если он относится к текущему исходному дереву и пересчитан после последних изменений.

## 3. Подготовить и опубликовать ветку

```bash
bash scripts/publish-release-branch.sh
```

Запускай этот интерактивный шаг из уже открытой вкладки Konsole. Если запускаешь отдельным окном из меню, чтобы оно не закрылось после завершения, используй:

```bash
konsole --hold -e bash -lc 'cd "$HOME/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1" && bash scripts/publish-release-branch.sh'
```

Скрипт создаёт резервную копию, создаёт release-ветку **от текущего HEAD** (не от `origin/main`, чтобы не потерять локальную работу), добавляет изменения, показывает staged diff и просит ввести `PUBLISH` перед commit/push.

Он публикует только исходники/документацию. Он не добавляет Android APK, Linux bundle, Windows Release и macOS `.app` в Git.

После push открой GitHub и создай Pull Request из новой release-ветки в `main`. Не сливай PR автоматически, пока не проверишь список файлов и diff.

## 4. Отправка готовых сборок

Сборки публикуй как assets GitHub Release, а не как исходники в Git:

- Android: `black_hydra-<version>-android.apk`;
- Linux: `black_hydra-<version>-linux-x64.tar.gz`;
- Windows: `black_hydra-<version>-windows-x64.zip`;
- macOS: `black_hydra-<version>-macos.zip`.

Добавляй `SHA256SUMS` и короткие release notes. Windows asset добавится после нативной сборки на Windows; macOS и iOS assets — после сборки и подписи на Mac с Xcode.

## 5. Если терминал закрывается

Длительные тесты/сборки запускай через:

```bash
bash scripts/run-linux-android-release-bg.sh
```

Скрипт отсоединяет worker от текущего терминала, сохраняет лог и файл с exit code. Посмотреть прогресс:

```bash
bash scripts/status-release-job.sh
```

Не запускай второй экземпляр, пока первый не завершился. После успешного завершения статус должен содержать `0`.

## 6. Caddy и домашняя сеть — не часть Git cleanup

Текущий домашний маршрут не нужно переписывать ради публикации приложения:

`HTTPS/WSS 443 → Caddy → 127.0.0.1:9090`.

Не коммить персональный hostname, внешний IP, реальные токены и локальные пароли. Не публикуй прямой внешний порт `9090`, SearXNG `8088`, ADB, Sunshine Admin или RDP.
