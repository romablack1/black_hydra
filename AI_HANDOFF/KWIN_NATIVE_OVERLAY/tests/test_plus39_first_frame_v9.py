#!/usr/bin/env python3
from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
PATCHER = SCRIPTS / "apply_kwin_runtime_recovery_v9.py"
REPAIR = SCRIPTS / "repair_phase3_first_frame_v9.py"
FIXTURE = ROOT / "tests/fixtures/runtime_recovery"

FIELD = "  bool _firstFrameRendered = false;\n"
CALLBACK = "  void Function()? onFirstFrameRendered;\n"
GETTER = "  bool get firstFrameRendered => _firstFrameRendered;\n"
ASSIGNMENT = "    remoteRenderer.onFirstFrameRendered = _handleFirstFrameRendered;\n"
HANDLER = "  void _handleFirstFrameRendered() {\n"

NEW_HANDLER = '''  void _handleFirstFrameRendered() {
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


def run(script: Path, project: Path, expect_ok: bool = True) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        [sys.executable, str(script), "--project", str(project)],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    if expect_ok and result.returncode != 0:
        raise AssertionError(result.stdout)
    if not expect_ok and result.returncode == 0:
        raise AssertionError("Expected script to fail closed, but it succeeded")
    return result


def make_project(root: Path) -> None:
    shutil.copytree(FIXTURE / "lib", root / "lib")
    scripts = root / "AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts"
    scripts.mkdir(parents=True)
    shutil.copy2(PATCHER, scripts / "apply_kwin_runtime_recovery.py")
    shutil.copy2(PATCHER, scripts / "apply_kwin_runtime_recovery_v9.py")


def assert_single_first_frame_contract(test: unittest.TestCase, project: Path) -> None:
    session = (project / "lib/services/remote_webrtc_session.dart").read_text()
    host = (project / "lib/services/host_server.dart").read_text()
    for token, label in (
        (FIELD, "state field"),
        (CALLBACK, "callback property"),
        (GETTER, "getter"),
        (ASSIGNMENT, "renderer registration"),
        (HANDLER, "callback handler"),
    ):
        test.assertEqual(session.count(token), 1, f"{label} must occur once")
    reset_start = session.index("  Future<void> _resetInternal() async {")
    reset_end = session.index("  Future<void> close()", reset_start)
    test.assertEqual(session[reset_start:reset_end].count("_firstFrameRendered = false;"), 1)
    test.assertEqual(session.count("          _firstFrameRendered = false;\n          remoteRenderer.srcObject = event.streams.first;\n"), 1)
    test.assertEqual(session.count("        remoteRenderer.onFirstFrameRendered = null;\n"), 1)
    test.assertIn("remoteRenderer.srcObject == null || _firstFrameRendered", session)
    test.assertIn("blackHydraKWinCaptureFailed", session)
    test.assertEqual(host.count("    session.onCaptureFailed = (reason) {\n"), 1)


class Plus39FirstFrameV9Tests(unittest.TestCase):
    def test_patch_and_second_run_do_not_duplicate_existing_plus39_lifecycle(self):
        with tempfile.TemporaryDirectory(prefix="bh-v9-plus39-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            make_project(project)

            first = run(PATCHER, project)
            self.assertIn("KWIN_RUNTIME_RECOVERY_PATCHED", first.stdout)
            assert_single_first_frame_contract(self, project)

            backup_count = len(list(project.glob("_kwin_runtime_recovery_backup_*")))
            second = run(PATCHER, project)
            self.assertIn("KWIN_RUNTIME_RECOVERY_ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_kwin_runtime_recovery_backup_*"))), backup_count)
            self.assertEqual(backup_count, 1)

    def test_repair_removes_exact_v8_duplicate_pattern_and_is_idempotent(self):
        with tempfile.TemporaryDirectory(prefix="bh-v9-repair-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            make_project(project)
            run(PATCHER, project)
            session_path = project / "lib/services/remote_webrtc_session.dart"
            session = session_path.read_text()

            # Re-create the exact duplicate insertions made by the V8 first-frame
            # patcher after the existing +39 implementation had already provided
            # these declarations and callback hooks.
            on_ice = "  void Function(Map<String, dynamic> candidate)? onIceCandidate;\n"
            self.assertEqual(session.count(on_ice), 1)
            session = session.replace(on_ice, on_ice + CALLBACK, 1)

            renderer_ready = "  bool get rendererReady => _rendererInitialized;\n"
            self.assertEqual(session.count(renderer_ready), 1)
            session = session.replace(renderer_ready, renderer_ready + GETTER, 1)

            init_original = (
                "    await remoteRenderer.initialize();\n"
                "    _rendererInitialized = true;\n"
                + ASSIGNMENT
            )
            init_v8 = (
                "    await remoteRenderer.initialize();\n"
                + ASSIGNMENT
                + "    _rendererInitialized = true;\n"
                + ASSIGNMENT
            )
            self.assertEqual(session.count(init_original), 1)
            session = session.replace(init_original, init_v8, 1)

            enqueue_anchor = "  Future<T> _enqueue<T>(Future<T> Function() operation) {\n"
            self.assertEqual(session.count(enqueue_anchor), 1)
            session = session.replace(enqueue_anchor, NEW_HANDLER + enqueue_anchor, 1)

            reset_anchor = "  Future<void> _resetInternal() async {\n    _closed = true;\n"
            self.assertEqual(session.count(reset_anchor), 1)
            session = session.replace(reset_anchor, reset_anchor + "    _firstFrameRendered = false;\n", 1)
            session_path.write_text(session)

            before = session_path.read_bytes()
            repaired = run(REPAIR, project)
            self.assertIn("V9_FIRST_FRAME_DUPLICATES_REPAIRED", repaired.stdout)
            assert_single_first_frame_contract(self, project)
            self.assertNotEqual(session_path.read_bytes(), before)

            after = session_path.read_bytes()
            second = run(REPAIR, project)
            self.assertIn("V9_FIRST_FRAME_DUPLICATE_REPAIR_ALREADY_APPLIED", second.stdout)
            self.assertEqual(session_path.read_bytes(), after)

    def test_repair_rejects_unknown_threefold_declaration_without_editing(self):
        with tempfile.TemporaryDirectory(prefix="bh-v9-unknown-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            make_project(project)
            run(PATCHER, project)
            session_path = project / "lib/services/remote_webrtc_session.dart"
            session = session_path.read_text()
            anchor = "  void Function(Map<String, dynamic> candidate)? onIceCandidate;\n"
            session = session.replace(anchor, anchor + CALLBACK + CALLBACK, 1)
            session_path.write_text(session)
            before = session_path.read_bytes()
            run(REPAIR, project, expect_ok=False)
            self.assertEqual(session_path.read_bytes(), before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
