# BLACK HYDRA — этап 1: Sunshine / Moonlight / scrcpy

Версия исходников: **1.2.4+21**. Это реализация Stage 1 из `BLACK_HYDRA_ARCHITECTURE_REVIEW_2026-12-03.md`, а не Release-сборка.

## Sunshine HOST

В `GameScreen` добавлены локальная диагностика Sunshine и чтение только безопасного allowlist параметров `sunshine.conf`: секреты, пароли и pairing PIN не выводятся. Linux проверяет пользовательские/systemd-службы и процесс; Windows/macOS — наличие исполняемого файла и процесса. На Linux `vainfo` ищет VA-API encode entrypoints H.264/HEVC/AV1. Это показывает возможности драйвера, а не доказывает, что Sunshine реально выбрал данный encoder или успешно запустил поток. Для Windows/macOS encoder status пока нужно смотреть в Sunshine.

### mDNS discovery (Linux)

На Linux используется Avahi DNS-SD browse для сервиса `_nvstream._tcp`. Парсер возвращает IPv4, hostname и SRV port; при выборе найденного хоста IP и SRV port передаются Moonlight PC CLI вместе. Этот порт относится к GameStream service, а не к веб-панели Sunshine. По умолчанию Web UI Sunshine обычно использует `47990`, GameStream control обычно `47989`, но при mDNS отображается объявленный SRV port. На CachyOS/Arch пакет `avahi` предоставляет `avahi-browse`; для локального discovery служба Avahi должна быть запущена:

```bash
sudo pacman -S avahi
sudo systemctl enable --now avahi-daemon.service
avahi-browse -rtp _nvstream._tcp
```

Если Avahi не видит устройства, проверь, что оба устройства в одном L2 сегменте/Wi-Fi сети, multicast не блокируется и другая служба mDNS (например, systemd-resolved) не конфликтует с Avahi. Discovery в BLACK HYDRA ограничен локальным mDNS; произвольные порты/подсети не сканируются. В +21 автоматический Avahi discovery подключён только на Linux. На Android/Windows/macOS используй встроенное обнаружение Moonlight или введи IP/DNS вручную.

Sunshine Web UI — админ-панель, а не видеопоток. Не публикуй её, ADB, Sunshine Admin или Moonlight service порты напрямую в Интернет. Для удалённого доступа сохраняй согласованную схему HTTPS/WSS через Caddy и разрешённый VPN/overlay.

## Moonlight CLIENT

На desktop `ConnectionService` обнаруживает Moonlight PC CLI, запускает управляемые команды и отображает stdout/stderr/exit code. Поддерживаемые команды официального Moonlight PC CLI 6.2.0:

```bash
moonlight pair 192.168.31.10
moonlight list 192.168.31.10
moonlight stream 192.168.31.10 Desktop --resolution 1920x1080 --fps 60 --bitrate 15000
```

`pair` открывает окно Moonlight и показывает PIN; PIN нужно ввести в Sunshine на HOST. `list` получает перечень приложений и помогает понять, завершено ли сопряжение. `stream` передаёт выбранное BLACK HYDRA качество в CLI в виде resolution/FPS/bitrate (bitrate — Kbps). Имя приложения должно совпадать с названием из Sunshine Applications. BLACK HYDRA управляет процессом CLI, но не реализует собственный streaming engine.

На Android запускается установленный Moonlight и адрес копируется в буфер обмена. Добавление хоста выполняется штатно кнопкой `+` внутри Moonlight; BLACK HYDRA не выдумывает неофициальный deep link и не обещает автоматическое pairing. В профиле качества на Android параметры пока являются подсказкой: их надо выбрать в Moonlight.

## scrcpy / ADB

MirrorScreen поддерживает ADB discovery, выбор serial, состояния `device` / `unauthorized` / `offline`, Wireless Debugging `adb pair` и `adb connect`, запуск и хранение процесса scrcpy, последние stdout/stderr, exit code, Stop и Restart с теми же параметрами. Включение audio forwarding оставлено по умолчанию; выключение добавляет `--no-audio`.

Передача аудио scrcpy зависит от Android: официальная документация указывает Android 11+; на Android 11 экран должен быть разблокирован в момент старта. Android 10 и ниже не поддерживает аудиозахват scrcpy. Изображение и звук здесь передаёт сам scrcpy, а не собственный аудиопротокол BLACK HYDRA.

Не открывай ADB 5555 или Wireless Debugging port в Интернет. Используй USB или штатное Android Wireless Debugging в доверенной локальной сети/VPN.

## Границы этапа

В +21 не реализованы управление настройками Sunshine через API, автоматический encoder switch, универсальное mDNS discovery на всех ОС, автоматический импорт хоста в Moonlight Android, встроенный GameStream/Moonlight engine, собственный H.264/WebRTC/Opus и TURN. Это не часть заявленной приёмки данного исходного обновления.

Микрофонный uplink Android → Linux, добавленный в экспериментальной +20, сохранён в базе +21, но относится к будущему Stage 4 и не засчитывается как завершение Stage 1.

**Проверки:** Dart/Flutter format/analyze/tests, Android Gradle, Linux Release, Windows/macOS сборки и E2E Sunshine/Moonlight/scrcpy в этом этапе подготовки не запускались. Contract tests добавлены, но ожидают выполнения на машине разработки после завершения этапов реализации.
