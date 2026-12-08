# BLACK HYDRA — runtime-checklist Plasma Wayland

Этот список выполняется **после** успешного `run_all_validation.sh`. Компиляция — только предварительное условие, не доказательство работы KWin/PipeWire/EIS.

## 0. Однократная локальная подготовка на домашнем ПК

1. Установить только проверенный Release bundle через существующий installer с backup:

   ```bash
   PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
   bash "$PROJECT/scripts/install-linux-user.sh" "$PROJECT/build/linux/x64/release/bundle"
   ```

2. Проверить установленный desktop entry. В `Exec=` должен быть абсолютный путь к установленному бинарнику, а KWin key должен быть ровно таким:

   ```bash
   DESKTOP="$HOME/.local/share/applications/com.blackhydra.black_hydra.desktop"
   grep -E '^(Exec|X-KDE-Wayland-Interfaces)=' "$DESKTOP"
   ```

   Ожидается `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1` и `Exec="/home/.../.local/opt/black-hydra/black_hydra"` (путь зависит от HOME). KWin проверяет app-scoped desktop entry и executable. Если permission не подхватился, выйди из Plasma и войди снова.

3. Войти в ту же пользовательскую KDE Wayland-сессию и один раз выдать отдельное предварительное разрешение на EIS/RemoteDesktop:

   ```bash
   PROJECT="$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE"
   bash "$PROJECT/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" grant
   flatpak permission-show kde-authorized
   ```

   Это только `remote-desktop` permission для `com.blackhydra.black_hydra`. Отзыв:

   ```bash
   bash "$PROJECT/AI_HANDOFF/scripts/setup-kde-remote-desktop-preauth.sh" revoke
   ```

4. Запустить BLACK HYDRA из KDE menu (чтобы совпадал desktop identity), разблокировать PIN/AES-256-GCM vault и включить HOST. EIS не стартует, если vault заблокирован: приложению нужно безопасно прочитать/обновить одноразовый restore token.

Два разрешения независимы: KWin desktop key — видео; KDE `kde-authorized remote-desktop` + RemoteDesktop v2 — ввод. Нельзя считать, что одно выдаёт другое.

## A. Старт и реальный LIVE

- [ ] `XDG_SESSION_TYPE=wayland`, `WAYLAND_DISPLAY` задан, Plasma/KWin ожидаемой версии.
- [ ] HOST запущен, vault разблокирован, RemoteDesktop/EIS service сообщает active.
- [ ] Нажать `ЗАПУСТИТЬ LIVE` на клиенте.
- [ ] Убедиться, что прямой KWin Screencast создал PipeWire stream/node; не должно появиться лишнего generic ScreenCast picker при корректном KWin desktop permission.
- [ ] Проверить реальный первый кадр с ненулевой шириной/высотой и движущимся изображением.
- [ ] Убедиться, что JPEG preview остаётся до `RTCVideoRenderer.onFirstFrameRendered`, а не выключается при одном лишь PeerConnection/ICE.
- [ ] Проверить изображение на телефоне, оценить FPS/задержку/чёрные кадры.
- [ ] Штатно остановить LIVE; проверить, что JPEG снова показывается.
- [ ] Повторить 5 запусков/остановок.

## B. Аварийный recovery

- [ ] Безопасно воспроизвести отказ PipeWire stream (не завершать системные процессы KDE во время несохранённой работы).
- [ ] Проверить native `blackHydraKWinCaptureFailed` EventChannel event.
- [ ] Убедиться, что соответствующая WebRTC session закрылась и HOST вернулся в JPEG preview.
- [ ] Повторный Stop не падает и не зависает.
- [ ] LIVE можно запустить снова после recovery.

## C. EIS: клавиатура, мышь и touch

- [ ] Relative mouse move в Trackpad режиме.
- [ ] Direct absolute move и click на одном однозначном EIS region.
- [ ] Left/right/middle button press + release.
- [ ] Scroll.
- [ ] Клавиатура: обычные символы, UTF-8 text, Backspace, Enter, Shift/Ctrl/Alt; проверить отпускание клавиш.
- [ ] Проверить tap/swipe touch gesture на Android-клиенте, если его UI отправляет gesture message.
- [ ] Проверить завершение сессии во время удерживаемой клавиши/кнопки/touch: нативный worker должен очистить pressed state.
- [ ] На нескольких EIS regions абсолютный ввод должен безопасно отказывать, а не угадывать дисплей.

## D. Разрывы сети и жизненный цикл

- [ ] Оставить HOST и его EIS session работающими; отключить WebRTC/WSS клиент.
- [ ] Подключить клиента повторно: HOST не должен создавать вторую EIS session на каждый WSS reconnect; restore token должен использоваться только при новой portal session.
- [ ] Проверить повторное подключение после полного закрытия/запуска HOST: vault разблокирован, предыдущий токен восстановлен, новый токен сохранён.
- [ ] Проверить поведение при отказе Portal/KWin, отзыве permission, изменении конфигурации мониторов и потере restore token; новый prompt в этих случаях возможен.
- [ ] Проверить 10 циклов LIVE start/stop и FD/thread plateau.

## E. Реальные сети и телефон

- [ ] Realme 14T → домашний ПК по Wi-Fi.
- [ ] Realme 14T → домашний ПК по мобильной сети (Wi-Fi телефона выключен).
- [ ] Realme 14T → домашний ПК из Wi-Fi колледжа, если сеть не блокирует соединение.
- [ ] Переключение Wi-Fi → mobile data во время соединения и повторный connect.
- [ ] Проверить удалённые файлы и terminal только после аутентификации; terminal остаётся opt-in и требует master password.

## F. Отдельные вопросы, не предполагать, что они уже решены

- [ ] Проверить lock screen отдельно. EIS/KWin input на экране блокировки не гарантируется.
- [ ] Проверить рестарт xdg-desktop-portal / KWin и повторное восстановление токена.
- [ ] Проверить reboot/auto-login. Автозапуск HOST и безопасное автоматическое разблокирование PIN vault **не реализованы этим комплектом**; после reboot может понадобиться локально запустить приложение и разблокировать vault.
- [ ] Проверить мониторную конфигурацию. KWin backend пока выбирает первый `wl_output`; полноценный multi-monitor selection не сделан.

## Диагностика только для чтения

```bash
printf 'SESSION=%s WAYLAND=%s\n' "${XDG_SESSION_TYPE:-}" "${WAYLAND_DISPLAY:-}"
flatpak permission-show kde-authorized
pw-cli ls Node
busctl --user introspect org.freedesktop.portal.Desktop \
  /org/freedesktop/portal/desktop org.freedesktop.portal.RemoteDesktop
journalctl --user -b --since '-10 min' \
  | grep -Ei 'black.?hydra|screencast|pipewire|remote.?desktop|libei|portal|kwin' \
  | tail -n 250
```

## Условия финального вердикта

- [ ] Phase 3 RC=0: targeted analyze/tests + Debug + Release native objects.
- [ ] Phase 4 RC=0: full analyzer + full serial Flutter tests.
- [ ] Реальный KWin PipeWire кадр отображается на Realme 14T.
- [ ] Keyboard/mouse/touch и Stop/Disconnect/Reconnect проверены.
- [ ] 10 циклов не показывают монотонного FD/thread роста.
- [ ] Wi-Fi и mobile network проверены.
- [ ] Все непроверенные пункты явно перечислены с логом/причиной.

Только после этого решать, заменять ли установленную копию. Ни один phase runner не устанавливает приложение автоматически.
