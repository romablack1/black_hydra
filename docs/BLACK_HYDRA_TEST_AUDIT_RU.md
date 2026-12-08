# BLACK HYDRA — аудит тестирования по локальному снимку

**Снимок:** `2026-12-02 18:28:54 +03:00`  
**Проект:** `BLACK_HYDRA_ROUND2_BUILD`  
**Ветка в локальном экспорте:** `test/coverage-hardening-20261202`  
**HEAD в локальном экспорте:** `ee3aac8578d88eded5de8517c5374f72e2be8073`  
**Toolchain:** Flutter 3.50.1 / Dart 3.14.0 / Python 3.14.10 / Linux x64

## 1. Вывод

Снимок пригоден для построения следующей серии тестов: контрольные суммы всех четырёх экспортированных артефактов совпали, исходники приложения и тесты попали в архив, а актуальный LCOV соответствует отчёту пользователя.

Текущая воспроизводимая точка на момент экспорта:

- **45,04% line coverage — 2 129 из 4 727 исполняемых строк.**
- **2 598 строк** ещё не были исполнены тестами.
- Последний сохранённый локальный прогон: **179 тестов прошли**, `flutter analyze` не обнаружил ошибок или предупреждений; информационные lint-сообщения остаются.
- В `test/` обнаружено 23 файла `*_test.dart` плюс вспомогательный `test/support/fake_app_storage.dart`.
- В LCOV присутствуют записи построчного покрытия `DA`, но отсутствуют записи `BRDA`, `FN` и `FNDA`. Поэтому этот процент **не измеряет покрытие ветвей или функций**.

**100% одним универсальным Dart-файлом обещать нельзя.** Flutter уже автоматически находит отдельные тестовые файлы. Нужен один общий запускатель и несколько независимых наборов: unit, widget, integration, native/platform. Так тесты остаются изолированными и читаемыми, а общий прогон выполняется одной командой.

## 2. Проверка целостности и границы снимка

Все строки из `SHA256SUMS.txt` проверены:

- `audit-report.txt` — OK;
- `coverage-gaps.txt` — OK;
- `project-source-snapshot.tar.gz` — OK;
- `lcov.info` — OK.

В архиве есть 20 Dart-файлов приложения, 23 Dart-файла тестов и вспомогательных файлов, три Kotlin-компонента Android, исходники Linux/Windows desktop runner, macOS RunnerTests и каталог `platform_templates`.

Четыре symlink из `linux/flutter/ephemeral/.plugin_symlinks` и `windows/flutter/ephemeral/.plugin_symlinks` ведут в локальный pub-cache пользователя. При безопасном извлечении они были пропущены: это generated/dependency links, а не исходный код BLACK HYDRA.

Архив не содержит `.git` и не содержит полные patch/diff-файлы. В `audit-report.txt` сохранены `git status`, HEAD, короткая история, upstream и сводка diff. Поэтому можно точно анализировать экспортированный working tree и знать список изменённых файлов, но нельзя восстановить построчно весь локальный `git diff` только из архива.

## 3. Git-состояние на момент экспорта

Локальная ветка: `test/coverage-hardening-20261202`, HEAD `ee3aac8`, upstream указывал на одноимённую ветку. Индекс был пустой — staged changes отсутствовали.

Изменённые tracked-файлы:

- `MANIFEST_SHA256.txt`;
- `coverage/lcov.info`;
- `lib/services/host_server.dart`;
- `lib/services/windows_native_input.dart`;
- `test/connection_service_test.dart`;
- `test/extended/host_platform_bridge_contract_test.dart`;
- `test/widget/remote_session_screens_widget_test.dart`.

Новые untracked-файлы включают `host_server_helpers.dart`, тесты helpers/protocol/terminal/Windows input, `coverage-roadmap.sh`, audit reports, backups и test-run logs. Ничего из этого не следует чистить автоматически.

**Рассинхронизация Git refs:** в локальном отчёте `origin/main` ещё указывал на `f498c21`, тогда как удалённый GitHub уже показывал merge PR #3 в `main` коммитом `8c0bbdaa9cd33d756913b3735d87c4267755604f`. Это означает, что refs в локальном клоне на момент экспорта были устаревшими относительно GitHub. Не выполнять `pull`, `rebase`, `reset` или очистку working tree, пока не сохранены все незакоммиченные изменения и не согласована интеграция с обновлённым `main`.

## 4. Покрытие Dart по LCOV

