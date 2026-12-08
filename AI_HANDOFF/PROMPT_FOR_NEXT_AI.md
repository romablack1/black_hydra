# ЗАДАНИЕ ДЛЯ ИИ: аудит и точечное исправление BLACK HYDRA

Ты — senior-инженер Flutter/Dart, Linux/KDE Wayland, D-Bus/XDG Desktop Portal/PipeWire/EIS и Android WebRTC. Перед тобой полный исходный проект BLACK HYDRA и файл `AI_HANDOFF/PROJECT_CONTEXT.md`.

## Текущее состояние исходников — версия 1.2.4+39
Перед аудитом обязательно прочитай `AI_HANDOFF/PROJECT_CONTEXT.md`, `CHANGELOG_1.2.4+37_RU.md` и `CHANGELOG_1.2.4+38_RU.md`. В +37 добавлены Android Manifest permissions `ACCESS_NETWORK_STATE` и `CHANGE_NETWORK_STATE`; автоматический запуск WebRTC при подключении CLIENT выключен, LIVE запускается вручную. В +38 исправлено преждевременное выключение JPEG/WSS preview: он должен работать, пока KDE chooser открыт и пока не завершено ICE-согласование; остановка разрешена только при реальном состоянии `connected`. Не удаляй и не ослабляй этот handoff до реального теста chooser → connected на KDE Wayland. В +39 Linux runner отключает Impeller через официальный `fl_dart_project_set_enable_impeller(project, FALSE)` из-за core dump в Mesa Gallium. JPEG/WSS handoff +38 сохранён. KDE Portal `target not found`/`itemName of null` остаётся отдельной системной проблемой. Причина Android `jvm.cc:81` всё ещё не доказана и требует теста на Realme 14T.

## Цель
Довести существующий BLACK HYDRA до надёжного удалённого подключения к собственному домашнему ПК: после однократной локальной настройки владельцем через штатную KDE XDG Portal Pre-Authorization система должна разрешать приложению открывать RemoteDesktop без интерактивного окна на каждом подключении (если версия Plasma/backend это поддерживает); `restore_token` дополнительно должен корректно восстанавливать persistent session. Android-клиент не должен аварийно завершаться при подключении. Не имитируй клики по системным окнам, не патчи KDE для отключения защиты и не подменяй проект сторонним приложением.

## Этап 1 — обязательный аудит до правок
1. Прочитай `PROJECT_CONTEXT.md`, затем самостоятельно изучи всё дерево проекта, `pubspec.yaml`, `pubspec.lock`, Linux platform code, все вызовы D-Bus/portal/PipeWire, WebRTC Dart-код, Android Gradle/Manifest/native code, ProGuard и тесты. Не ограничивайся файлами, названными в контексте.
2. Найди фактические точки запуска/остановки: Portal CreateSession, SelectDevices, SelectSources, Start, OpenPipeWireRemote, ConnectToEIS, WebRTC peer creation/dispose, обработчики disconnect/reconnect. Нарисуй текущую последовательность вызовов и укажи, какие сессии создаются и кто ими владеет.
3. Найди причину повторных окон KDE по коду: независимые ScreenCast/RemoteDesktop-сессии, двойной запуск, лишний Start, потеря token, неверный app ID, отсутствие persist_mode, закрытие сессии, неправильное хранение session handle или другая подтверждённая причина. Не угадывай.
4. Для Android установи точную версию `flutter_webrtc` и WebRTC, режим сборки, `minifyEnabled`/R8, подключение `consumerProguardFiles`, реальные keep rules и lifecycle renderer/track/peer connection. Ищи первичное Java-исключение до `jvm.cc:81`; строка `jvm.cc:81` и `SIGABRT` сами по себе не доказывают, что виноваты ProGuard или GPU.
5. Составь таблицу: проблема → доказательство (файл/строка/лог) → причина или гипотеза → безопасное минимальное исправление → тест. Отметь, какой информации в архиве не хватает.

