# BLACK HYDRA +39 — Part 2 RemoteDesktop/EIS: test report

## Executed in the packaging environment

| Check | Result |
|---|---|
| Part 2 native source-contract | PASS — `PART2_NATIVE_SOURCE_CONTRACT_OK` |
| Part 2 patcher apply/idempotency/rollback fixture | PASS — `PART2_PATCHER_ROLLBACK_FIXTURE_OK` |
| Part 1 source-contract | PASS — `KWIN_NATIVE_OVERLAY_CONTRACT_TESTS_OK (23 checks)` |
| Part 1 patcher + lifecycle auto-repair + rollback fixture | PASS — `KWIN_OVERLAY_PATCHER_AND_ROLLBACK_TESTS_OK` |
| Frame converter GCC C++17/Werror | PASS — `KWIN_FRAME_CONVERTER_TESTS_OK` |
| Frame converter Clang C++17/Werror | PASS — `KWIN_FRAME_CONVERTER_TESTS_OK` |
| Python patcher/test syntax | PASS — `python3 -m py_compile` |
| Bash build/rollback script syntax | PASS — `bash -n` |
| ZIP integrity | PASS — `unzip -tq` |

## API review

The implementation was cross-checked against the XDG RemoteDesktop v2 contract and libei 1.6.0 sender/region API documentation. This verifies the documented call sequence and API names, not a real D-Bus/EIS runtime.

## Not executed here

The packaging environment does not contain Flutter/Dart, GTK3, Wayland client, PipeWire, GIO/GIO Unix or libei development pkg-config modules. The new native KWin/EIS C++ translation units were not compiled or linked here; `flutter analyze`, `flutter test`, Linux Debug/Release and a real Plasma 6.8.3 Wayland runtime test were not run. The user's previously reported Debug `RC=0` was a pre-overlay baseline only.

## Scope and known limitations

- Part 1 provides KWin v6 capture and feeds frames into the existing libwebrtc source; Part 2 provides a separate RemoteDesktop v2/EIS session for input.
- The Part 2 input session uses `persist_mode=2` and accepts a rotated one-use token only after validating it; storage uses the existing AES-256-GCM vault and atomic file replacement.
- KWin screen capture and RemoteDesktop/EIS are separate sessions. A unified ScreenCast+RemoteDesktop portal session for non-KDE Portal fallback is not implemented in this package.
- First monitor only; no multi-monitor selector. CPU-mapped PipeWire buffers only; no DMA-BUF zero-copy.
- A failure after the first successful KWin frame is logged and capture is stopped; automatic JPEG-preview recovery is still pending.
- First permission can still prompt. KDE `kde-authorized` is optional backend-specific preauthorization, not a security bypass.
- No Android/Realme 14T device, Windows, macOS or iOS build/runtime verification.

**Conclusion:** source-contract and fixture checks pass. This is a source implementation package requiring native build and target-machine runtime verification, not a verified production release.
