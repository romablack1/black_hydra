# BLACK HYDRA — состояние проекта и память по работе 1.2.4+25

**Срез:** 4 декабря 2026 г.  
**Staging:** `~/BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1`  
**Базовая версия по `VERSION.txt`:** `1.2.4+25`  
**AI/SearXNG интеграция в приложение:** сознательно отложена.

## 1. Откуда продолжать

Пользователь подтвердил:

- исходная рабочая база находится в `BLACK_HYDRA_ROUND2_BUILD`;
- интеграционные изменения и патчи применялись в отдельный staging `BLACK_HYDRA_MERGE_WORK/ROUND2_STAGE1`;
- оригинальный `BLACK_HYDRA_ROUND2_BUILD` не должен затрагиваться;
- HEAD staging на ветке `test/coverage-hardening-20261202` — `ee3aac8578d88eded5de8517c5374f72e2be8073`;
- `origin` указывает на `https://github.com/romablack1/BLACK_HYDRA.git`;
- перед последним комплектом Git status показывал много изменённых и новых файлов;
- stash содержит `stash@{0}` из `test/coverage-hardening-20261202` и `stash@{1}` из `main` (обе записи с сообщением `before-coverage-hardening-phase1-20261202`).

**Не выполнять:** `git reset --hard`, `git clean -fdx`, `git stash pop`, слепой `stash apply`, удаление `audit_reports/`, переключение на `origin/main` с последующим перезаписыванием staging.

После последнего сообщения пользователя Git status всё ещё показывает рабочие изменения; toolkit не применён, потому что ZIP был ошибочно вложен в одноимённую папку второй раз. Значит scripts `cleanup-generated-artifacts.sh`, `run-linux-android-release-bg.sh`, `status-release-job.sh` в staging пока не появились. Использовать исправленный архив с корневыми путями.

## 2. Изменения и патчи, которые пользователь применил

- Патч `1.2.4+22`: набор аудио/Guacamole/навигационных интеграций и тестовых контрактов; добавлены файлы статуса и документация.
- Патч `1.2.4+23`: WebRTC spike, `flutter_webrtc 1.7.0`, экран сетевой диагностики, дополнительные протокольные/виджет-тесты.
- Патч `1.2.4+24`: исправления network diagnostics generic typing и widget contract тестов; после него пользователь получил полный PASS для 356 тестов, Android APK и проверки без ошибок/предупреждений анализатора.
- Патч `1.2.4+25`: точечное изменение Linux CMake warning для Clang `-Wunused-but-set-global`; после адаптации к правильному Git HEAD патч применился. Linux Release build прошёл.

## 3. Подтверждённая автоматическая проверка

В последнем завершённом выводе `verify-next-stage.sh`:

- `flutter test --no-pub --concurrency=1` — PASS, все 356 тестов;
- `flutter analyze` — 0 ошибок, 0 предупреждений; 207 infos lib и 30 infos test признаны нефатальными вашим скриптом;
- `git diff --check` — PASS;
- Android Release — PASS, `app-release.apk` около 93.1 MB;
- Linux Release — PASS.

Smoke test Linux запускал приложение под `timeout 30s`; exit 124 означал, что оно оставалось запущенным до преднамеренного таймаута.

**Не подтверждено:** E2E Android на реальном телефоне после этих интеграций; Windows build/device test; macOS build/device test; iOS build/device test; полноценная проверка Sunshine/Moonlight, scrcpy, Guacamole, WebRTC и двустороннего аудио на реальных устройствах.

## 4. Существующие UI-экраны

В `home_screen.dart` присутствуют основные NavigationDestination: Главная, Подключения, Инструменты, Пульт. Из страницы инструментов маршрутизируются:

- `MirrorScreen` (scrcpy);
- `GameScreen` (Sunshine/Moonlight);
- `NetworkDiagnosticsScreen`;
- `WebRtcSpikeScreen`.

`HostScreen` открывается как режим сервера из главной навигации. Следовательно, часть экранов не обязана показываться отдельными кнопками в нижней навигации: дополнительные экраны находятся внутри раздела «Инструменты».

## 5. Remote Control — открытая UI-проблема

Пользователь обнаружил ловушку: после открытия экрана пульта на компьютере нельзя штатно вернуться к остальным режимам/клиенту/серверу; приходится завершать приложение. Возможное наличие аналогичной проблемы Android пока не проверено.

