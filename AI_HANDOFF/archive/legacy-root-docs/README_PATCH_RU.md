# BLACK HYDRA +39 — KWin permission + LIVE first-frame handoff patch

Подготовлено по фактическому CachyOS/KDE Plasma 6.8.3 preflight от 2026-12-07.

## Что входит

1. `scripts/register-kwin-screencast-permission.sh` — создаёт отдельную user-level `.desktop` запись с точным unquoted canonical `Exec=` и `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`.
2. `scripts/register-kwin-screencast-permission.sh` — ручной prerequisite для будущего native KWin backend; текущему +39 он пока не нужен.
3. `lib/services/remote_webrtc_session.dart`, `lib/screens/remote_tools_screen.dart`, `lib/services/host_server.dart`, `lib/services/host_server_helpers.dart` — исправляют раннее переключение JPEG→LIVE. HOST прекращает JPEG только после сообщения от клиента о событии `RTCVideoRenderer.onFirstFrameRendered`, а не после `PeerConnection/ICE connected` или одного `srcObject`.
4. `test/extended/host_server_preview_lifecycle_test.dart` — обновлён контрактный тест handoff.
5. `scripts/diagnose-pipewire-enospc.sh` — read-only диагностика `ENOSPC`, PipeWire nodes/clients, лимитов FD, Portal journal и coredump.
6. `docs/` и `AI_HANDOFF/` — факты preflight и ограничения.

## Что НЕ входит

Этот патч **не реализует** native KWin Screencast→PipeWire frame consumer, не меняет Linux `flutter_webrtc` capturer, не реализует RemoteDesktop v2/EIS/libei input, не исправляет Portal QML ошибки, Mesa DMA-BUF crash или PipeWire `ENOSPC`, не добавляет TURN relay. Он не превращает +39 в готовое unattended LIVE приложение. Это точечные первые исправления/регистрация prerequisites.

## Применение

Распаковать содержимое поверх корня `BLACK_HYDRA_1.2.4+39_SOURCE` после резервного копирования заменяемых файлов. Ниже — пример команды, которую запускать, находясь в корне исходников:

```bash
PATCH="$HOME/Загрузки/BLACK_HYDRA_1.2.4+39_KWIN_LIVE_HANDOFF_PATCH_20261207.zip"
BACKUP="$HOME/BLACK_HYDRA_PATCH_BACKUP_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP"
for f in \
  lib/services/remote_webrtc_session.dart \
  lib/services/host_server.dart \
  lib/services/host_server_helpers.dart \
  lib/screens/remote_tools_screen.dart \
  test/extended/host_server_preview_lifecycle_test.dart; do
  mkdir -p "$BACKUP/$(dirname "$f")"
  cp -a -- "$f" "$BACKUP/$f"
done
unzip -oq "$PATCH" -d "$PWD"
printf 'Backup: %s\n' "$BACKUP"
```

Затем на домашнем CachyOS запустить:

```bash
bash -n scripts/install-linux-user.sh
bash -n scripts/register-kwin-screencast-permission.sh
bash -n scripts/diagnose-pipewire-enospc.sh
"$HOME/dev/flutter/bin/flutter" analyze
"$HOME/dev/flutter/bin/flutter" test \
  test/extended/host_server_preview_lifecycle_test.dart \
  test/extended/remote_webrtc_session_lifecycle_test.dart
```

**Не запускай release installer/build, если analyze или tests не прошли.** В этом окружении Flutter/Dart SDK отсутствует, поэтому Dart analyze/test и Linux build здесь не выполнялись.

## KWin Screencast permission — подготовлено, но пока НЕ запускать

Скрипт регистрации готов, однако **не запускай его на текущем +39**: в приложении ещё нет кода, который открывает `zkde_screencast_unstable_v1`. Создание permission entry сейчас ничего не починит и заранее расширит доступ к захвату экрана. Выполним его вместе с внедрением и smoke-test native KWin backend. Скрипт создаёт только app-specific permission для screen capture; он не разрешает ввод.

## Диагностика `-28 ENOSPC` и SIGSEGV

```bash
bash scripts/diagnose-pipewire-enospc.sh
```

Скрипт read-only; результат сохраняет в домашнюю папку. Он не перезапускает PipeWire/Portal/KWin и не изменяет настройки.
