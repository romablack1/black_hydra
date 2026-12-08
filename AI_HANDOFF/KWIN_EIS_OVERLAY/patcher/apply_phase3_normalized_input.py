#!/usr/bin/env python3
"""Apply Phase 3 normalized EIS input without replacing the user's whole UI file."""
from __future__ import annotations

import argparse
import hashlib
import shutil
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXPECTED_PLUGIN_CPP = "5d1bc1c7a9c336ac94d908b3651885ed8724bd691b018723bd3b5ddc93fb6dad"
# Exact Phase-2-repaired Part-2 source: only <ei.h> -> <libei.h> differs.
KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256 = "2273999ca3661762703474768cd65fb448cf04ce099a595214064b91e29ead5d"
TARGET_PLUGIN_CPP = (ROOT / "native/kde_remote_desktop_eis.cc").read_bytes()
EXPECTED_SERVICE = "f5a62f2fd25a57742057b72e9109c5ddb96d00519d5eae3bb07c1f33a6cfa4dd"
KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256 = "4ffb957f432b7a7c166b870c14799d1bcd1c5d884bf00a4e889f350fee9aea99"
TARGET_SERVICE = (ROOT / "application/lib/services/kde_remote_desktop_input.dart").read_bytes()
KNOWN_UI_BASE_SHA256 = {
    "36829ddc61c54a92ae223e5de65caf856055ccf1ee251482653c58971d42e8f7",
    "ae23ed14fd83f45b9d920d9c0475a747fe2a1271f6923e0b806cf61a981d85d4",
    "66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6",
}


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def atomic_write(path: Path, data: bytes) -> None:
    temp = path.with_name(path.name + ".blackhydra.tmp")
    temp.write_bytes(data)
    temp.replace(path)


def replace_once(src: str, old: str, new: str, label: str) -> str:
    if new in src:
        return src
    count = src.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected exactly one anchor, found {count}")
    return src.replace(old, new, 1)


def patch_host_server(src: str) -> str:
    src = replace_once(
        src,
        "          final result = await _moveMouseAbsolute(x, y);",
        "          final normalizedX = (message['normalizedX'] as num?)?.toInt();\n"
        "          final normalizedY = (message['normalizedY'] as num?)?.toInt();\n"
        "          final result = await _moveMouseAbsolute(\n"
        "            x, y, normalizedX: normalizedX, normalizedY: normalizedY);",
        "mouse_move_absolute normalized field extraction",
    )
    src = replace_once(
        src,
        "          final move = await _moveMouseAbsolute(\n"
        "            x.clamp(0, 50000).toInt(),\n"
        "            y.clamp(0, 50000).toInt(),\n"
        "          );",
        "          final normalizedX = (message['normalizedX'] as num?)?.toInt();\n"
        "          final normalizedY = (message['normalizedY'] as num?)?.toInt();\n"
        "          final move = await _moveMouseAbsolute(\n"
        "            x.clamp(0, 50000).toInt(),\n"
        "            y.clamp(0, 50000).toInt(),\n"
        "            normalizedX: normalizedX,\n"
        "            normalizedY: normalizedY,\n"
        "          );",
        "mouse_click_absolute normalized field extraction",
    )
    src = replace_once(
        src,
        "  Future<_CommandResult> _moveMouseAbsolute(int x, int y) async {",
        "  Future<_CommandResult> _moveMouseAbsolute(\n"
        "    int x,\n"
        "    int y, {\n"
        "    int? normalizedX,\n"
        "    int? normalizedY,\n"
        "  }) async {",
        "absolute input optional normalized API",
    )
    src = replace_once(
        src,
        "        if (_remoteDesktopInput.active) {\n"
        "          final accepted = await _remoteDesktopInput.moveAbsolute(x, y);",
        "        if (_remoteDesktopInput.active) {\n"
        "          final accepted = normalizedX != null && normalizedY != null &&\n"
        "                  normalizedX >= 0 && normalizedX <= 1000000 &&\n"
        "                  normalizedY >= 0 && normalizedY <= 1000000\n"
        "              ? await _remoteDesktopInput.moveAbsoluteNormalized(\n"
        "                  normalizedX, normalizedY)\n"
        "              : await _remoteDesktopInput.moveAbsolute(x, y);",
        "EIS uses normalized coordinates for current clients",
    )
    return src