**Не заявлять, что это исправлено.** Нужна отдельная правка с доступным выходом/назад, корректной обработкой системной кнопки Back/Escape и lifecycle клиента/стримов, а затем тесты. До применения patch и успешной проверки не повышать версию выше `1.2.4+25`.

## 6. Сеть и Caddy

По диагностике пользователя:

- No-IP `example.invalid` резолвился в `192.0.2.1`;
- Caddy активен, конфиг `/etc/caddy/Caddyfile` валидировался;
- правило: `example.invalid { reverse_proxy 127.0.0.1:9090 }`;
- Caddy слушает `443`;
- SearXNG/Docker слушает `8088`;
- BLACK HYDRA HOST настроен на `9090`;
- если процесс HOST не слушает `9090`, Caddy закономерно выдаёт 502; при ответе Hydra на `/` без токена ранее получали 403.

Не менять Caddy/No-IP/роутер в рамках сборочного toolkit. Не открывать внешний 9090 или 8088. `8088` не использовать для HOST.

## 7. Ранее собранные Release-артефакты

Пользователь сохранил сборки в:

`~/BLACK_HYDRA_RELEASES/1.2.4+25/`

В последнем выведенном списке были:

- `black_hydra-1.2.4+25-android.apk` — около 89 MB;
- `black_hydra-1.2.4+25-linux-x64.tar.gz` — около 21 MB;
- `SHA256SUMS`.

Хэши из того вывода:

- Android: `1c6864991f23dc1b5c675d70945ee300e64c6f704baebc9d920c9c0ca5f4e0fd`;
- Linux: `e451cc00c124540d9975c93787dfafa9be2833bbca8227b55ff057fc502cfb0d`.

После каждой новой сборки проверяй фактические хэши заново.

## 8. Sunshine/Moonlight и scrcpy — честные границы

Архитектурный аудит показал, что `GameScreen` уже содержит UI качества и открытие/запуск Moonlight/Sunshine, но выбор bitrate в части прежнего кода был только подсказкой; pairing/полный lifecycle не считались завершёнными.

`MirrorScreen` строит команду scrcpy и запускает внешний процесс, но полноценный ADB device selector, wireless pairing flow, process handle и Stop/Restart ранее не считались готовыми. Проверить актуальный staging перед новыми изменениями.

## 9. Guacamole/RDP

Клиентская `SessionScreen` есть. Серверный стек требует отдельной проверки: актуальный проверенный экземпляр полного Guacamole server ZIP не был доступен в архитектурном аудите. Перед установкой определить свободный loopback-порт, потому что `8088` занят SearXNG. Не публиковать 3389/4822/PostgreSQL напрямую и не менять действующий Caddy `/`/`/ws` без точного плана маршрутизации.

## 10. Real-time / audio

`flutter_webrtc 1.7.0` и `WebRtcSpikeScreen` присутствуют как экспериментальный spike. Это не доказывает завершённый production transport. Целевой набор: H.264 video, Opus system audio HOST→CLIENT и microphone CLIENT→HOST; источники/разрешения различаются по ОС. Пока сохранять существующий JPEG/WSS compatibility path и проверять реальное поведение отдельно.

## 11. Пять платформ

- Linux + Android: текущая машина CachyOS может собирать; фактические сборки прошли.
- Windows desktop: сборка только на Windows с Visual Studio C++ workload.
- macOS desktop: сборка на Mac с Xcode.
- iOS: сборка на Mac с Xcode; simulator для первого запуска, физический iPhone/iPad для полноценной проверки permission/media/background и signing.

Пользователь пока не имеет устройств Apple для тестирования. Инструкции включены, но macOS/iOS не считать E2E-tested.

## 12. Порядок следующей работы

1. Применить исправленный release toolkit (правильная ZIP-структура без двойной вложенности).
2. Выполнить read-only диагностику Git и job; не трогать stash.
3. Исключить generated/audit из Git-индекса с сохранением локальных файлов.
4. Сохранить/rebuild Linux и Android release, проверить APK на Android и Linux визуально.
5. Исправить ловушку Remote Control и проверить все маршруты UI.
6. Проверить host на домашней сети через текущие Caddy 443→9090.
7. Отдельно собрать Windows на Windows, macOS/iOS на Mac.
8. Только после проверки staged diff опубликовать release branch/Pull Request и GitHub Release assets.
