# BLACK HYDRA — пакет аудита и управления полным тестовым прогоном

Этот пакет создан по локальному снимку проекта `20261202_182854.zip`.

## Содержимое

- `docs/BLACK_HYDRA_TEST_AUDIT_RU.md` — анализ текущего кода, Git-состояния, LCOV, известных тестов и очереди новых тестов.
- `tool/coverage_audit.py` — новый LCOV parser. Создаёт подробные Markdown и JSON отчёты, показывает пропущенные строки и отдельно отображает ветви/функции только тогда, когда LCOV реально содержит такие записи.
- `scripts/test-audit-master.sh` — запускает существующий `scripts/test-full.sh`, строит структурированный LCOV отчёт и сохраняет Git status/diff-check в `audit_reports/test_master/<timestamp>/`.

## Установка в проект

Скопируй из архива три пути в корень `BLACK_HYDRA_ROUND2_BUILD`, сохранив структуру:

```text
docs/BLACK_HYDRA_TEST_AUDIT_RU.md
scripts/test-audit-master.sh
tool/coverage_audit.py
```

Скрипт не выполняет `git commit`, `git push`, `git checkout`, `git reset`, `git clean`, не удаляет stash и не меняет ветки. Он создаёт отчёты и запускает существующий полный тестовый скрипт. Сам `scripts/test-full.sh` форматирует `test/extended`, `test/widget`, `test/support`, выполняет `flutter pub get --enforce-lockfile`, анализ, все Flutter tests и обновляет `coverage/lcov.info`.

## Запуск

```bash
cd "$HOME/BLACK_HYDRA_ROUND2_BUILD" || exit 1
bash scripts/test-audit-master.sh
```

Параллельность можно задать переменной:

```bash
BH_TEST_CONCURRENCY=1 bash scripts/test-audit-master.sh
BH_TEST_CONCURRENCY=16 bash scripts/test-audit-master.sh
```

## Важные ограничения

Это **не искусственный генератор тестов и не обещание 100%**. Он не добавляет проверки поведения за приложение. Он даёт повторяемый полный запуск и точный список пробелов, на основе которого тесты надо добавлять по модулям, затем прогонять на реальном Flutter SDK.

Для проекта на CachyOS script не запускает Windows/macOS/iOS нативные тесты и не запрашивает Android MediaProjection/Accessibility. Эти платформенные gates должны оставаться отдельными.
