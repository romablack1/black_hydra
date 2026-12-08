# BLACK HYDRA — сборка, запуск и проверка на пяти платформах

**Базовая версия инструкции:** `1.2.4+26`.
**Проверенная среда:** CachyOS/Arch Linux, Flutter 3.50.1 stable, Dart 3.14.0.  
**В приложении пока не добавляются:** ИИ и SearXNG.  
**Платформы:** Linux, Android, Windows, macOS, iOS.

> Эта инструкция описывает процесс сборки. Она не утверждает, что macOS/iOS/Windows уже прошли реальную проверку на устройствах. Для Apple-платформ нужен настоящий Mac с Xcode.

## 1. Общие правила проекта

Собирать нужно из корня проекта, где находятся `pubspec.yaml`, `lib/`, `android/`, `linux/`, `windows/`, `macos/` и (после подготовки iOS runner) `ios/`.

```bash
flutter --version
dart --version
flutter doctor -v
flutter devices
```

Для текущей рабочей базы использовались Flutter `3.50.1` и Dart `3.14.0`. Не обновляй Flutter и зависимости одновременно с релизной проверкой.

```bash
flutter pub get
```

Не запускай `flutter create` поверх текущих платформенных папок. Не копируй отдельно только `lib/`: сохраняй `pubspec.yaml`, `pubspec.lock`, нативные runner-файлы, `platform_templates/`, ресурсы, разрешения и build-конфигурацию.

## 2. Linux — CachyOS / Arch Linux

### Инструменты

```bash
sudo pacman -S --needed clang cmake ninja pkgconf gtk3 glib2 ffmpeg
flutter doctor -v
```

Необязательные runtime-инструменты для отдельных функций:

```bash
sudo pacman -S --needed spectacle grim ydotool wtype wl-clipboard scrcpy android-tools
```

Проверить наличие средств захвата/ввода:

```bash
command -v spectacle
grim --version 2>/dev/null || true
ydotool --version 2>/dev/null || true
wl-copy --version 2>/dev/null || true
```

`Sunshine` и `Moonlight` — отдельные программы, они не устанавливаются автоматически вместе с BLACK HYDRA.

Не запускай `scripts/prepare-platforms.sh` без необходимости: в staging уже есть изменения Linux runner/CMake и plugin registrant. Не повторяй `flutter create` поверх этих файлов.

### Release и запуск

```bash
flutter pub get
flutter build linux --release --no-pub
```

Папка результата целиком:

`build/linux/x64/release/bundle/`

Запуск:

```bash
cd build/linux/x64/release/bundle
./black_hydra
```

Для CachyOS KDE Wayland сохраняй и устанавливай весь bundle. Если присутствует проектный `scripts/install-linux-user.sh`, предварительно проверь его содержимое и используй его из корня проекта. На KDE вызов KWin ScreenShot2 может зависеть от desktop-entry с абсолютным путём к приложению.

Упаковка:

```bash
VERSION="1.2.4+26"
OUT="$HOME/BLACK_HYDRA_RELEASES/$VERSION"
mkdir -p "$OUT"
tar -C build/linux/x64/release -czf "$OUT/black_hydra-$VERSION-linux-x64.tar.gz" bundle
sha256sum "$OUT/black_hydra-$VERSION-linux-x64.tar.gz"
```

### Домашняя сеть — сохранить текущую конфигурацию

Зафиксированная схема:

`HTTPS/WSS :443 → Caddy → 127.0.0.1:9090 (BLACK HYDRA HOST)`

- No-IP hostname в текущей конфигурации: `example.invalid`.
- В показанной диагностике он разрешался в `192.0.2.1`.
- Caddy активен и слушает `443`.
- BLACK HYDRA HOST должен слушать `9090` во время работы режима сервера.
- `8088` занят SearXNG — не назначай его HOST.
- Не открывай `9090`, `8088`, ADB, Sunshine Admin, RDP или PostgreSQL напрямую в Интернет.

Не публикуй персональный hostname/IP/токен в GitHub, issue или скриншотах. Изменения Caddy и роутера не являются частью сборки приложения.

## 3. Android — APK на Linux, Windows или macOS

Нужны Android SDK, platform-tools и лицензии.

```bash
flutter doctor -v
flutter doctor --android-licenses
adb version
adb devices -l
flutter pub get
flutter build apk --release --no-pub
```

APK:

`build/app/outputs/flutter-apk/app-release.apk`