| Файл | Покрыто | Всего | Line coverage | Пропущено |
|---|---:|---:|---:|---:|
| `lib/models/connection_profile.dart` | 45 | 45 | 100,00% | 0 |
| `lib/services/host_server_helpers.dart` | 75 | 75 | 100,00% | 0 |
| `lib/widgets/hydra_brand.dart` | 17 | 17 | 100,00% | 0 |
| `lib/screens/profile_editor.dart` | 88 | 93 | 94,62% | 5 |
| `lib/screens/pin_gate.dart` | 62 | 66 | 93,94% | 4 |
| `lib/widgets/keyboard_panel.dart` | 68 | 75 | 90,67% | 7 |
| `lib/services/app_storage.dart` | 115 | 132 | 87,12% | 17 |
| `lib/main.dart` | 22 | 27 | 81,48% | 5 |
| `lib/screens/game_screen.dart` | 66 | 88 | 75,00% | 22 |
| `lib/services/host_platform_bridge.dart` | 60 | 82 | 73,17% | 22 |
| `lib/screens/mirror_screen.dart` | 38 | 59 | 64,41% | 21 |
| `lib/screens/home_screen.dart` | 150 | 260 | 57,69% | 110 |
| `lib/services/remote_control_client.dart` | 234 | 413 | 56,66% | 179 |
| `lib/services/host_telemetry.dart` | 71 | 141 | 50,35% | 70 |
| `lib/screens/host_screen.dart` | 105 | 267 | 39,33% | 162 |
| `lib/services/host_server.dart` | 687 | 1 767 | 38,88% | 1 080 |
| `lib/screens/remote_tools_screen.dart` | 159 | 832 | 19,11% | 673 |
| `lib/screens/session_screen.dart` | 23 | 159 | 14,47% | 136 |
| `lib/services/connection_service.dart` | 9 | 89 | 10,11% | 80 |
| `lib/services/windows_native_input.dart` | 35 | 40 | 87,50% | 5 |
| **Итого** | **2 129** | **4 727** | **45,04%** | **2 598** |

### Что означают 5 пропущенных строк в Windows Native Input

Это платформенная зона: приватный конструктор/static-only namespace и путь разрешения настоящих экспортов `user32.dll`. Тесты на Linux могут проверить команды мыши/клавиатуры через безопасные подмены, но не могут подтвердить загрузку Windows DLL. Остаток нельзя «закрывать» фальшивым вызовом на Linux; для нативного разрешения символов нужен Windows runner. Неиспользуемый приватный конструктор можно отдельно оценить на предмет удаления/перевода класса в static-only форму, но не менять только ради процента.

## 5. Что уже имеет тестовые контракты

Текущий набор уже содержит проверки следующих областей:

- `ConnectionProfile`: нормализация URL, схемы, Guacamole path, токены, JSON defaults и `copyWith`;
- `AppStorage`: профили, зашифрованные токены, PIN/vault, lifecycle и удаление секрета при удалении профиля;
- `HydraHostServer`: lifecycle, HTTP auth, token варианты, неизвестные маршруты, WebSocket allow-lists, ping/pong, protocol rejection;
- file transfer: chunks, durable offset, resumable transfer, Range, invalid identity/name, partial `.part` и явный DELETE;
- remote terminal: opt-in, пароль, cooldown, лимит длины команды/вывода и завершение процесса;
- HostPlatformBridge: platform gates, MethodChannel/EventChannel, gestures, picker, Accessibility и capture requests;
- Windows Native Input: события мыши/клавиатуры и формирование Win32 аргументов через заглушки;
- widgets: PIN gate, profile editor, keyboard, app smoke, часть Session/Game/Mirror UI.

Важно: покрытие helper-файла и JPEG/PNG parser достигло 100% в представленном LCOV. Эти тесты подтверждают парсер и AppleScript escaping, но не заменяют end-to-end проверку реального захвата экрана.

## 6. Приоритетный backlog по реальным исходникам

### P0 — ConnectionService: 80 пропущенных строк из 89

В `connection_service.dart` используются прямые вызовы `Platform`, `Process.run`, `Process.start`, `Directory` и `File`. Чтобы проверить ветви Windows/macOS/Linux без запуска настоящего браузера, Docker, scrcpy или Moonlight, сначала добавить небольшие dependency seams:

- интерфейс/объект платформенных признаков и переменных окружения;
- process runner (`run` и `start`) с аргументами, working directory и режимом detached;
- файловый probe для поиска executable и тестовые временные каталоги.

Тесты должны покрыть Linux Edge/Chrome/Chromium и `xdg-open` fallback, macOS `/usr/bin/open`, Windows Edge/Chrome в LOCALAPPDATA/ProgramFiles/ProgramFiles(x86) и `explorer.exe` fallback; Docker Compose без YAML, без `.env`, Linux `install.sh`, `compose up -d`/`down`; scrcpy с USB/TCP-IP и разными платформенными путями; Moonlight found/not-found/start error. Никакой тест не должен запускать настоящий GUI или install script.