def patch_ui(src: str) -> str:
    """Patch only input/first-frame anchors, preserving unrelated UI changes."""
    first_frame_callback = """    _webrtcSession.onFirstFrameRendered = () {
      final activeClient = _client;
      if (activeClient == null || !activeClient.isConnected) return;
      unawaited(
        activeClient
            .send(<String, Object?>{
              'type': 'webrtc_video_first_frame',
              'rendered': true,
            })
            .catchError((Object error) {
              if (mounted) {
                setState(
                  () => _webrtcStatus =
                      'Первый видеокадр получен, но HOST не уведомлён: $error',
                );
              }
            }),
      );
    };
"""
    src = replace_once(
        src,
        "    _webrtcSession.onStateChanged = () {\n",
        first_frame_callback + "    _webrtcSession.onStateChanged = () {\n",
        "notify HOST only after RTCVideoRenderer reports the first rendered frame",
    )
    src = replace_once(
        src,
        "          _webrtcSession.remoteRenderer.srcObject != null &&\n",
        "          _webrtcSession.remoteRenderer.srcObject != null &&\n"
        "          _webrtcSession.firstFrameRendered &&\n",
        "keep JPEG visible until a genuine decoded/rendered WebRTC frame",
    )
    helper = """  int _normalizedDesktopInputCoordinate(
    double pixel,
    int extent,
    double fallbackExtent,
  ) {
    final resolvedExtent = extent > 0 ? extent : fallbackExtent.round();
    if (resolvedExtent <= 1) return 0;
    return ((pixel / (resolvedExtent - 1)).clamp(0.0, 1.0) * 1000000).round();
  }

"""
    src = replace_once(
        src,
        "  double get _screenZoom =>",
        helper + "  double get _screenZoom =>",
        "normalized desktop coordinate helper",
    )
    src = replace_once(
        src,
        "      'x': remote.dx.round(),\n"
        "      'y': remote.dy.round(),\n"
        "    });\n  }",
        "      'x': remote.dx.round(),\n"
        "      'y': remote.dy.round(),\n"
        "      'normalizedX': _normalizedDesktopInputCoordinate(\n"
        "        remote.dx, _remoteScreenWidth, size.width),\n"
        "      'normalizedY': _normalizedDesktopInputCoordinate(\n"
        "        remote.dy, _remoteScreenHeight, size.height),\n"
        "    });\n  }",
        "send normalized coordinates with direct pointer move",
    )
    src = replace_once(
        src,
        "        _sendDirectClick(remote, 'left');",
        "        _sendDirectClick(remote, 'left', surfaceSize);",
        "left click passes rendered screen size",
    )
    src = replace_once(
        src,
        "          _sendDirectClick(remote, 'right');",
        "          _sendDirectClick(remote, 'right', surfaceSize);",
        "right click passes rendered screen size",
    )
    src = replace_once(
        src,
        "  void _sendDirectClick(Offset remote, String button) {",
        "  void _sendDirectClick(Offset remote, String button, Size surfaceSize) {",
        "direct click accepts source surface size",
    )
    src = replace_once(
        src,
        "            'y': remote.dy.round(),\n"
        "            'button': button,",
        "            'y': remote.dy.round(),\n"
        "            'normalizedX': _normalizedDesktopInputCoordinate(\n"
        "              remote.dx, _remoteScreenWidth, surfaceSize.width),\n"
        "            'normalizedY': _normalizedDesktopInputCoordinate(\n"
        "              remote.dy, _remoteScreenHeight, surfaceSize.height),\n"
        "            'button': button,",
        "send normalized coordinates with direct click",
    )
    required = (
        "_webrtcSession.onFirstFrameRendered = ()",
        "_webrtcSession.firstFrameRendered",
        "_normalizedDesktopInputCoordinate(",
        "'normalizedX': _normalizedDesktopInputCoordinate(",
        "'normalizedY': _normalizedDesktopInputCoordinate(",
        "_sendDirectClick(remote, 'left', surfaceSize)",
        "_sendDirectClick(remote, 'right', surfaceSize)",
    )
    missing = [marker for marker in required if marker not in src]
    if missing:
        raise RuntimeError("UI patch is incomplete; missing markers: " + ", ".join(missing))
    return src


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", required=True, type=Path)
    args = ap.parse_args()
    project = args.project.expanduser().resolve()
    plugin = project / "third_party/flutter_webrtc_local"
    pubspec = plugin / "pubspec.yaml"
    if not pubspec.is_file() or "version: 1.7.0" not in pubspec.read_text():
        raise RuntimeError("Требуется third_party/flutter_webrtc_local flutter_webrtc 1.7.0")

    targets: dict[Path, bytes] = {
        plugin / "common/cpp/src/kde_remote_desktop_eis.cc": TARGET_PLUGIN_CPP,
        project / "lib/services/kde_remote_desktop_input.dart": TARGET_SERVICE,
    }
    current: dict[Path, bytes] = {}
    for path, target in targets.items():
        if not path.is_file():
            raise RuntimeError(f"Не найден исходник Part 2: {path}")
        now = path.read_bytes()
        allowed = (
            {EXPECTED_PLUGIN_CPP, KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256}
            if path.name == "kde_remote_desktop_eis.cc" else {EXPECTED_SERVICE, KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256}
        )
        if now != target and digest(now) not in allowed:
            raise RuntimeError(
                f"Исходник отличается от проверенной версии; перезапись запрещена: {path}\n"
                f"current_sha256={digest(now)}"
            )
        current[path] = now

    ui = project / "lib/screens/remote_tools_screen.dart"
    if not ui.is_file():
        raise RuntimeError(f"Не найден remote-tools UI: {ui}")
    ui_bytes = ui.read_bytes()
    ui_hash = digest(ui_bytes)
    already_normalized = (
        "_normalizedDesktopInputCoordinate(" in ui_bytes.decode("utf-8", errors="replace")
        and "_webrtcSession.firstFrameRendered" in ui_bytes.decode("utf-8", errors="replace")
        and "_webrtcSession.onFirstFrameRendered" in ui_bytes.decode("utf-8", errors="replace")
    )
    if not already_normalized and ui_hash not in KNOWN_UI_BASE_SHA256:
        raise RuntimeError(
            "remote_tools_screen.dart не совпадает с одной из проверенных +39 ревизий; "
            "неизвестные изменения не перезаписываются.\n"
            f"current_sha256={ui_hash}"
        )
    patched_ui = patch_ui(ui_bytes.decode("utf-8")).encode("utf-8")
    targets[ui] = patched_ui
    current[ui] = ui_bytes

    host = project / "lib/services/host_server.dart"
    if not host.is_file():
        raise RuntimeError(f"Не найден HOST service: {host}")
    host_bytes = host.read_bytes()
    host_text = host_bytes.decode("utf-8")
    if "_remoteDesktopInput.moveAbsolute(x, y)" not in host_text and "_remoteDesktopInput.moveAbsoluteNormalized(" not in host_text:
        raise RuntimeError("HostServer не похож на версию после применения Part 2; отмена")
    patched_host = patch_host_server(host_text).encode()
    targets[host] = patched_host
    current[host] = host_bytes

    if all(current[path] == data for path, data in targets.items()):
        print("PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED")
        return 0

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = project / f"_black_hydra_phase3_backup_{stamp}"
    backup.mkdir(parents=True, exist_ok=False)
    try:
        for path, data in targets.items():
            rel = path.relative_to(project)
            destination = backup / rel
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, destination)
            atomic_write(path, data)
    except Exception:
        for path in targets:
            old = backup / path.relative_to(project)
            if old.exists():
                shutil.copy2(old, path)
        raise
    print(f"PHASE3_NORMALIZED_INPUT_PATCHED backup={backup}")
    print(f"REMOTE_TOOLS_UI_BASE_SHA256={ui_hash}")
    print(f"REMOTE_TOOLS_UI_PATCHED_SHA256={digest(patched_ui)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
