#!/usr/bin/env python3
"""KWIN_RUNTIME_RECOVERY_V9 — BLACK HYDRA +39 KWin/PipeWire recovery patcher.

The +39 source already implements first-frame notifications. This patcher
extends that implementation instead of inserting duplicate declarations.
"""
from __future__ import annotations

import argparse
import datetime as dt
import shutil
from pathlib import Path

EVENT = "blackHydraKWinCaptureFailed"
# KWIN_RUNTIME_RECOVERY_V11_LAZY_EVENT_COMPAT


def replace_once(source: str, old: str, new: str, label: str) -> str:
    if new in source:
        return source
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected exactly one anchor, found {count}")
    return source.replace(old, new, 1)


def require_once(source: str, needle: str, label: str) -> None:
    count = source.count(needle)
    if count != 1:
        raise RuntimeError(f"{label}: expected exactly one declaration/anchor, found {count}")


def require_one_of_once(source: str, needles: tuple[str, ...], label: str) -> None:
    count = sum(source.count(needle) for needle in needles)
    if count != 1:
        raise RuntimeError(f"{label}: expected exactly one known declaration/anchor, found {count}")


def patch_remote_session(path: Path) -> None:
    src = path.read_text()
    src = replace_once(
        src,
        "import 'package:flutter_webrtc/flutter_webrtc.dart';\n",
        "import 'package:flutter_webrtc/flutter_webrtc.dart';\n"
        "import 'package:flutter_webrtc/src/native/event_channel.dart'\n"
        "    show FlutterWebRTCEventChannel;\n",
        "WebRTC native event stream import",
    )
    src = replace_once(
        src,
        "class HydraWebRtcSession {\n",
        "class HydraWebRtcSession {\n"
        "  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})\n"
        "    : _nativeEventsOverride = nativeEvents;\n\n"
        "  static const String _kwinCaptureFailedEvent = '" + EVENT + "';\n"
        "  final Stream<Map<String, dynamic>>? _nativeEventsOverride;\n"
        "  StreamSubscription<Map<String, dynamic>>? _nativeEventSubscription;\n"
        "  final Map<String, String> _pendingNativeCaptureFailures =\n"
        "      <String, String>{};\n"
        "  bool _nativeCaptureFailureReported = false;\n",
        "injectable native plugin event stream and capture failure state",
    )
    src = replace_once(
        src,
        "  void Function(Map<String, dynamic> candidate)? onIceCandidate;\n",
        "  void Function(Map<String, dynamic> candidate)? onIceCandidate;\n"
        "  void Function(String reason)? onCaptureFailed;\n",
        "capture failure callback",
    )
    # Subscribe before getDisplayMedia; keep the two-line generic call anchor
    # stable across flutter_webrtc versions used by the handoff.
    subscription = (
        "    _nativeCaptureFailureReported = false;\n"
        "    _pendingNativeCaptureFailures.clear();\n"
        "    _nativeEventSubscription ??= (\n"
        "      _nativeEventsOverride ??\n"
        "      FlutterWebRTCEventChannel.instance.handleEvents.stream\n"
        "    ).listen(\n"
        "      _handleNativeCaptureEvent,\n"
        "    );\n"
    )
    if subscription not in src:
        capture_anchor = "    try {\n      final stream = await navigator.mediaDevices.getDisplayMedia"
        count = src.count(capture_anchor)
        if count != 1:
            raise RuntimeError(
                "subscribe to native capture failures before requesting capture: "
                f"expected exactly one stable getDisplayMedia anchor, found {count}"
            )
        src = src.replace(capture_anchor, subscription + capture_anchor, 1)
    src = replace_once(
        src,
        "      _localStream = stream;\n      for (final track in stream.getVideoTracks()) {\n",
        "      _localStream = stream;\n"
        "      _consumePendingNativeCaptureFailures(stream);\n"
        "      for (final track in stream.getVideoTracks()) {\n",
        "consume native failure delivered before getDisplayMedia resolves",
    )
    src = replace_once(
        src,
        "      if (!_disposed) {\n        _lastError = error.toString();\n",
        "      if (_localStream == null) {\n"
        "        await _cancelNativeCaptureSubscription();\n"
        "      }\n"
        "      if (!_disposed) {\n        _lastError = error.toString();\n",
        "cancel native event subscription after failed capture startup",
    )
    marker = "  Future<void> _applyVideoSenderTuning(\n"
    handlers = '''  void _handleNativeCaptureEvent(Map<String, dynamic> envelope) {
    final dynamic payload = envelope[_kwinCaptureFailedEvent];
    if (payload is! Map) return;
    final trackId = payload['trackId']?.toString() ?? '';
    if (trackId.isEmpty || _nativeCaptureFailureReported) return;
    final reason = payload['reason']?.toString() ??
        'KWin/PipeWire capture stopped unexpectedly.';
    final stream = _localStream;
    if (stream == null) {
      _pendingNativeCaptureFailures[trackId] = reason;
      return;
    }
    if (!stream.getVideoTracks().any((track) => track.id == trackId)) return;
    _reportNativeCaptureFailure(reason);
  }

  void _consumePendingNativeCaptureFailures(MediaStream stream) {
    if (_nativeCaptureFailureReported) return;
    final activeTrackIds = stream.getVideoTracks().map((track) => track.id).toSet();
    for (final entry in _pendingNativeCaptureFailures.entries) {
      if (activeTrackIds.contains(entry.key)) {
        _reportNativeCaptureFailure(entry.value);
        break;
      }
    }
    _pendingNativeCaptureFailures.clear();
  }

  void _reportNativeCaptureFailure(String reason) {
    if (_nativeCaptureFailureReported || _disposed || _closed) return;
    _nativeCaptureFailureReported = true;
    _lastError = 'Native KWin/PipeWire capture failed: $reason';
    _connectionState = 'Ошибка захвата экрана';
    _notify();
    try {
      onCaptureFailed?.call(reason);
    } on Object catch (error) {
      _lastError = 'Ошибка обработки отказа захвата экрана: $error';
      _notify();
    }
  }

  Future<void> _cancelNativeCaptureSubscription() async {
    final subscription = _nativeEventSubscription;
    _nativeEventSubscription = null;
    _pendingNativeCaptureFailures.clear();
    if (subscription != null) await subscription.cancel();
  }

'''
    src = replace_once(src, marker, handlers + marker,
                       "native capture event handlers")
    src = replace_once(
        src,
        "  Future<void> _resetInternal() async {\n    _closed = true;\n",
        "  Future<void> _resetInternal() async {\n"
        "    _closed = true;\n"
        "    await _cancelNativeCaptureSubscription();\n"
        "    _nativeCaptureFailureReported = false;\n",
        "cancel subscription when session resets or closes",
    )
    path.write_text(src)