### P0 — SessionScreen: 136 пропущенных строк из 159

Текущие widget tests покрывают главным образом desktop fallback. Нужны управляемые WebView/platform fakes и проверки:

- WebView init, JavaScript mode, background, navigation delegate и load request;
- HTTP/HTTPS разрешаются, посторонние схемы блокируются;
- loading start/finish, main-frame error, init/load exceptions;
- goBack vs Navigator.pop;
- orientation request и restore;
- keep-screen-on включается/выключается на поддерживаемой платформе;
- modifier latch, keydown/keyup порядок, отпускание modifier после клавиши;
- text injection: empty/non-empty, Unicode, исключение JS и dispose/mounted race.

### P0 — RemoteToolsScreen: 673 пропущенные строки из 832

Это самый большой UI backlog. Сейчас экран объединяет слишком много обязанностей. До массового тестирования полезно выделить зависимости в factory/ports: remote client factory, path/cache storage, clipboard, file picker, fullscreen/orientation adapter и scheduler/clock.

Затем покрыть:

- восстановление адреса и списка файлов из cache, повреждённый cache, пустой cache, смена host;
- подключение/отказ/неверный токен/переподключение/disconnect/dispose во время запроса;
- WebSocket telemetry, frame, ack, error, pong, unknown event и batching UI updates;
- clipboard read/write, пустые данные и ошибки платформенного канала;
- file refresh/upload/download/cancel/retry/resume/filename collision/неизвестный размер;
- terminal panel скрыт/выключен/включён, empty command, error/output/cancel;
- keyboard mapping/modifiers/release on failure;
- direct touch coordinate transform с letterbox, throttling, drag, scroll, tap, right-click, pointer cancel и multi-touch;
- preview/fullscreen/keyboard overlay и корректный cleanup.

### P0 — HostServer: 1 080 пропущенных строк из 1 767

Существующий набор уже имеет реальные local HTTP/WebSocket тесты, поэтому дальше предпочтительнее тестировать публичный wire contract, не раскрывая приватные методы только ради покрытия.

Новые группы:

1. HTTP matrix: method × route × auth × body/content-type; 400/401/403/404/405/413/416 и malformed JSON.
2. Upload state machine: пустое тело, invalid/missing upload ID, length/offset boundaries, repeated chunks, reconnect, conflicting concurrent upload, corrupt metadata, atomic rename, disk error, cleanup.
3. Download: open/suffix/closed/malformed Range, disconnect midstream, missing/unsafe path, response headers.
4. WebSocket: malformed/oversize/binary frames, max clients, close/error after disposal, duplicate/unknown IDs, queue ordering and cleanup.
5. Terminal: wrong password/cooldown, length boundaries, NUL, output cap, timeout, client disconnect and host stop.
6. Capture/telemetry: disabled/enabled state, provider error/timeout, invalid frame, event broadcast/backpressure, stop during capture.
7. Platform command adapter: fake process runner + explicit assertions for arguments, timeout/kill and ProcessException.

### P1 — RemoteControlClient: 179 пропущенных строк из 413

Проверить handshake, invalid URL/token, timeout, WebSocket malformed events, correlated replies, pending futures cleanup, concurrent requests, disconnect/dispose during in-flight work, HTTP status mapping, upload retries and source-file mutation, Range/Content-Range validation, partial local file, cancellation and remote cleanup. Сетевой сервер в тесте должен быть локальным и детерминированным.

### P1 — HostScreen: 162 пропущенные строки; HomeScreen: 110

Для `HostScreen`: lifecycle resumed, accessibility status, iOS compatibility status, saved port parse/write, start/stop errors, token/URLs clipboard, terminal password validation, capture enable/disable, mobile unsupported states, button busy/mounted handling.

Для `HomeScreen`: role changes, profile add/edit/delete, connect/disconnect and port-check success/failure, empty/loading states, local host status, Tools tab path persistence and Docker up/down errors.

### P1 — HostTelemetry: 70 пропущенных строк из 141

Коллектор напрямую читает `/proc`, `/sys` и запускает PowerShell/ps/vm_stat/sysctl. Нужна test seam для proc/sys roots, process runner, platform provider, clock и network checker. После этого проверить CPU delta first sample/reset/zero, MemAvailable и fallback, malformed/missing meminfo, whitelist CPU thermal sensor, millidegrees/degrees/range, disappearing sensor, PowerShell JSON/error/timeout, macOS vm_stat/sysctl parsing, Android null/range. У сетевого индикатора явно проверять semantics: это reachability к внешнему HTTPS endpoint, не VPN health.

