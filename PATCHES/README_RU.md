# Патч BLACK HYDRA 1.2.4+37

Исходный архив +36 остаётся исходной точкой; в этой копии добавлены изменения +37.

## Изменённые рабочие файлы
- `android/app/src/main/AndroidManifest.xml` — `ACCESS_NETWORK_STATE`, `CHANGE_NETWORK_STATE`.
- `platform_templates/android/app/src/main/AndroidManifest.xml` — те же разрешения для шаблона.
- `lib/screens/remote_tools_screen.dart` — WebRTC больше не стартует автоматически; JPEG preview идёт первым, LIVE остался ручным.
- `pubspec.yaml`, `VERSION.txt` — build number увеличен до +37.
- `scripts/install-linux-user.sh` — перед заменой установленного bundle создаёт резервную копию в `~/.local/opt/black-hydra.backup.<timestamp>`.
- `AI_HANDOFF/PROJECT_CONTEXT.md`, `AI_HANDOFF/PROMPT_FOR_NEXT_AI.md`, `docs/REMOTE_STREAMING_SETUP_RU.md` — актуализирован handoff и порядок подключения.

В каталоге `PATCHES/` сохранены копии пяти исходных файлов до изменения и unified diff для основных изменений.

## Ограничения
Патч не реализует KDE XDG RemoteDesktop Pre-Authorization / persistent restore token / EIS. Он не доказывает окончательное исправление нативного Android SIGABRT. Его цель — дать временный рабочий путь подключения через существующий JPEG/WSS fallback и добавить обязательные разрешения flutter_webrtc.

## Быстрый запуск
Из корня проекта:

```bash
bash scripts/build-1.2.4+37.sh
```

Скрипт выполнит `flutter pub get`, форматирование затронутых Dart-файлов, один целевой тест, Android release APK и Linux release bundle. После этого установку Linux можно выполнить через `scripts/install-linux-user.sh`, а APK установить через `adb install -r build/app/outputs/flutter-apk/app-release.apk`.

Проверка внешнего endpoint (только чтение):

```bash
bash scripts/check-remote-access.sh example.invalid
```
