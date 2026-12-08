# BLACK HYDRA на KDE Wayland: два независимых разрешения

Для этой архитектуры нужны **два раздельных, адресных разрешения**. Нельзя считать, что одно разрешение открывает всё.

## 1. Непрерывный KWin Screencast

В основном desktop-файле приложения должна быть запись:

```ini
X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1
```

KWin сверяет эту запись с текущим исполняемым файлом из `Exec=`. Поэтому установщик должен записать абсолютный путь к установленному бинарнику `~/.local/opt/black-hydra/black_hydra`, а не оставить шаблонный `Exec=black_hydra`.

Phase 3 patcher добавляет ключ в `linux/runner/com.blackhydra.black_hydra.desktop` и в `scripts/install-linux-user.sh`. После сборки и установки открой desktop-файл в `~/.local/share/applications/com.blackhydra.black_hydra.desktop` и проверь оба значения. Для уже работающей KWin-сессии может потребоваться выйти из KDE и войти снова: KWin может кэшировать решение для executable при первом подключении.

Это не отключает проверку Wayland и не выдаёт приложению `org_kde_kwin_fake_input`. Ввод идёт отдельным каналом EIS.

## 2. Предварительная авторизация EIS / RemoteDesktop

В Plasma 6.3+ KDE предоставляет отдельную таблицу `kde-authorized`, которая позволяет пользователю заранее разрешить определённому `app_id` вызывать портал RemoteDesktop без интерактивного согласия.

Нативный код BLACK HYDRA регистрирует точный app ID:

```text
com.blackhydra.black_hydra
```

После установки BLACK HYDRA и входа в обычную пользовательскую KDE Wayland-сессию владелец ПК может один раз запустить:

```bash
bash "$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" grant
```

Чтобы отозвать предварительную авторизацию:

```bash
bash "$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" revoke
```

Скрипт не использует пустой `app_id`, wildcard, `sudo`, `CAP_SYS_ADMIN`, `KWIN_WAYLAND_NO_PERMISSION_CHECKS=1` или права на весь input subsystem. Он меняет только запись `remote-desktop` для `com.blackhydra.black_hydra` в пользовательском permission store.

## 3. Что делает restore_token

BLACK HYDRA запрашивает `persist_mode=2`, передаёт ранее сохранённый `restore_token`, получает новый токен после успешного старта и сохраняет его в существующем зашифрованном vault. Токен одноразовый: успешное восстановление инвалидирует переданный токен, а портал возвращает новый. Поэтому новый токен нужно сохранить до продолжения нормальной работы сессии.

`persist_mode=2` означает «сохранять до явного отзыва», а не «гарантировать бесконечную работу при любых изменениях системы». Если KDE не может восстановить сессию (например, отозвано разрешение или изменилась доступная конфигурация мониторов), портал может снова попросить согласие. После рестарта портала/KWin и после обновлений необходим отдельный runtime-тест.

## 4. Что не обещается

- KWin `zkde_screencast_unstable_v1` — KDE-specific unstable protocol, не универсальный Wayland API.
- Предварительная авторизация EIS не устраняет KWin desktop-file check.
- Ни один patcher не отключает блокировку экрана и не гарантирует удалённый ввод на lock screen.
- Скомпилированный backend ещё нужно проверить на живой Plasma-сессии: PipeWire frame callbacks, format/stride, FPS, WebRTC first-frame event, reconnect и EIS key/pointer/touch.


## 5. Повторное подключение и границы unattended режима

EIS/RemoteDesktop session запускается при старте HOST, а не для каждого WSS/WebRTC socket. Поэтому обычный разрыв связи телефона сам по себе не обязан останавливать портал/EIS session: пока HOST остаётся запущенным и EIS service active, новый WSS/WebRTC client может переподключиться к тому же HOST input path без новой Portal session.

Если HOST полностью останавливается/перезапускается, используется сохранённый one-use `restore_token`: предыдущий токен передаётся в `SelectDevices`, портал возвращает новый после `Start`, и Dart service сохраняет его в существующий AES-256-GCM vault. Если `Start` успел ротировать токен, но EIS connection затем упал, native code возвращает новый token в ответе, чтобы приложение успело обновить vault. Потеря/повреждение vault, отзыв разрешения или непереносимая конфигурация сессии всё ещё могут потребовать нового локального согласия.

Это не включает полностью unattended reboot. Сейчас:

- автоматическая установка/автозапуск HOST через systemd user unit не добавлены;
- автоматическое разблокирование PIN/AES vault не добавлено и намеренно не обходится;
- перед запуском HOST пользователь должен разблокировать vault, иначе EIS service не запускается;
- lock screen / logout / user-session restart поведение не обещается без теста.

Поэтому схема рассчитана прежде всего на длительно работающую пользовательскую KDE-сессию: один раз дать два app-scoped разрешения, разблокировать vault и запустить HOST; сетевые disconnect/reconnect клиента должны происходить без остановки HOST/EIS session. Для полного автономного восстановления после reboot требуется отдельная безопасная работа над автозапуском и моделью разблокирования хранилища.

## 6. Почему этот вариант предпочтительнее `uinput` / `ydotool`

- `KWin Screencast` использует узкое разрешение одного приложения на один KDE protocol; нет глобального `KWIN_WAYLAND_NO_PERMISSION_CHECKS=1`.
- `RemoteDesktop v2 + EIS/libei` выдаёт отдельный session-bound ввод; не нужно давать приложению root, группу `input` или глобальный доступ к `/dev/uinput`.
- Нет polling-цикла `grim` screenshots: видео идёт непрерывным PipeWire stream.
- Удалённый ввод не реализован через самодельный Portal shim и не изменяет системный `xdg-desktop-portal-kde`.

Это всё ещё KDE-specific нестабильный путь, а не универсальный Wayland API. На обновлениях Plasma/KWin нужны regression/runtime tests.
