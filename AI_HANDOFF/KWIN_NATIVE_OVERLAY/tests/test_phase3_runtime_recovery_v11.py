#!/usr/bin/env python3
"""V11 regression tests for V9 recovery patcher + V10 lazy EventChannel."""
from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
PATCHER = SCRIPTS / "apply_kwin_runtime_recovery.py"
FIXTURE = ROOT / "tests/fixtures/runtime_recovery"

LAZY_SUBSCRIPTION = '''    _nativeEventSubscription ??= (
      _nativeEventsOverride ??
      FlutterWebRTCEventChannel.instance.handleEvents.stream
    ).listen(
      _handleNativeCaptureEvent,
    );
'''
LEGACY_SUBSCRIPTION = '''    _nativeEventSubscription ??= _nativeEvents.listen(
      _handleNativeCaptureEvent,
    );
'''
LAZY_CONSTRUCTOR = '''  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})
    : _nativeEventsOverride = nativeEvents;
'''
LAZY_FIELD = '  final Stream<Map<String, dynamic>>? _nativeEventsOverride;\n'
LEGACY_CONSTRUCTOR = '''  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})
    : _nativeEvents = nativeEvents ??
          FlutterWebRTCEventChannel.instance.handleEvents.stream;
'''
LEGACY_FIELD = '  final Stream<Map<String, dynamic>> _nativeEvents;\n'


def run_patcher(project: Path, expect_ok: bool = True) -> subprocess.CompletedProcess[str]:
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
        raise AssertionError("Expected recovery patcher to fail closed")
    return result


def make_project(root: Path) -> None:
    shutil.copytree(FIXTURE / "lib", root / "lib")


class RuntimeRecoveryV11Tests(unittest.TestCase):
    def test_new_recovery_patch_generates_lazy_channel_and_is_idempotent(self):
        with tempfile.TemporaryDirectory(prefix="bh-v11-lazy-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            make_project(project)

            first = run_patcher(project)
            self.assertIn("KWIN_RUNTIME_RECOVERY_PATCHED", first.stdout)
            session_path = project / "lib/services/remote_webrtc_session.dart"
            session = session_path.read_text(encoding="utf-8")
            self.assertIn(LAZY_CONSTRUCTOR, session)
            self.assertIn(LAZY_FIELD, session)
            self.assertIn(LAZY_SUBSCRIPTION, session)
            self.assertNotIn("_nativeEventSubscription ??= _nativeEvents.listen(", session)
            ctor_start = session.index("  HydraWebRtcSession({")
            ctor_end = session.index("  static const String _kwinCaptureFailedEvent", ctor_start)
            self.assertNotIn("FlutterWebRTCEventChannel.instance", session[ctor_start:ctor_end])
            self.assertEqual(session.count("FlutterWebRTCEventChannel.instance.handleEvents.stream"), 1)

            backups = list(project.glob("_kwin_runtime_recovery_backup_*"))
            self.assertEqual(len(backups), 1)
            second = run_patcher(project)
            self.assertIn("KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_kwin_runtime_recovery_backup_*"))), 1)

    def test_v10_lazy_state_is_recognized_without_modifying_dart_files(self):
        with tempfile.TemporaryDirectory(prefix="bh-v11-current-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            make_project(project)
            run_patcher(project)
            session_path = project / "lib/services/remote_webrtc_session.dart"
            session_before = session_path.read_bytes()
            host_path = project / "lib/services/host_server.dart"
            host_before = host_path.read_bytes()
            result = run_patcher(project)
            self.assertIn("KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED", result.stdout)
            self.assertEqual(session_path.read_bytes(), session_before)
            self.assertEqual(host_path.read_bytes(), host_before)

    def test_legacy_v9_state_is_still_accepted(self):
        with tempfile.TemporaryDirectory(prefix="bh-v11-legacy-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            make_project(project)
            run_patcher(project)
            session_path = project / "lib/services/remote_webrtc_session.dart"
            session = session_path.read_text(encoding="utf-8")
            self.assertEqual(session.count(LAZY_CONSTRUCTOR), 1)
            self.assertEqual(session.count(LAZY_FIELD), 1)
            self.assertEqual(session.count(LAZY_SUBSCRIPTION), 1)
            session = session.replace(LAZY_CONSTRUCTOR, LEGACY_CONSTRUCTOR, 1)
            session = session.replace(LAZY_FIELD, LEGACY_FIELD, 1)
            session = session.replace(LAZY_SUBSCRIPTION, LEGACY_SUBSCRIPTION, 1)
            session_path.write_text(session, encoding="utf-8")
            result = run_patcher(project)
            self.assertIn("KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED", result.stdout)

    def test_unknown_and_duplicate_subscriptions_fail_closed(self):
        for variant in ("unknown", "duplicate"):
            with self.subTest(variant=variant), tempfile.TemporaryDirectory(prefix="bh-v11-anchor-") as temp_dir:
                project = Path(temp_dir) / "PROJECT_SOURCE"
                make_project(project)
                run_patcher(project)
                session_path = project / "lib/services/remote_webrtc_session.dart"
                session = session_path.read_text(encoding="utf-8")
                if variant == "unknown":
                    session = session.replace(LAZY_SUBSCRIPTION, "    // unknown subscription variant\n", 1)
                    expected_count = "found 0"
                else:
                    session = session.replace(LAZY_SUBSCRIPTION, LAZY_SUBSCRIPTION + LAZY_SUBSCRIPTION, 1)
                    expected_count = "found 2"
                session_path.write_text(session, encoding="utf-8")
                before = session_path.read_bytes()
                failure = run_patcher(project, expect_ok=False)
                self.assertIn(f"expected exactly one known declaration/anchor, {expected_count}", failure.stdout)
                self.assertEqual(session_path.read_bytes(), before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
