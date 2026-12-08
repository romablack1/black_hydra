#!/usr/bin/env python3
"""Fixture tests for the Dart-side KWin failure -> JPEG recovery patcher."""
from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "scripts/apply_kwin_runtime_recovery.py"
FIXTURE = ROOT / "tests/fixtures/runtime_recovery"

REMOTE_SESSION = '''
import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';
class HydraWebRtcSession {
  void Function(Map<String, dynamic> candidate)? onIceCandidate;
  Future<void> _startHostCapture({
    int frameRate = 60,
  }) async {
    try {
      final stream = await navigator.mediaDevices.getDisplayMedia(<
        String,
        dynamic
      >{'video': true});
      _localStream = stream;
      for (final track in stream.getVideoTracks()) {
        await peer.addTrack(track, stream);
      }
    } on Object catch (error) {
      if (!_disposed) {
        _lastError = error.toString();
        _connectionState = 'Error';
        _notify();
      }
      rethrow;
    }
  }
  Future<void> _applyVideoSenderTuning(
    dynamic p, {int frameRate = 60}) async {}
  Future<void> _resetInternal() async {
    _closed = true;
    _firstFrameRendered = false;
  }
  MediaStream? _localStream;
  dynamic peer;
  bool _disposed = false;
  bool _closed = false;
  bool _firstFrameRendered = false;
  String? _lastError;
  String _connectionState = '';
  void _notify() {}
}
'''

HOST_SERVER = '''
void attach(HydraWebRtcSession session) {
    session.onIceCandidate = (candidate) {
      send(candidate);
    };
}
'''


def run(project: Path, expect_ok: bool) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        [sys.executable, str(PATCHER), "--project", str(project)],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    if expect_ok and result.returncode != 0:
        raise AssertionError(result.stdout)
    if not expect_ok and result.returncode == 0:
        raise AssertionError("Expected patcher to fail but it succeeded")
    return result


def make_project(root: Path, host: str = HOST_SERVER) -> None:
    services = root / "lib/services"
    services.mkdir(parents=True)
    # Use the actual +39 source fixture: the previous tiny synthetic fixture
    # did not contain renderer lifecycle anchors and no longer represented the
    # patcher's real target.
    shutil.copy2(FIXTURE / "lib/services/remote_webrtc_session.dart",
                 services / "remote_webrtc_session.dart")
    (services / "host_server.dart").write_text(host)


def main() -> None:
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary) / "good"
        make_project(root)
        first = run(root, True)
        session = (root / "lib/services/remote_webrtc_session.dart").read_text()
        host = (root / "lib/services/host_server.dart").read_text()
        assert "blackHydraKWinCaptureFailed" in session
        assert "FlutterWebRTCEventChannel.instance.handleEvents.stream" in session
        assert "_pendingNativeCaptureFailures" in session
        assert "_cancelNativeCaptureSubscription" in session
        assert "onCaptureFailed?.call(reason)" in session
        assert "session.onCaptureFailed = (reason)" in host
        assert "await _stopWebRtcSession(socket)" in host
        assert "JPEG preview восстановлен" in host
        backup_count = len(list(root.glob("_kwin_runtime_recovery_backup_*")))
        second = run(root, True)
        assert "KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED" in second.stdout
        assert len(list(root.glob("_kwin_runtime_recovery_backup_*"))) == backup_count == 1

        bad = Path(temporary) / "bad"
        make_project(bad, host="void no_anchor() {}\n")
        original_session = (bad / "lib/services/remote_webrtc_session.dart").read_bytes()
        original_host = (bad / "lib/services/host_server.dart").read_bytes()
        failed = run(bad, False)
        assert "KWIN_RUNTIME_RECOVERY_PATCHED" not in failed.stdout
        assert (bad / "lib/services/remote_webrtc_session.dart").read_bytes() == original_session
        assert (bad / "lib/services/host_server.dart").read_bytes() == original_host
        assert len(list(bad.glob("_kwin_runtime_recovery_backup_*"))) == 1

    print("KWIN_RUNTIME_RECOVERY_PATCHER_TESTS_OK (idempotency + backup + rollback)")


if __name__ == "__main__":
    main()
