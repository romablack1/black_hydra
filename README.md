<!-- BLACK HYDRA project overview -->
<p align="center">
  <img src="assets/brand/black_hydra_logo.png" alt="BLACK HYDRA" width="460">
</p>

<h1 align="center">BLACK HYDRA</h1>
<p align="center">
  Безопасный кроссплатформенный клиент и HOST для удалённого доступа к собственному компьютеру.
</p>
<p align="center">
  <img src="https://img.shields.io/badge/version-1.2.4%2B39-7c3aed" alt="Version 1.2.4+39">
  <img src="https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white" alt="Flutter 3.50+">
  <img src="https://img.shields.io/badge/Dart-3.14%2B-0175C2?logo=dart&logoColor=white" alt="Dart 3.14+">
  <img src="https://img.shields.io/badge/status-active%20development-orange" alt="Active development">
</p>

BLACK HYDRA — приложение на Flutter для подключения к своему компьютеру с другого устройства. В проекте есть два основных режима: **CLIENT** для подключения и **HOST** для предоставления удалённого доступа. Серверная часть встроена в приложение; отдельный обязательный облачный сервер не требуется.

> **Статус проекта:** активная разработка. Номер версии в `pubspec.yaml` — `1.2.4+39`. Некоторые нативные сценарии, особенно захват экрана и ввод в KDE Plasma Wayland, продолжают проходить интеграционную и end-to-end проверку. Наличие исходников или успешная компиляция не означает, что каждая функция уже проверена на каждом устройстве.

## Возможности

- **Удалённое управление:** клавиатура, указатель и платформенные способы ввода; на Android используются системные Accessibility-разрешения, на Linux Wayland — отдельная интеграция KDE RemoteDesktop/EIS.
- **Экран:** WebRTC LIVE-сеанс и JPEG preview как совместимый резервный канал. Реальная частота кадров и задержка зависят от устройства, сети и доступности нативного backend.
- **Файлы:** передача с возобновлением после сетевого обрыва, потоковая обработка больших файлов и HTTP Range для скачивания.
- **Буфер обмена и инструменты:** функции зависят от платформы и выданных пользователем разрешений.
- **Аудио:** отдельный PCM-путь для поддерживаемых сценариев; ограничения платформ описаны в документации.
- **Защита:** авторизованные подключения, токены, PIN и локальное AES-256-GCM-хранилище для защищённых данных.

## Платформы

| Платформа | Состояние |
|---|---|
| Android | Исходники и нативные сервисы в проекте; MediaProjection и Accessibility требуют явного разрешения пользователя |
| Linux | Desktop-сборка; отдельная работа над KDE Plasma Wayland / KWin Screencast / EIS |
| Windows | Исходники и PowerShell-скрипты сборки; сборка выполняется на Windows с соответствующим toolchain |
| macOS | Исходники и шаблоны сохранены; необходимы macOS и Xcode |
| iOS | Исходники и шаблоны сохранены; необходимы macOS, Xcode, подпись и проверка на реальном устройстве |

Папка платформы в репозитории означает наличие исходной реализации или шаблона, но не гарантирует полную функциональную совместимость и end-to-end тестирование всех возможностей.

## Быстрый старт

Требования: **Flutter 3.50+** и **Dart 3.14+**. Нативные зависимости для конкретной ОС перечислены в [руководстве по сборке](docs/BUILD_RU.md).

Из корня репозитория:

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test --no-pub --concurrency=1
```

Собрать платформы, доступные на текущем компьютере, одной командой:

```bash
bash scripts/build-all-platforms.sh
```

На CachyOS/Linux это собирает Linux x64 и Android APK/AAB. Результаты сохраняются в `dist/BLACK_HYDRA_<version>/`.

Полная сборка Linux, Android, Windows, macOS и iOS запускается через **GitHub → Actions → Build all platforms → Run workflow**. Jobs независимы: ошибка одной платформы не отменяет сборки остальных. Apple-пакеты unsigned: macOS — ZIP с `.app`, iOS — ZIP с `Runner.app`, не installable IPA. Подробности — в [руководстве по сборке](docs/BUILD_RU.md).

Нативные разрешения, WebRTC, звук, ввод и сетевое подключение необходимо отдельно проверять на целевых ОС и физических устройствах.

## Документация

- [Архитектура](docs/ARCHITECTURE_RU.md)
- [Сборка и платформы](docs/BUILD_RU.md)
- [Безопасность](docs/SECURITY_RU.md)
- [Режим HOST](docs/HOST_MODE_RU.md)
- [Сетевые диагностика и подключение](docs/NETWORK_DIAGNOSTICS_RU.md)
- [Аудиопоток](docs/AUDIO_STREAMING_STATUS_RU.md)
- [Передача больших файлов](docs/LARGE_FILE_TRANSFER_RU.md)
- [Разрешения KDE Wayland](docs/KWIN_WAYLAND_PERMISSION_SETUP_RU.md)
- [Текущий статус разработки 1.2.4+39](AI_HANDOFF/CURRENT_STATUS_RU_20261208.md)
- [История версий](docs/changelog/)

## Важные замечания по безопасности

- Встроенный HOST не заменяет TLS reverse proxy. Для доступа через Интернет используй HTTPS/WSS через настроенный reverse proxy или доверенную VPN-сеть.
- Не публикуй внутренний HTTP-порт HOST напрямую и не открывай служебные порты без необходимости.
- Не добавляй в Git токены, PIN, приватные ключи, файлы `.env` и персональные конфигурации.
- Системные разрешения Android, KDE и других ОС выдаются владельцем устройства; приложение не должно обходить эти механизмы.

## English

**BLACK HYDRA** is an actively developed Flutter remote-access application with CLIENT and HOST modes. It combines authenticated WebSocket control, WebRTC with a JPEG compatibility preview, resumable file transfer, platform-specific input, clipboard utilities and protected local storage.

Target platforms: Android, Linux, Windows, macOS and iOS. Platform source availability does not imply that every feature has been verified end to end. KDE Plasma Wayland capture and EIS input are still under integration validation. See the documentation above for build instructions, security notes and the current development status.