## Этап 2 — KDE Wayland persistence
Реализуй корректную state machine на штатном XDG Portal API, если текущая архитектура/библиотеки позволяют:
- Сначала проверь Plasma version и наличие официальной KDE XDG Portal Pre-Authorization (она появилась в Plasma 6.3). Для собственного host-приложения обеспечь стабильный `app_id`: basename соответствующего `.desktop`-файла. До любого portal-вызова зарегистрируй D-Bus peer через `org.freedesktop.host.portal.Registry.Register(app_id, options)`; учитывай ограничение — регистрация не более одного раза на peer, после рестарта portal надо регистрировать снова. Проверь, что KDE связывает portal-запросы BLACK HYDRA с этим `app_id`.
- Подготовь точную пользовательскую команду однократного включения pre-authorization: `flatpak permission-set kde-authorized remote-desktop <точный_app_id> yes`. Не исполняй её с выдуманным id. Поддерживается только тип `remote-desktop`; не используй пустой `app_id` wildcard и не авторизуй все приложения. Объясни, что это локальное решение владельца компьютера и как отозвать разрешение.
- Убедись, что захват экрана идёт через ScreenCast методы, привязанные к тому же RemoteDesktop session handle. Не создавай отдельный ScreenCast session: KDE pre-authorization документирована для `remote-desktop`, а не для самостоятельного `screen-cast`.
- Создавать одну `org.freedesktop.portal.RemoteDesktop` session для управления и использовать её session handle для связанных ScreenCast операций. Не создавать независимую ScreenCast session для той же комбинированной удалённой сессии.
- В `RemoteDesktop.SelectDevices` передавать `persist_mode=2`; если есть ранее сохранённый токен — передавать `restore_token` того же приложения/сеанса. Проверить порядок вызовов по спецификации и реальному backend.
- Дождаться `Request::Response`, проверить response code и реально присутствующий `restore_token`; отсутствие токена должно считаться отсутствием подтверждённой persistence, а не успехом.
- Токен одноразовый: после успешного восстановления сохранить новый токен, полученный в ответ на Start, вместо старого. Записывать атомарно (временный файл/rename или транзакционный secure storage), с ограниченными правами доступа. Использовать существующий защищённый механизм хранения проекта; не логировать токен, не класть его в обычные логи, не отправлять на телефон и не добавлять в архив.
- Не перезаписывать рабочий токен пустой строкой или неуспешным ответом. При отказе/ошибке не терять последний корректный token без явного основания. Обработать отмену пользователем, revoked/invalid token, monitor changed, backend unsupported.
- Разделить portal session lifetime и WebRTC client lifetime: краткий разрыв телефона не должен без необходимости уничтожать сохранённое право восстановления. При этом не держать PipeWire fd/невалидный session handle как будто он переживает restart.
- Если `ConnectToEIS()` подключён, не посылать параллельно `Notify*` D-Bus input events; выбрать корректный путь и реализовать единообразно.
- Разделяй две функции: KDE pre-authorization разрешает приложению использовать RemoteDesktop без интерактивного диалога; `restore_token` восстанавливает сохранённые параметры/разрешения сессии и является одноразовым. Тестируй их отдельно и вместе.
- Не обещать silent restore после reboot пока это реально не проверено на версии Plasma/xdg-desktop-portal-kde пользователя. Протокол допускает fallback, если backend не может восстановить session token, а pre-authorization не отменяет ограничения самостоятельного ScreenCast portal.

## Этап 3 — Android WebRTC
- Найди первичное исключение в Java/Android logcat и точную нативную точку вызова; исследуй plugin version, permission flow, PeerConnectionFactory initialization, EGL/renderer, audio/video tracks, thread/lifecycle, повторный dispose/close, callbacks после уничтожения объекта.
- Проверь ProGuard/R8 consumer rules на конкретной версии плагина и фактическое включение правил в release сборку. Добавляй/меняй keep rules только если доказано, что они нужны.
- `mali_gralloc` warnings рассматривать как отдельную улику, а не объявлять корнем проблемы без воспроизводимой связи с abort. Не отключай Vulkan/Impeller/аппаратное ускорение вслепую.
- Добавь безопасную обработку ошибок и корректную очистку ресурсов; исключи вызовы Flutter/JNI после уничтожения engine/renderer.

## Этап 4 — качество изменений
- Сохрани текущий UI, логотип, PIN, AES-256-GCM, аутентификацию, сетевые протоколы, file transfer и все платформенные цели.
- Минимальные изменения, резервные копии/patch, без переписывания проекта.
- Добавь unit/integration tests для token rotation, invalid token, cancellation, duplicate session prevention, reconnect, cleanup и Android lifecycle где это возможно. Не мокай тест так, чтобы он доказывал реальную поддержку KDE backend.
- Запусти `flutter pub get` только при необходимости, `flutter analyze`, релевантные `flutter test`, Android debug/release build и Linux build. Запиши полный вывод команд и реальные коды возврата.
- В конце выдай: причины с доказательствами, список изменённых файлов, diff, команды тестирования, что прошло/не прошло, какие проверки должен сделать пользователь.

## Важное
Не выдавай предположения за факты. Не пиши «исправлено», если только код изменён, но сценарий не проверен. Не удаляй платформы/функции ради упрощения. Если конкретная версия KDE не поддерживает восстановление даже при корректном токене, покажи это доказательствами и предложи штатный альтернативный режим, не отключающий системную защиту.
