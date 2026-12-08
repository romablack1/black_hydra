#!/usr/bin/env python3
"""Verify that Phase 2 already contains the Part-2 RemoteDesktop/EIS layer.

Phase 3 must upgrade the known live workspace in place. Re-running the Part-2
installer over an already KWin/EIS-patched flutter_webrtc CMake project is not
safe: Phase 2 has already changed the CMake target and generated Wayland source.
This preflight is read-only and fails closed if any required integration marker
is absent.
"""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(condition: bool, message: str, failures: list[str]) -> None:
    if not condition:
        failures.append(message)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    failures: list[str] = []

    host = project / "lib/services/host_server.dart"
    storage = project / "lib/services/app_storage.dart"
    service = project / "lib/services/kde_remote_desktop_input.dart"
    plugin = project / "third_party/flutter_webrtc_local"
    eis_cpp = plugin / "common/cpp/src/kde_remote_desktop_eis.cc"
    eis_h = plugin / "common/cpp/include/kde_remote_desktop_eis.h"
    webrtc_h = plugin / "common/cpp/include/flutter_webrtc.h"
    webrtc_cc = plugin / "common/cpp/src/flutter_webrtc.cc"
    cmake = plugin / "linux/CMakeLists.txt"

    for path in (host, storage, service, eis_cpp, eis_h, webrtc_h, webrtc_cc, cmake):
        require(path.is_file(), f"Missing Phase-2/Part-2 file: {path}", failures)
    if failures:
        for item in failures:
            print(f"FAIL | {item}")
        return 2

    host_text = host.read_text(encoding="utf-8", errors="replace")
    storage_text = storage.read_text(encoding="utf-8", errors="replace")
    service_text = service.read_text(encoding="utf-8", errors="replace")
    eis_text = eis_cpp.read_text(encoding="utf-8", errors="replace")
    header_text = webrtc_h.read_text(encoding="utf-8", errors="replace")
    webrtc_text = webrtc_cc.read_text(encoding="utf-8", errors="replace")
    cmake_text = cmake.read_text(encoding="utf-8", errors="replace")

    require("_remoteDesktopInput = KdeRemoteDesktopInput()" in host_text,
            "HostServer does not own the RemoteDesktop/EIS service", failures)
    require("unawaited(_startRemoteDesktopInput())" in host_text,
            "HostServer does not start the independent EIS session", failures)
    require("_remoteDesktopInput.key(" in host_text and "_remoteDesktopInput.button(" in host_text,
            "HostServer key/button routes are missing", failures)
    require("readKdeRemoteDesktopRestoreToken" in storage_text and
            "saveKdeRemoteDesktopRestoreToken" in storage_text,
            "Encrypted restore-token vault methods are missing", failures)
    require("blackHydraRemoteDesktopStart" in webrtc_text and
            "blackHydraRemoteDesktopStop" in webrtc_text and
            "blackHydraRemoteDesktopSend" in webrtc_text and
            "blackHydraRemoteDesktopIsActive" in webrtc_text,
            "Native FlutterWebRTC MethodChannel dispatch is incomplete", failures)
    require("kde_remote_desktop_eis.h" in header_text and
            "kde_remote_desktop_eis_" in header_text,
            "FlutterWebRTC does not own the EIS native controller", failures)
    require("ConnectToEIS" in eis_text and "libei.h" in eis_text and
            "persist_mode" in eis_text and "restore_token" in eis_text,
            "Native EIS/RemoteDesktop v2 implementation is not the expected Phase-2 source", failures)
    require("../common/cpp/src/kde_remote_desktop_eis.cc" in cmake_text and
            "pkg_check_modules(LIBEI" in cmake_text and
            "pkg_check_modules(GIO_UNIX" in cmake_text and
            "BLACK_HYDRA_HAVE_KDE_EIS=1" in cmake_text,
            "Linux CMake target does not already compile/link the Phase-2 EIS backend", failures)
    require("zkde-screencast-unstable-v1-protocol.c" in cmake_text and
            "BLACK_HYDRA_KWIN_PROTOCOL_C" in cmake_text,
            "Phase-2 KWin Wayland protocol C translation unit is missing", failures)

    if failures:
        for item in failures:
            print(f"FAIL | {item}")
        print("PHASE2_PART2_PREFLIGHT_FAILED_NO_FILES_CHANGED")
        return 2

    print("PHASE2_PART2_ALREADY_APPLIED_CONFIRMED_SKIP_REAPPLICATION_OK")
    print(f"HOST_SERVER_SHA256={digest(host)}")
    print(f"EIS_NATIVE_SHA256={digest(eis_cpp)}")
    print("RESTORE_TOKEN_VAULT=OK")
    print("NATIVE_METHOD_CHANNEL=OK")
    print("EIS_CMAKE_TARGET=OK")
    print("KWIN_PROTOCOL_C_TARGET=OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
