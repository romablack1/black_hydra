# BLACK HYDRA 1.2.4+35

Cross-platform Flutter remote desktop client/host. The application shell has two modes only: **Client** (the former Remote Control screen, now Home) and **Server**. The old dashboard, saved-connections page and tools page are no longer in the primary navigation. Their source modules remain available but are not exposed as top-level destinations.

The client keeps the authenticated WebSocket control channel, trickle-ICE WebRTC negotiation, a 720p60 low-latency target profile (Linux now sends the legacy native capture constraints expected by flutter_webrtc 1.7.0), a one-second JPEG compatibility-preview scheduler, resumable file transfers, clipboard, keyboard and terminal. The paperclip is available from the remote-screen toolbar and Files tab on all five target platforms: Android/iOS use the native document picker; Linux/Windows/macOS use `file_picker 8.3.7`. Drag-and-drop uses the compatible `desktop_drop 0.8.4` API on Linux/Windows/macOS and Android preview; iOS keeps the native picker. Existing PCM audio paths are preserved with their documented platform restrictions. These are configuration targets, not guaranteed end-to-end latency or FPS.

## Linux/KDE note

The Linux runner is single-instance and the CMake bundle includes its KDE desktop metadata. Install with `scripts/install-linux-user.sh` and launch **BLACK HYDRA** from the KDE application menu for the correct portal app identity. Persistent XDG ScreenCast restore and Direct/libei input on Wayland are not implemented yet; see [the portal/video status](docs/PORTAL_DIRECT_AND_VIDEO_1.2.4+35_RU.md).

## Platforms

Android, Linux, Windows, macOS and iOS source directories are retained. The presence of a platform folder does not mean every feature has been end-to-end verified on that platform.

## Documentation

- [Client/server refocus](docs/CLIENT_SERVER_REFOCUS_1.2.4+27_RU.md)
- [UI regression fixes +29](docs/CLIENT_SERVER_TEST_FIXES_1.2.4+29_RU.md)
- [Connection error deduplication +30](docs/CLIENT_SERVER_TEST_FIXES_1.2.4+30_RU.md)
- [Low-latency streaming +32](docs/LOW_LATENCY_STREAMING_1.2.4+32_RU.md)
- [Linux portal, Direct and actual video FPS status +35](docs/PORTAL_DIRECT_AND_VIDEO_1.2.4+35_RU.md)
- [Dependency compatibility and drag-and-drop +34](docs/DEPENDENCY_FIX_1.2.4+34_RU.md)
- [Architecture](docs/ARCHITECTURE_RU.md)
- [Build](docs/BUILD_RU.md)
- [Security](docs/SECURITY_RU.md)
- [Host mode](docs/HOST_MODE_RU.md)
- [Audio streaming status](docs/AUDIO_STREAMING_STATUS_RU.md)
- [Large file transfer](docs/LARGE_FILE_TRANSFER_RU.md)

## Quick start

Run `flutter pub get`, then `flutter analyze` and `flutter test --no-pub --concurrency=1`. Build Linux/Android on the corresponding toolchain; build Windows on Windows. Real-device tests are required for video, audio, input latency and WAN connectivity.
