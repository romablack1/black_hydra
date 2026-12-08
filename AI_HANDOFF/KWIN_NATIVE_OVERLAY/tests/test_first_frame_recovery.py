#!/usr/bin/env python3
from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "scripts/apply_kwin_runtime_recovery.py"
FIXTURE = ROOT / "tests/fixtures/runtime_recovery"


class FirstFrameAndKWinRecoveryTests(unittest.TestCase):
    def test_patch_adds_first_rendered_frame_gate_and_jpeg_recovery(self):
        with tempfile.TemporaryDirectory(prefix="bh-first-frame-recovery-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            shutil.copytree(FIXTURE, project)
            session = project / "lib/services/remote_webrtc_session.dart"
            host = project / "lib/services/host_server.dart"
            original_session = session.read_bytes()
            original_host = host.read_bytes()

            first = subprocess.run(
                [sys.executable, str(PATCHER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            self.assertIn("KWIN_RUNTIME_RECOVERY_PATCHED", first.stdout)

            session_text = session.read_text()
            self.assertIn("remoteRenderer.onFirstFrameRendered = _handleFirstFrameRendered", session_text)
            self.assertIn("bool get firstFrameRendered => _firstFrameRendered", session_text)
            self.assertIn("_firstFrameRendered = false", session_text)
            self.assertIn("onFirstFrameRendered?.call()", session_text)
            self.assertIn("_cancelNativeCaptureSubscription()", session_text)

            host_text = host.read_text()
            self.assertIn("session.onCaptureFailed = (reason)", host_text)
            self.assertIn("webrtc_video_first_frame", host_text)
            self.assertIn("Возвращаю JPEG preview", host_text)

            backups = list(project.glob("_kwin_runtime_recovery_backup_*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(
                (backups[0] / "lib/services/remote_webrtc_session.dart").read_bytes(),
                original_session,
            )
            self.assertEqual(
                (backups[0] / "lib/services/host_server.dart").read_bytes(),
                original_host,
            )

            second = subprocess.run(
                [sys.executable, str(PATCHER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_kwin_runtime_recovery_backup_*"))), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
