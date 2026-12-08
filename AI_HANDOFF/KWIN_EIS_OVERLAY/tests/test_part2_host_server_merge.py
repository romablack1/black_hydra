#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "patcher/apply_part2.py"
BASE = ROOT / "tests/fixtures/project/lib/services/host_server.dart"
TARGET = ROOT / "application/lib/services/host_server.dart"
PLUS39 = ROOT / "tests/fixtures/host_server.part2_base_plus39.dart"

spec = importlib.util.spec_from_file_location("apply_part2", PATCHER)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
assert spec.loader is not None
spec.loader.exec_module(module)


class Part2HostServerThreeWayMergeTests(unittest.TestCase):
    def setUp(self):
        self.base = BASE.read_bytes()
        self.target = TARGET.read_bytes()

    def test_exact_base_merges_to_canonical_part2_target(self):
        merged = module.merge_host_server(self.base, self.base, self.target, Path("host_server.dart"))
        self.assertEqual(merged, self.target)

    def test_plus39_source_variant_keeps_existing_first_frame_handoff(self):
        current = PLUS39.read_bytes()
        merged = module.merge_host_server(current, self.base, self.target, Path("host_server.dart"))
        text = merged.decode()
        self.assertIn("isWebRtcVideoEstablished", text)
        self.assertIn("_hasEstablishedWebRtcVideo", text)
        self.assertIn("unawaited(_startRemoteDesktopInput())", text)
        self.assertIn("_remoteDesktopInput.moveAbsoluteNormalized(", text)

    def test_unrelated_local_edit_is_preserved(self):
        current = PLUS39.read_text()
        marker = "  void _addLog(String message, {String level = 'info'}) {\n"
        self.assertEqual(current.count(marker), 1)
        current = current.replace(marker, "  // LOCAL_PROJECT_PATCH_KEEP_ME\n" + marker, 1).encode()
        merged = module.merge_host_server(current, self.base, self.target, Path("host_server.dart"))
        text = merged.decode()
        self.assertIn("LOCAL_PROJECT_PATCH_KEEP_ME", text)
        self.assertIn("unawaited(_startRemoteDesktopInput())", text)

    def test_existing_capture_failure_recovery_is_preserved(self):
        current = PLUS39.read_text()
        anchor = "    session.onIceCandidate = (candidate) {\n"
        self.assertEqual(current.count(anchor), 1)
        recovery = (
            "    session.onCaptureFailed = (reason) {\n"
            "      _addLog('KWin capture failed: $reason', level: 'error');\n"
            "    };\n"
        )
        current = current.replace(anchor, recovery + anchor, 1).encode()
        merged = module.merge_host_server(current, self.base, self.target, Path("host_server.dart"))
        text = merged.decode()
        self.assertIn("session.onCaptureFailed = (reason)", text)
        self.assertIn("unawaited(_startRemoteDesktopInput())", text)
        self.assertIn("session.onIceCandidate = (candidate)", text)


    def test_known_previous_part2_intermediate_upgrades_exactly_to_phase3_target(self):
        previous_part2 = ROOT / "tests/fixtures/host_server.part2_previous_target.dart"
        current = previous_part2.read_bytes()
        self.assertEqual(module.sha(current), module.KNOWN_PART2_PRENORMALIZED_HOST_SHA256)
        self.assertEqual(module.sha(self.target), module.KNOWN_PHASE3_NORMALIZED_HOST_SHA256)

        # Exercise the actual prepare_application() decision used by run_phase_3.sh.
        with tempfile.TemporaryDirectory(prefix="bh-known-part2-host-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            for rel in (
                "lib/services/app_storage.dart",
                "lib/services/host_server.dart",
                "lib/screens/home_screen.dart",
            ):
                dest = project / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                if rel == "lib/services/host_server.dart":
                    dest.write_bytes(current)
                else:
                    dest.write_bytes((ROOT / "application" / rel).read_bytes())

            changes = module.prepare_application(project, ROOT)
            upgraded = changes[project / "lib/services/host_server.dart"]
            self.assertEqual(upgraded, self.target)
            upgraded_text = upgraded.decode()
            self.assertIn("normalizedX", upgraded_text)
            self.assertIn("moveAbsoluteNormalized(", upgraded_text)
            self.assertIn("unawaited(_startRemoteDesktopInput())", upgraded_text)

    def test_unknown_host_variant_is_not_silently_overwritten(self):
        previous_part2 = ROOT / "tests/fixtures/host_server.part2_previous_target.dart"
        current = previous_part2.read_bytes().replace(
            b"final result = await _moveMouseAbsolute(x, y);",
            b"final result = await _moveMouseAbsolute(x + 1, y); // conflicting local edit",
            1,
        )
        self.assertNotEqual(module.sha(current), module.KNOWN_PART2_PRENORMALIZED_HOST_SHA256)
        with tempfile.TemporaryDirectory(prefix="bh-unknown-host-") as temp_dir:
            project = Path(temp_dir) / "PROJECT_SOURCE"
            for rel in (
                "lib/services/app_storage.dart",
                "lib/services/host_server.dart",
                "lib/screens/home_screen.dart",
            ):
                dest = project / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(
                    current if rel == "lib/services/host_server.dart"
                    else (ROOT / "application" / rel).read_bytes()
                )
            with self.assertRaises(RuntimeError):
                module.prepare_application(project, ROOT)

    def test_conflicting_local_edit_fails_closed(self):
        current = self.base.replace(
            b"    Directory? dropDirectory,\n",
            b"    Directory? locallyChangedDropDirectory,\n",
            1,
        )
        with self.assertRaises(RuntimeError):
            module.merge_host_server(current, self.base, self.target, Path("host_server.dart"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