Установка по USB:

```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Пакет текущего проекта: `com.blackhydra.black_hydra`.

Во время проверки на телефоне отдельно проверь системные разрешения микрофона, Accessibility и подтверждение MediaProjection для захвата экрана. Android не разрешает приложению молча захватывать экран без системного согласия.

### Подпись

Успешная Release-сборка не доказывает готовность к Google Play. Для публикации используй собственный release keystore; не добавляй `.jks`, `.keystore`, `key.properties` и пароли в Git. Проверка подписи:

```bash
apksigner verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk
```

## 4. Windows desktop — собирать на Windows

Нужны Flutter SDK, Git и Visual Studio 2022/Build Tools с workload **Desktop development with C++** (MSVC, Windows SDK, CMake tools).

В PowerShell из корня проекта:

```powershell
flutter --version
flutter doctor -v
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter test --no-pub --concurrency=1
flutter analyze --no-pub
flutter build windows --release --no-pub
```

Результат:

`build\windows\x64\runner\Release\`

Передавать нужно всю папку Release, а не только `.exe`:

```powershell
$Version = "1.2.4+26"
$Release = "build\windows\x64\runner\Release"
$Out = "$HOME\BLACK_HYDRA_RELEASES\$Version"
New-Item -ItemType Directory -Force $Out | Out-Null
Compress-Archive -Path "$Release\*" -DestinationPath "$Out\black_hydra-$Version-windows-x64.zip" -Force
Get-FileHash "$Out\black_hydra-$Version-windows-x64.zip" -Algorithm SHA256
```

Проверять на обычном пользовательском аккаунте Windows, не только из Visual Studio. Проверить ввод, захват экрана, файлы, звук и штатное закрытие Remote Control.

## 5. macOS desktop — сборка на Mac

Нужен настоящий Mac с Xcode и Command Line Tools. Linux/Windows не являются поддерживаемой средой для сборки macOS.

```bash
xcode-select -p
xcodebuild -version
flutter --version
flutter doctor -v
```

Сначала убедись, что существует `macos/Runner.xcworkspace` или Xcode project. Если файлы отсутствуют, изучи имеющийся `scripts/prepare-platforms-macos.sh`/проектный скрипт подготовки перед его запуском. Не пересоздавай `macos/` поверх имеющихся настроек и логотипов.

```bash
flutter pub get
flutter build macos --release --no-pub
open build/macos/Build/Products/Release/Runner.app
```

Ожидаемый app bundle:

`build/macos/Build/Products/Release/Runner.app`

В зависимости от используемых функций macOS запросит разрешения Screen Recording, Accessibility и Automation. Выдай только нужные разрешения через **System Settings → Privacy & Security**. Если доступ не выдан, функция не считается проверенной.

Упаковка:

```bash
VERSION="1.2.4+26"
APP="build/macos/Build/Products/Release/Runner.app"
OUT="$HOME/BLACK_HYDRA_RELEASES/$VERSION"
mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/black_hydra-$VERSION-macos.zip"
shasum -a 256 "$OUT/black_hydra-$VERSION-macos.zip"
```

Для распространения за пределами собственной машины требуется отдельно настроить Developer ID code signing и notarization. Обычная локальная Release-сборка сама по себе не означает notarized-приложение.

## 6. iOS — собирать только на Mac с Xcode

**Важно:** iOS нельзя собрать на CachyOS/Linux или Windows. Нужен Mac с установленным Xcode. Физический iPhone/iPad не обязателен для первой компиляции: можно использовать iOS Simulator, но финальную проверку разрешений, WebRTC, аудио и Remote Control нужно проводить на реальном устройстве.

### 6.1 Проверить iOS runner

В корне проекта на Mac:

```bash
xcode-select -p
xcodebuild -version
flutter doctor -v
ls -la ios 2>/dev/null || true
ls -la ios/Runner.xcworkspace ios/Runner.xcodeproj 2>/dev/null || true
```

Если `ios/Runner.xcworkspace` отсутствует, не запускай вслепую `flutter create`. Сначала проверь `platform_templates/ios/`, `scripts/prepare-platforms-macos.sh` или другой проектный генератор: текущий репозиторий хранит часть платформенных исходников в `platform_templates/ios/`. Подготовка должна сохранить Bundle Identifier, Info.plist usage descriptions, entitlements, AppIcon и настройки плагинов.

### 6.2 Подготовить зависимости и симулятор

```bash
flutter pub get
flutter devices
open -a Simulator
```

Если `flutter devices` показывает доступный iPhone Simulator:

```bash
flutter run -d <SIMULATOR_ID>
```

`<SIMULATOR_ID>` замени на реальный ID из вывода `flutter devices`.

### 6.3 Настроить подпись для физического устройства

Открой workspace:

```bash
open ios/Runner.xcworkspace
```

В Xcode выбери Runner → Signing & Capabilities, включи **Automatically manage signing**, выбери Team и проверь уникальный Bundle Identifier. Для запуска на физическом iPhone/iPad настрой Developer Mode и доверь сертификат на устройстве, когда iOS попросит.

Для личного тестирования на собственном устройстве Flutter описывает бесплатный Apple ID/personal team. Для публикации через App Store Connect/TestFlight потребуется членство Apple Developer Program, зарегистрированный Bundle ID и соответствующая подпись/provisioning.

### 6.4 Собрать iOS

Компиляция Release для устройства:

```bash
flutter build ios --release --no-pub
```

Создание архива и IPA для распространения:

```bash
flutter build ipa --release --no-pub
```

Ожидаемые результаты:

- Xcode archive: `build/ios/archive/`
- IPA: `build/ios/ipa/`

Перед отправкой в TestFlight/App Store проверь Signing, Bundle Identifier, version/build number, privacy usage descriptions и App Review requirements. Не коммить сертификаты, provisioning profiles, private keys или пароль keychain.

### 6.5 Проверки BLACK HYDRA на iOS

iOS пока считается целевой платформой, а не подтверждённой E2E-платформой. На реальном устройстве отдельно проверить:

- PIN gate и защищённое хранение;
- подключение HTTPS/WSS к домашнему HOST;
- back navigation/закрытие Remote Control без ловушки;
- просмотр экрана, сенсорное управление и клавиатуру;
- ограничения iOS на захват/трансляцию экрана и работу в фоне;
- микрофонные разрешения и двустороннее аудио;
- файлы, буфер обмена, переподключение и поворот экрана.

Не считай iOS готовой только потому, что `flutter build ios` завершился успешно. Плагины `flutter_webrtc` и platform-specific API требуют отдельной проверки на устройстве.

## 7. Что уже проверялось в текущей рабочей ветке

По последнему присланному полному отчёту от 4 декабря:

- `flutter test --no-pub --concurrency=1`: все 356 тестов прошли;
- анализ: 0 errors, 0 warnings; оставались infos (207 в lib и 30 в test), которые ваш verification script считает нефатальными;
- Android Release APK собрался;
- Linux Release bundle собрался;
- Linux executable запускался в smoke-test; завершение по таймауту 30 секунд было ожидаемым результатом smoke-test, а не падением приложения.

Это не подтверждает Windows/macOS/iOS E2E и не подтверждает физическую работу звука/WebRTC на всех платформах.

## 8. Домашняя схема соединения и сервисы

Сохранить действующий маршрут:

`Android/Windows/macOS/iOS client → HTTPS/WSS 443 → Caddy → 127.0.0.1:9090 → BLACK HYDRA HOST`

Не менять ради сборки `Caddyfile`, No-IP, порт `443` и текущий HOST `9090`. `8088` занят SearXNG. Если HOST остановлен, Caddy может вернуть 502 из-за отсутствия локального слушателя на 9090; это не доказывает, что TLS/Caddy сломан.

Для внешнего доступа используй только разрешённые сети и одобренные маршруты. Не добавляй маскировку трафика или обход политик сети.

## 9. Сводные артефакты

| Платформа | Артефакт | Где искать |
|---|---|---|
| Linux | `.tar.gz` всей bundle-папки | `~/BLACK_HYDRA_RELEASES/<version>/` |
| Android | `.apk` | `build/app/outputs/flutter-apk/` |
| Windows | `.zip` всей Release-папки | `~/BLACK_HYDRA_RELEASES/<version>/` на Windows |
| macOS | `.zip` с `.app` | `~/BLACK_HYDRA_RELEASES/<version>/` на Mac |
| iOS | `.ipa` | `build/ios/ipa/` на Mac |

Добавляй `SHA256SUMS` или `shasum -a 256` рядом с каждым внешним артефактом. Бинарные пакеты публикуй как assets GitHub Release, не в исходном Git tree.
