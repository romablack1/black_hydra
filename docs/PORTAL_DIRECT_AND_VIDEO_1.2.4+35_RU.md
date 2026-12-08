# KDE Wayland: Direct, ScreenCast и реальная частота кадров (+35)

Этот документ фиксирует наблюдения по исходникам +34, что изменено в +35 и что требует отдельной нативной реализации. Он не объявляет Direct или persistent portal permissions готовыми.

## Почему на HUD было около 31 FPS

В +34 `HydraWebRtcSession._startHostCapture()` передавал для видео только современные ограничения вида `frameRate: { ideal, max }`, `width: { ideal }`, `height: { ideal }`.

В исходнике `flutter_webrtc 1.7.0` для Linux (`common/cpp/src/flutter_screen_capture.cc`, метод `FlutterScreenCapture::GetDisplayMedia`) переменная частоты изначально равна `30.0`. Она меняется, только если в `video` присутствует вложенная карта `mandatory` со значением `frameRate`. Дальше плагин вызывает `desktop_capturer->Start(uint32_t(fps))`.

Следовательно, при старом запросе Linux capturer мог оставаться на 30 FPS независимо от target 60 в серверном профиле и `RTCRtpEncodingParameters.maxFramerate`. HUD около 31 FPS согласуется именно с этим ограничением.

В +35 к desktop-платформам добавлена legacy-карта:

```dart
'mandatory': {
  'frameRate': frameRate.toDouble(),
  'maxWidth': width,
  'maxHeight': height,
}
```

Современные `ideal/max` constraints оставлены. Изменение должно позволить desktop capturer запросить 60 кадров и ограничить размер до профиля 1280×720, но фактические показатели следует измерить на HOST. 60 FPS не гарантируются одним только значением constraints.

Upstream-код: https://github.com/flutter-webrtc/flutter-webrtc/blob/v1.7.0/common/cpp/src/flutter_screen_capture.cc

## Почему появлялись два запроса KDE

В Linux GTK runner +34 использовал `G_APPLICATION_NON_UNIQUE`, а каждый activation создавал новый `GtkApplicationWindow` и новый Flutter view. Это позволяло запускать несколько самостоятельных экземпляров приложения и потенциально инициировать несколько ScreenCast-сеансов.

В +35 приложение использует стандартную уникальную регистрацию `GApplication`; повторная активация поднимает уже существующее окно. Дополнительно `.desktop`-файлы и иконка включаются в обычный CMake bundle, а installer формирует desktop entry с абсолютным `Exec=`.

После установки запускайте приложение из меню KDE «BLACK HYDRA», а не командой `./black_hydra` внутри Konsole. Это даёт desktop environment корректную запись приложения. Если запрос всё ещё дублируется, необходимо проверить список процессов и журнал `xdg-desktop-portal`/`xdg-desktop-portal-kde`; не следует скрывать системный диалог или автоматически подтверждать его.

## Официальное восстановление разрешения

Для сценария «один раз разрешить дома, позже подключаться без человека у монитора» нужен поддерживаемый XDG RemoteDesktop restore flow:

1. Локально на HOST пользователь один раз подтверждает системный доступ.
2. Приложение создаёт RemoteDesktop session и запрашивает нужные устройства с `persist_mode = 2`.
3. ScreenCast source выбирается в той же RemoteDesktop session; создаётся PipeWire stream.
4. После `Start` приложение сохраняет выданный `restore_token` в локальном защищённом хранилище.
5. При следующем запуске создаётся новая session с этим токеном; после успешного восстановления новый токен заменяет старый.
6. Для ввода вызывается `ConnectToEIS()` этой же сессии, и все Direct pointer/button/keyboard/touch события посылаются через libei.

Документация API:

- RemoteDesktop: https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.RemoteDesktop.html
- ScreenCast: https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.ScreenCast.html
- libei: https://libinput.pages.freedesktop.org/libei/api/group__libeis.html

Первое согласие нельзя получить незаметно. Официальное восстановление может убрать повторные подтверждения только пока портал поддерживает и принимает сохранённый token; отзыв разрешения, удаление приложения, несовместимость backend или изменение условий могут потребовать нового локального согласия.

### Почему это не просто «сохранить токен и продолжить getDisplayMedia»

Текущий `flutter_webrtc.getDisplayMedia()` создаёт захват внутри плагина и не принимает от BLACK HYDRA ранее сохранённый RemoteDesktop restore token или уже открытую PipeWire session. Отдельный предварительный вызов RemoteDesktop может привести ко второму диалогу, а не устранить его.

Поэтому правильная реализация требует нативного Linux backend/форка интеграции `flutter_webrtc`: единая Portal session, PipeWire node и кадры, передаваемые в WebRTC без создания параллельного ScreenCast request. Тот же backend должен держать `ConnectToEIS()` для Direct. В +35 этот backend ещё не включён.

## Direct на Wayland

В +34 `host_server.dart` намеренно отклоняет абсолютный ввод, если задан `WAYLAND_DISPLAY`, поскольку `ydotool --absolute` выдавал некорректное положение. В +35 эта блокировка оставлена до настоящего EIS backend; снятие guard без рабочего пути ввода дало бы ложное обещание и могло привести к ошибочному управлению.

После добавления EIS backend нужно проверить:

- абсолютное движение указателя с учётом фактического размера удалённого экрана и letterbox;
- press/release всех поддержанных кнопок;
- клавиатурные события и модификаторы;
- touch down/motion/up и multi-touch;
- закрытие/отзыв Portal session и переподключение без зависших кнопок.

## Как проверить +35 на HOST

После распаковки +35 и установки из меню KDE:

1. Открыть вкладку «Экран» и посмотреть строку WebRTC stats.
2. Проверить, что разрешение целевого low-latency профиля стало около 1280×720, а частота — около 60 FPS при движении/изменениях на экране.
3. Повторить запуск второй раз, пока BLACK HYDRA открыта: должен активироваться уже открытый экземпляр, а не создаваться второе окно.
4. Если портал всё ещё показывает два запроса, проверить `pgrep -af black_hydra` и журнал портала.
5. Проверить скрепку из панели экрана и из вкладки «Файлы» на каждой целевой ОС. Автоматический runtime test на не имеющихся у разработчика устройствах не заменяет реальную проверку платформы.
