# BLACK HYDRA — Phase 3 KWin installer compatibility hotfix V6

## Причина остановки

На запуске 08.12.2026 Phase 3 дошла до регистрации KWin app-scoped permission и остановилась с:

```text
installer main-desktop Exec rewrite did not match exactly once (found 0)
```

Причина — `apply_kwin_desktop_permission.py` распознавал только старый AWK-блок. В BLACK HYDRA +39 есть также более новый installer-вариант, который уже объявляет:

```bash
KWIN_WAYLAND_INTERFACES="zkde_screencast_unstable_v1"
```

и передаёт `exec_path` + `kwin_interfaces` в AWK, переписывая оба ключа в установленном `.desktop` файле. Его не нужно патчить повторно.

## Что делает V6

- Принимает точный известный current +39 installer, только если присутствуют оба escaping-преобразования абсолютного `APP_EXEC`, точное значение `KWIN_WAYLAND_INTERFACES` и полный проверенный AWK-блок.
- Старый installer с одним `Exec=` AWK-блоком обновляет до варианта, который также гарантирует KWin interface key.
- Неизвестный installer остаётся fail-closed: патчер ничего не меняет и прекращает работу.
- Desktop-файл получает ровно один `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`; повторный запуск идемпотентен.
- Добавлены fixtures двух installer-вариантов и три regression-теста.

## Подтверждённые проверки в этой среде

- Текущий +39 installer из handoff-архива распознан; его SHA-256 остался неизменным.
- KWin desktop-файл из handoff уже содержит ровно один требуемый key; patcher вернул `KWIN_DESKTOP_SCREENCAST_PERMISSION_ALREADY_REGISTERED`.
- Повторное применение также вернуло `ALREADY_REGISTERED`.
- Новые тесты: current installer accept, legacy installer upgrade, unknown installer fail-closed — 3/3 PASS.
- Общий Phase 3 static suite: KWin 28 contract checks, patcher/rollback, recovery, EIS, merge, generic, Phase2 preflight, normalized input — PASS; в изолированном standalone прогоне одна проверка `--project` была пропущена по ожидаемому условию (на пользовательском проекте она уже проходила 7/7 в V5).
- `python3 -m py_compile` всех Python files и `bash -n` всех scripts — PASS.

## Применение

Распакуй V6 в корень `PROJECT_SOURCE`, предварительно сохранив текущие patcher/test файлы, затем запусти:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
ZIP="$HOME/Загрузки/BLACK_HYDRA_PHASE3_INSTALLER_COMPAT_V6.zip"
[[ -f "$ZIP" ]] || ZIP="$HOME/Downloads/BLACK_HYDRA_PHASE3_INSTALLER_COMPAT_V6.zip"

BACKUP="$PROJECT/_phase3_installer_compat_v6_backup_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP/KWIN_NATIVE_OVERLAY/scripts" "$BACKUP/KWIN_NATIVE_OVERLAY/tests"
cp -a "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/apply_kwin_desktop_permission.py" "$BACKUP/KWIN_NATIVE_OVERLAY/scripts/"
cp -a "$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY/tests/test_kwin_desktop_permission.py" "$BACKUP/KWIN_NATIVE_OVERLAY/tests/"

unzip -tq "$ZIP"
unzip -o "$ZIP" -d "$PROJECT"
bash "$PROJECT/AI_HANDOFF/scripts/run_phase3_phase4_v6.sh" "$PROJECT"
```

Runner сперва проверяет permission patcher на двух известных вариантах, затем проверяет реальный `PROJECT_SOURCE` и вызывает предыдущий Phase 3 + Phase 4 runner. Установленный бинарник не заменяется.

## Граница результата

V6 исправляет именно installer compatibility blocker. Он не означает, что Debug/Release, Phase 4 или живой KWin/EIS runtime уже прошли. Новые логи должны завершиться `PHASE=3 RC=0` и `PHASE=4 RC=0`; после этого всё ещё нужен физический Plasma/Realme runtime checklist.
