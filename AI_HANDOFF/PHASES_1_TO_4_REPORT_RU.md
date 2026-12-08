# BLACK HYDRA 1.2.4+39 — отчёт состояния фаз 1–4 (08.12.2026)

## Пользовательские сборки

| Этап | Результат | Что подтверждено |
|---|---|---|
| Phase 1 — Dart API | **RC=0** | Generic fix, `flutter pub get`, targeted analyze, 3/3 EIS input tests |
| Phase 2 — KWin native build | **RC=0** | Linux Debug bundle, KWin C++ objects, Wayland protocol C object, resolved protocol interface symbol, plugin `.so` |
| Phase 3 — EIS + recovery + normalized input | **Ещё не RC=0** | Первый запуск и merge-hotfix остановились безопасно на `host_server.dart`; новая версия runner пропускает повторное Part 2 применение и проверяет Phase-2 state read-only |
| Phase 4 — full regression | **Не запускалась** | Ждёт успешной Phase 3 |

## Что добавлено к Phase 3 runner

- `verify_phase2_part2_ready.py`: проверяет уже установленный Part 2/EIS + CMake state без записи файлов.
- Не вызывает `apply_part2.py`, чтобы не переписывать host/CMake после успешной Phase 2.
- `apply_kwin_runtime_recovery.py`: передаёт native KWin capture failure в Dart через EventChannel, закрывает неудачную WebRTC session и возвращает JPEG preview.
- `RTCVideoRenderer.onFirstFrameRendered`: JPEG не должен выключаться при одном лишь создании PeerConnection/track; HOST уведомляется после реального отрисованного кадра.
- `apply_phase3_normalized_input.py`: отправляет нормализованные координаты Direct pointer/click; EIS переводит их в logical region coords и fail-closed при неоднозначном выборе региона.
- `apply_kwin_desktop_permission.py`: добавляет KWin-specific `.desktop` interface key и корректный абсолютный `Exec=` в Linux installer.
- `run_all_validation.sh`: запускает Phase 3 и Phase 4 одной командой, сохраняя отдельные логи каждой фазы.

## Локальные проверки этой сборки handoff

- 2 Phase2 Part2 preflight tests — PASS.
- 7 Part2 host merge tests — PASS, включая known Phase2 `host_server.dart` hash `8af104…` и сохранение recovery changes.
- 30 KWin source-contract checks в обновлённом наборе — PASS (базовый отдельно запускаемый suite в handoff сообщает 28, дополнительные linkage/compat тесты идут отдельно).
- KWin overlay apply/rollback — PASS.
- KWin runtime recovery fixture — PASS.
- First-frame recovery test — PASS.
- KWin desktop permission patcher test — PASS.
- Phase2 C/C++ only cstdint fixture — PASS.
- Wayland private-code C ABI smoke test — PASS.
- EIS native source contract и WebRTC generic regression — PASS.
- Phase3 normalized-input tests — 7/7 PASS, если передан проект для portable fixture.
- `python3 -m py_compile` всех Python files — PASS.
- `bash -n` phase runners — PASS.
- Отдельный Phase3 patch sequence на тестовой копии с известным Phase2 промежуточным состоянием — PASS: preflight → recovery → 7 normalized-input tests → normalized patch → KWin desktop permission.

## Не проверено

- Повторная пользовательская Phase 3 Debug + Release build (будет выполнена объединённым runner).
- Полный пользовательский Phase 4 analyze/test.
- Реальные KWin PipeWire buffers/serial/format/stride/FPS на Plasma 6.8.3.
- Реальный decoded WebRTC frame и автоматический возврат JPEG на отказе.
- Физическая клавиатура/мышь/touch через EIS и reconnect.
- 10+ повторных циклов с проверкой FD/thread plateau.
- Realme 14T и сети Wi-Fi/мобильная сеть/колледж.
- Lock screen/restart user session/Portal restart.

## Архитектурное уточнение

Основной путь для KDE — **прямой KWin Screencast v6 → PipeWire → I420 → существующий WebRTC video source**. Он не использует XDG ScreenCast chooser. Для удалённого ввода используется отдельная XDG RemoteDesktop v2 + EIS/libei session с KDE `kde-authorized` preauthorization и one-use `restore_token` rotation. Общая XDG ScreenCast + RemoteDesktop Portal session с `mapping_id` не является обязательной частью этого прямого KWin path; она относится к варианту, когда захват идёт через generic XDG ScreenCast Portal fallback.

Два permission независимы: `.desktop` `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1` выдаёт app-scoped KWin screen access, а `kde-authorized remote-desktop <app_id>` — предварительную авторизацию RemoteDesktop/EIS. Ни один не заменяет другой.

Не сделано: DMA-BUF zero-copy, полноценный multi-monitor/mapping, исправление системных Portal QML ошибок, бесшовная гарантия на lock screen, физические runtime/device tests.
