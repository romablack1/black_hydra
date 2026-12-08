# BLACK HYDRA +39 — Part 1 KWin native capture: test report

## Executed in the packaging environment

| Check | Result | Exact outcome |
|---|---|---|
| KWin source-contract checks | PASS | `KWIN_NATIVE_OVERLAY_CONTRACT_TESTS_OK (28 checks)` |
| Part 1 apply/idempotency/rollback fixture | PASS | `KWIN_OVERLAY_PATCHER_AND_ROLLBACK_TESTS_OK` |
| Stale lifecycle hook auto-repair fixture | PASS | Included in the Part 1 patcher fixture; verifies separate backup and idempotent second run |
| Runtime failure -> Dart/JPEG recovery patcher fixture | PASS | `KWIN_RUNTIME_RECOVERY_PATCHER_TESTS_OK`; idempotency, backup and rollback after partial failure |
| Runtime failure notification source contract | PASS | Native KWin callback posts `blackHydraKWinCaptureFailed` via `PostResult`/Flutter task runner |
| Python patcher/test syntax | PASS | `python3 -m py_compile` |
| I420 frame converter, GCC C++17 | PASS | `-Wall -Wextra -Werror -pedantic`; `KWIN_FRAME_CONVERTER_TESTS_OK` |
| I420 frame converter, Clang C++17 | PASS | `-Wall -Wextra -Werror -pedantic`; `KWIN_FRAME_CONVERTER_TESTS_OK` |
| ZIP integrity | PASS | `unzip -tq` |

## Not executed here

This environment has `cmake`, `pkg-config` and GCC/Clang, but does not have Flutter/Dart, `wayland-scanner`, or the GTK3/Wayland/PipeWire/GIO/libei development pkg-config modules. Therefore it was not possible to compile/link `kwin_screencast_capture.cc` against the real system libraries, build the full Flutter Linux plugin, or run the backend in a real KDE Wayland session.

The user-provided `flutter build linux --debug RC=0` was run before applying these overlays; it is a baseline only, not a successful build of this backend.

## Functional scope and remaining limits

- The source path is KWin v6 `serial` -> PipeWire `PW_KEY_TARGET_OBJECT` -> validated mapped BGRA/BGRx/RGBA/RGBx -> I420 -> existing libwebrtc `RTCVideoSource::OnCapturedFrame()`. CMake source dependency, SPA C++ POD args, and failure-event recovery path are now hardened in this checkpoint.
- The frame converter is compiled/tested independently; the full KWin/PipeWire transport is not yet compiled or runtime-tested.
- First `wl_output` only; no monitor chooser. CPU-mapped buffers only; DMA-BUF zero-copy is not implemented.
- HOST `getDisplayMedia` path is for `audio:false`; system-audio loopback remains separate.
- Runtime failure after the first real frame now sends a native EventChannel notification. The Dart session maps it to the active media track, and HOST closes the WebRTC session and resumes JPEG preview. This is source/fixture-tested only; the live PipeWire-to-Dart-to-WebSocket transition remains unverified.

**Conclusion:** source, patcher/rollback fixture and frame converter are checked. Do not treat this as a verified release or as proof that KWin LIVE already works on the target machine.
