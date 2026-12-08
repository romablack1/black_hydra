# BLACK HYDRA 1.2.4+39 — продолжение интеграции KWin + EIS

## Где мы находимся

По логам CachyOS пользователя:

- **Phase 1 RC=0:** четыре `WebRTC.invokeMethod<T, P>` вызова исправлены, targeted analyzer и 3 input tests прошли.
- **Phase 2 RC=0:** Linux Debug bundle и `libflutter_webrtc_plugin.so` собраны; KWin capture, I420 converter и Wayland protocol C object присутствуют; `zkde_screencast_unstable_v1_interface` разрешён.
- **Phase 3:** ранее остановилась на конфликте `host_server.dart`; не прошла до Dart tests/build. Для Phase 3 добавлен новый read-only preflight: подтверждает, что Phase 2 уже внедрила RemoteDesktop/EIS, и не применяет Part 2 повторно.
- **Phase 4:** ещё не запускалась.

Подробности: `CURRENT_STATUS_RU_20261208.md`.

## Одна команда для общей проверки оставшейся автоматической части

После распаковки комплекта в корень `PROJECT_SOURCE` запусти:

```bash
PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
bash "$PROJECT/AI_HANDOFF/scripts/run_all_validation.sh" "$PROJECT"
```

Скрипт последовательно запускает:

1. Phase 3: проверка уже применённого EIS, KWin runtime-recovery patch, ожидание настоящего первого WebRTC frame, normalized input, KWin desktop permission key, targeted tests, Debug и Release.
2. Phase 4: полный `flutter analyze` (warnings/errors фатальны; INFO нет), полный serial `flutter test`, проверка native objects и read-only Portal/PipeWire/Plasma diagnostics.

Каждая фаза сохраняет отдельные timestamped `.log` и `_REPORT.txt`. При первой ошибке процесс останавливается; отчёты предыдущих фаз остаются. Скрипты не устанавливают новую версию в `~/.local/opt/black-hydra`.

## Первоначальная локальная авторизация (после успешной сборки и установки)

Видео и ввод имеют отдельные разрешения. Для видео Linux installer создаёт desktop entry с точным `Exec=` и `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`. Для ввода один раз из своей активной KDE-сессии пользователь может выполнить:

```bash
bash "$PROJECT/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" grant
```

Чтобы отозвать только эту app-scoped запись:

```bash
bash "$PROJECT/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" revoke
```

Не запускай grant до успешной сборки/установки нужного app ID. Команда не использует wildcard/пустой app ID, `sudo`, `uinput` или глобальные права input.

Перед запуском HOST открой приложение/хранилище PIN так, чтобы существующий AES-256-GCM vault был разблокирован: EIS service отказывается работать, если не может безопасно прочитать/сохранить restore token.

## Что нельзя объявлять завершённым после RC=0

`RC=0` Phase 3/4 означает, что исходники проанализированы, тесты прошли и Debug/Release собраны. Это не доказывает работу PipeWire в живой Plasma-сессии. После автоматических фаз нужен `RUNTIME_CHECKLIST_RU.md`: первый кадр, FPS/формат, управление, Stop/Reconnect, повторные циклы, Realme 14T и сети.

## Безопасность и ограничения

- Direct KWin screencast — KDE-specific unstable protocol v6, требует desktop-file permission.
- EIS preauthorization `kde-authorized` относится только к типу `remote-desktop`; это отдельное разрешение от KWin.
- `persist_mode=2` не означает, что токен никогда не истечёт: restore token одноразовый и после восстановления заменяется новым.
- Lock screen, Portal/KWin restart, изменение мониторов, отзыв прав и потеря токена могут потребовать повторной локальной настройки.
- Нет пока DMA-BUF zero-copy и полного multi-monitor mapping.