def patch_first_frame_lifecycle(path: Path) -> None:
    """Extend the existing +39 first-frame contract without duplicating it."""
    src = path.read_text()

    # These declarations and the renderer callback already exist in the exact
    # +39 source fixture. If they do not, fail closed: do not guess at a source
    # revision and do not silently insert a second lifecycle implementation.
    require_once(src, "  bool _firstFrameRendered = false;\n", "first-frame state field")
    require_once(src, "  void Function()? onFirstFrameRendered;\n", "first-frame callback field")
    require_once(src, "  bool get firstFrameRendered => _firstFrameRendered;\n", "first-frame getter")
    require_once(src, "    remoteRenderer.onFirstFrameRendered = _handleFirstFrameRendered;\n", "renderer callback registration")

    old_handler = '''  void _handleFirstFrameRendered() {
    if (_disposed || _closed || _firstFrameRendered) return;
    _firstFrameRendered = true;
    try {
      onFirstFrameRendered?.call();
    } on Object catch (error) {
      _lastError = 'Ошибка callback первого видеокадра: $error';
    }
    _notify();
  }

'''
    new_handler = '''  void _handleFirstFrameRendered() {
    if (_disposed || _closed || !_rendererInitialized ||
        remoteRenderer.srcObject == null || _firstFrameRendered) {
      return;
    }
    _firstFrameRendered = true;
    try {
      onFirstFrameRendered?.call();
    } on Object catch (error) {
      _lastError = 'Не удалось сообщить о первом видеокадре: $error';
    }
    _notify();
  }

'''
    if new_handler not in src:
        src = replace_once(src, old_handler, new_handler, "existing first-frame callback handler")
    else:
        require_once(src, new_handler, "guarded first-frame callback handler")

    # The +39 reset path already clears this flag. Confirm it occurs exactly
    # once inside _resetInternal instead of injecting another assignment.
    reset_start = src.find("  Future<void> _resetInternal() async {\n")
    reset_end = src.find("  Future<void> close()", reset_start)
    if reset_start < 0 or reset_end < 0:
        raise RuntimeError("first-frame reset: known _resetInternal/close anchors not found")
    reset_section = src[reset_start:reset_end]
    if reset_section.count("_firstFrameRendered = false;") != 1:
        raise RuntimeError(
            "first-frame reset: expected exactly one existing reset in _resetInternal"
        )

    # A new incoming stream starts a new first-frame wait even when a peer
    # connection is reused.
    track_anchor = (
        "      if (event.streams.isNotEmpty) {\n"
        "        try {\n"
        "          remoteRenderer.srcObject = event.streams.first;\n"
    )
    track_patched = (
        "      if (event.streams.isNotEmpty) {\n"
        "        try {\n"
        "          _firstFrameRendered = false;\n"
        "          remoteRenderer.srcObject = event.streams.first;\n"
    )
    if track_patched not in src:
        src = replace_once(src, track_anchor, track_patched, "reset first-frame gate for a new remote stream")
    else:
        require_once(src, track_patched, "new-stream first-frame reset")

    # Clear the renderer callback before the final native renderer disposal.
    dispose_anchor = (
        "    if (_rendererInitialized) {\n"
        "      try {\n"
        "        await remoteRenderer.dispose();\n"
    )
    dispose_patched = (
        "    if (_rendererInitialized) {\n"
        "      try {\n"
        "        remoteRenderer.onFirstFrameRendered = null;\n"
        "        await remoteRenderer.dispose();\n"
    )
    if dispose_patched not in src:
        src = replace_once(src, dispose_anchor, dispose_patched, "clear callback before renderer disposal")
    else:
        require_once(src, dispose_patched, "renderer callback disposal")

    require_once(src, "  void _handleFirstFrameRendered() {\n", "first-frame callback handler")
    require_once(src, "          _firstFrameRendered = false;\n          remoteRenderer.srcObject = event.streams.first;\n",
                 "new remote stream first-frame reset")
    require_once(src, "        remoteRenderer.onFirstFrameRendered = null;\n", "renderer callback detach")
    path.write_text(src)


