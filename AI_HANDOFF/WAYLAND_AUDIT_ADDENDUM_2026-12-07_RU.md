# Addendum: live CachyOS preflight and first-frame handoff patch (2026-12-07)

This addendum supersedes only the historical statements explicitly called out below; the original audit remains the initial +39 baseline.

## Live preflight from the user PC

- Plasma/KWin `6.8.3`, portal `xdg-desktop-portal-kde 6.8.3-1.1`.
- `wayland-info` directly listed `zkde_screencast_unstable_v1` version 6. This confirms the global is advertised in the real Wayland session. It does NOT prove a stream request succeeds or frames arrive.
- RemoteDesktop version 2, `AvailableDeviceTypes=7` (keyboard + pointer + touchscreen); ScreenCast version 6.
- `libei 1.6.0` is installed.
- KWin app-specific screencast desktop entry is absent. Existing application desktop entry has only `X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2`.
- `pacman -Qkk` reported zero modified files for `xdg-desktop-portal-kde` and `kpipewire`.
- Runtime logs include `-2 target not found`, `-2 unknown resource`, `-28 ENOSPC` on stream start, and SIGSEGV for installed `black_hydra` PID 603496. Full coredump backtrace is still required. `ENOSPC` is not yet proven to be actual filesystem exhaustion.

## KWin permission registration patch

A new script creates `~/.local/share/applications/com.blackhydra.black_hydra.kwin.desktop` with exact canonical, unquoted `Exec=` and `X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1`. Existing entries are backed up; installation is idempotent. The user installer invokes this script after installing the application.

This only registers KWin screen-capture permission. The +39 application still has no native KWin Screencast/PipeWire consumer and no EIS input backend.

## LIVE/JPEG handoff correction in source patch

The previous code stopped JPEG when the HOST PeerConnection/ICE state became connected and marked the client video ready as soon as `remoteRenderer.srcObject` was non-null. Neither proves that the client renderer received a video frame.

The patch now:

1. listens to `RTCVideoRenderer.onFirstFrameRendered` (supported in `flutter_webrtc 1.7.0`, including Linux native renderer event `didFirstFrameRendered`);
2. sets `HydraWebRtcSession.firstFrameRendered` only after that event;
3. keeps the client's JPEG image active until that boolean is true;
4. sends authenticated WebSocket event `webrtc_video_first_frame` to the HOST;
5. makes the HOST stop its JPEG timer only for an active session after that event;
6. resets the first-frame state on session reset/close;
7. updates the pure handoff contract test to ensure connection state/attached track alone cannot stop JPEG.

This addresses the premature JPEG→LIVE transition. It does not repair the capture source itself, Portal QML issues, DMA-BUF import crash, PipeWire `ENOSPC`, or ICE/TURN reachability.

## Validation status

- Shell registration script: `bash -n` passed; isolated fake-HOME test passed; repeated run backed up prior file and rewrote entry.
- Dart source was reviewed against `flutter_webrtc v1.7.0` API/source for `RTCVideoRenderer.onFirstFrameRendered` and Linux `didFirstFrameRendered` event.
- This environment has no Flutter/Dart SDK; `flutter analyze`, Dart tests, Linux build and live Wayland test have NOT been run. User must run them on CachyOS before installing a patched binary.