### P2 — малые остаточные файлы

- `AppStorage` (17): corrupt profiles/vault/settings JSON, bad types/fields, tampered AES-GCM MAC/AAD, empty token removal, missing token, file-write failure, `initialize` re-entry and platform directory fallback.
- `KeyboardPanel` (7): native keyboard callback, empty text, callback rejection, modifiers release and dispose.
- `PinGate` (4): setup mismatch, minimum length, wrong PIN, successful unlock, storage exception and mounted race.
- `ProfileEditor` (5): URL/port validation, optional token normalization, preserve ID while editing, cancel.
- `main.dart` (5): storage initialization failure, PIN-gate/home root transitions and rebuild behavior.
- `GameScreen`/`MirrorScreen` (22/21): Moonlight platform launch and fallback, Sunshine URI validation/port bounds, scrcpy process args/failure; avoid launching real apps in tests.

## 7. Native/platform gaps — отдельно от Dart LCOV

| Platform | Что есть в снимке | Следующий уровень проверки |
|---|---|---|
| Android | 3 Kotlin-файла: `MainActivity`, `ScreenCaptureService`, `HydraAccessibilityService` | Pure Kotlin mapping/validation tests, потом Robolectric/instrumentation; picker, MediaProjection permission/revoke, foreground service, Accessibility actions, EventChannel lifecycle |
| Linux | C++ runner и `kwin_screenshot_helper.cc` на DBus/KWin ScreenShot2 | C++ unit tests для parsing/FD/DBus errors, затем CachyOS KDE Wayland acceptance test |
| Windows | Flutter Win32 runner и Dart `user32.dll` FFI adapter | Windows CI: Flutter tests, native build, DLL export lookup; отдельная manual/VM test session для реального desktop input |
| macOS | Runner project и минимальный пример `RunnerTests.swift` | macOS runner tests/build, clipboard/open/AppleScript/capture lifecycle |
| iOS | В снимке есть template, но отсутствует созданный `ios/` Runner | Подготовка только на macOS/Xcode, unsigned build, WebView/document picker/local network acceptance |

В `android/app/build.gradle.kts` нет настроенного JUnit/Robolectric/AndroidX test runner и тестовых зависимостей. В репозитории отсутствует `.github/workflows`. Нельзя заявлять нативную CI-проверку, пока не создана и не выполнена соответствующая job.

## 8. Порядок реализации

1. **Инструменты и baseline:** общий runner, машиночитаемый LCOV-отчёт, сохранение Git status и воспроизводимый concurrency.
2. **Быстрый прирост:** ConnectionService (с injection), AppStorage edge cases, PIN/Profile/Keyboard/Main/Game/Mirror.
3. **Сервисы средней сложности:** HostTelemetry и RemoteControlClient.
4. **Большие интеграционные зоны:** SessionScreen, HostScreen, HomeScreen, RemoteToolsScreen.
5. **Главный сервер:** HTTP/WS/file/terminal/capture matrix и fault injection.
6. **Native CI/manual gates:** Android, Linux Wayland, Windows, macOS; iOS после генерации Runner.

Не переписывать весь файл ради покрытия. Для внешних эффектов сначала добавлять injection seam, сохранять прежний production default и тестировать реальные ответы/состояния. Не добавлять `// coverage:ignore` ради процента.

## 9. Что уже можно запускать

- `bash scripts/test-full.sh` — форматирование добавленных тестовых каталогов, lockfile-enforced pub get, analyzer, полный Flutter test suite с LCOV и сводкой.
- `bash scripts/coverage-roadmap.sh` — тот же полный прогон плюс список файлов/строк с пропусками.

`test-full.sh` сам не проверяет SHA256-манифест и не запускает native builds. Созданный в этом пакете `scripts/test-audit-master.sh` добавляет структурированный LCOV audit, Git status/diff-check и единый каталог итогового отчёта, но также не подменяет native platform gates.

## 10. Критерий честного завершения

- 100% line coverage достигается только там, где строки реально исполняемы и тестируемы на данном runner.
- Branch/function coverage нужно получать отдельным инструментом: текущий LCOV этих записей не содержит.
- Нативные DLL, Android permissions/MediaProjection, KWin DBus, Xcode runner и внешние интеграции подтверждаются только соответствующей ОС/устройством/изолированным стендом.
- В итоговом отчёте отдельно перечислять PASS / FAIL / SKIP / NOT RUN; не объединять их в одно «100% тестов пройдено».