def patch_host_server(path: Path) -> None:
    src = path.read_text()
    src = replace_once(
        src,
        "    session.onIceCandidate = (candidate) {\n",
        "    session.onCaptureFailed = (reason) {\n"
        "      if (!identical(_webrtcSessions[socket], session)) return;\n"
        "      _addLog(\n"
        "        'KWin/PipeWire LIVE-видеозахват завершился: $reason. Возвращаю JPEG preview.',\n"
        "        level: 'error',\n"
        "      );\n"
        "      unawaited(() async {\n"
        "        await _stopWebRtcSession(socket);\n"
        "        if (_clients.contains(socket)) {\n"
        "          _sendTo(socket, {\n"
        "            'type': 'webrtc_status',\n"
        "            'state': 'capture_failed',\n"
        "            'message': 'KWin/PipeWire остановил захват. JPEG preview восстановлен.',\n"
        "            'reason': reason,\n"
        "          });\n"
        "        }\n"
        "      }());\n"
        "    };\n"
        "    session.onIceCandidate = (candidate) {\n",
        "HOST handles runtime KWin failure and resumes JPEG preview",
    )
    path.write_text(src)


def _already_applied(session: str, host: str) -> bool:
    if EVENT not in session or "session.onCaptureFailed = (reason)" not in host:
        return False
    # Do not let the former weak substring check hide duplicate declarations.
    require_once(session, "  bool _firstFrameRendered = false;\n", "first-frame state field")
    require_once(session, "  void Function()? onFirstFrameRendered;\n", "first-frame callback field")
    require_once(session, "  bool get firstFrameRendered => _firstFrameRendered;\n", "first-frame getter")
    require_once(session, "  void _handleFirstFrameRendered() {\n", "first-frame handler")
    require_once(session, "    remoteRenderer.onFirstFrameRendered = _handleFirstFrameRendered;\n", "renderer callback registration")
    require_once(session, "        remoteRenderer.onFirstFrameRendered = null;\n", "renderer callback detach")
    require_once(session, "          _firstFrameRendered = false;\n          remoteRenderer.srcObject = event.streams.first;\n", "new stream reset")
    require_one_of_once(
        session,
        (
            "    _nativeEventSubscription ??= (\n"
            "      _nativeEventsOverride ??\n"
            "      FlutterWebRTCEventChannel.instance.handleEvents.stream\n"
            "    ).listen(\n"
            "      _handleNativeCaptureEvent,\n"
            "    );\n"
            ,
            "    _nativeEventSubscription ??= _nativeEvents.listen(\n"
        ),
        "native event subscription",
    )
    if "    _nativeEventSubscription ??= (\n" in session:
        require_once(
            session,
            "  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})\n"
            "    : _nativeEventsOverride = nativeEvents;\n",
            "lazy native-event constructor",
        )
        require_once(
            session,
            "  final Stream<Map<String, dynamic>>? _nativeEventsOverride;\n",
            "lazy native-event field",
        )
        ctor_start = session.find("  HydraWebRtcSession({")
        ctor_end = session.find("  static const String _kwinCaptureFailedEvent", ctor_start)
        if ctor_start < 0 or ctor_end < 0 or "FlutterWebRTCEventChannel.instance" in session[ctor_start:ctor_end]:
            raise RuntimeError("lazy native-event constructor still accesses platform EventChannel eagerly")
    require_once(host, "    session.onCaptureFailed = (reason) {\n", "HOST capture failure callback")
    return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, default=Path.cwd())
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    targets = [
        project / "lib/services/remote_webrtc_session.dart",
        project / "lib/services/host_server.dart",
    ]
    for target in targets:
        if not target.is_file():
            raise RuntimeError(f"Missing required source file: {target}")
    session_text = targets[0].read_text()
    host_text = targets[1].read_text()
    if _already_applied(session_text, host_text):
        print("KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = project / f"_kwin_runtime_recovery_backup_{stamp}"
    backup.mkdir(parents=True, exist_ok=False)
    for target in targets:
        destination = backup / target.relative_to(project)
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(target, destination)
    try:
        patch_remote_session(targets[0])
        patch_first_frame_lifecycle(targets[0])
        patch_host_server(targets[1])
        # Re-read and validate the final source before reporting success.
        if not _already_applied(targets[0].read_text(), targets[1].read_text()):
            raise RuntimeError("post-patch validation did not recognize complete recovery contract")
    except Exception:
        for target in targets:
            source = backup / target.relative_to(project)
            if source.exists():
                shutil.copy2(source, target)
        raise
    print(f"KWIN_RUNTIME_RECOVERY_PATCHED backup={backup}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
