#!/usr/bin/env python3
from __future__ import annotations

import hashlib
import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "patcher/apply_phase3_ui_hash_hotfix.py"
KNOWN_UI = "66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6"
EXPECTED_PATCHED_UI = "f492cf2d56af8d45d9792b6419bbe4051ab896d8d61fa550ce87ef8c695aa791"
OLD_SET = '''KNOWN_UI_BASE_SHA256 = {
    "36829ddc61c54a92ae223e5de65caf856055ccf1ee251482653c58971d42e8f7",
    "ae23ed14fd83f45b9d920d9c0475a747fe2a1271f6923e0b806cf61a981d85d4",
}'''
NEW_SET = '''KNOWN_UI_BASE_SHA256 = {
    "36829ddc61c54a92ae223e5de65caf856055ccf1ee251482653c58971d42e8f7",
    "ae23ed14fd83f45b9d920d9c0475a747fe2a1271f6923e0b806cf61a981d85d4",
    "66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6",
}'''
SERVICE = 'EXPECTED_SERVICE = "f5a62f2fd25a57742057b72e9109c5ddb96d00519d5eae3bb07c1f33a6cfa4dd"'
CPP = 'KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256 = "2273999ca3661762703474768cd65fb448cf04ce099a595214064b91e29ead5d"'


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


class Phase3UiHashHotfixTests(unittest.TestCase):
    def make_project(self, root: Path) -> tuple[Path, bytes]:
        patcher = root / "AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py"
        patcher.parent.mkdir(parents=True, exist_ok=True)
        original = (SERVICE + "\n" + CPP + "\n" + OLD_SET + "\n").encode()
        patcher.write_bytes(original)
        return patcher, original

    def run_hotfix(self, project: Path) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--project", str(project)],
            capture_output=True, text=True, check=False,
        )

    def test_exact_hash_is_added_once_and_backup_is_created(self):
        with tempfile.TemporaryDirectory(prefix="bh-phase3-ui-hotfix-") as temp_dir:
            project = Path(temp_dir)
            patcher, original = self.make_project(project)
            first = self.run_hotfix(project)
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            updated = patcher.read_text()
            self.assertIn(NEW_SET, updated)
            self.assertIn(SERVICE, updated)
            self.assertIn(CPP, updated)
            self.assertEqual(updated.count(KNOWN_UI), 1)

            backups = list(project.glob(
                "_phase3_ui_hash_hotfix_backup_*/AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py"
            ))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_bytes(), original)

            second = self.run_hotfix(project)
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_phase3_ui_hash_hotfix_backup_*"))), 1)

    def test_unknown_patcher_revision_fails_closed(self):
        with tempfile.TemporaryDirectory(prefix="bh-phase3-ui-hotfix-unknown-") as temp_dir:
            project = Path(temp_dir)
            patcher, _ = self.make_project(project)
            patcher.write_text("KNOWN_UI_BASE_SHA256 = {'unknown'}\n", encoding="utf-8")
            before = patcher.read_bytes()
            result = self.run_hotfix(project)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("No files changed", result.stderr)
            self.assertEqual(patcher.read_bytes(), before)
            self.assertEqual(len(list(project.glob("_phase3_ui_hash_hotfix_backup_*"))), 0)

    def test_actual_handoff_source_hash_and_patch_result(self):
        if PROJECT_SOURCE is None:
            self.skipTest("Pass --project to verify the exact handoff UI from the local project")
        ui = PROJECT_SOURCE / "lib/screens/remote_tools_screen.dart"
        patcher = PROJECT_SOURCE / "AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py"
        self.assertTrue(ui.is_file(), f"missing {ui}")
        self.assertTrue(patcher.is_file(), f"missing {patcher}")
        source_bytes = ui.read_bytes()
        self.assertIn(
            sha(source_bytes),
            (KNOWN_UI, "f492cf2d56af8d45d9792b6419bbe4051ab896d8d61fa550ce87ef8c695aa791"),
            "Only the exact original +39 UI or exact Phase-3 target is accepted",
        )

        spec = importlib.util.spec_from_file_location("phase3_normalized_input_for_ui_hotfix_test", patcher)
        self.assertIsNotNone(spec)
        self.assertIsNotNone(spec.loader)
        module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = module
        spec.loader.exec_module(module)

        self.assertIn(KNOWN_UI, module.KNOWN_UI_BASE_SHA256)
        original = source_bytes.decode("utf-8")
        patched = module.patch_ui(original)
        self.assertEqual(sha(patched.encode("utf-8")), EXPECTED_PATCHED_UI)
        self.assertEqual(patched.count("_webrtcSession.onFirstFrameRendered = ()"), 1)
        self.assertEqual(patched.count("_webrtcSession.firstFrameRendered"), 1)
        self.assertEqual(patched.count("_normalizedDesktopInputCoordinate("), 5)
        self.assertEqual(patched.count("_sendDirectClick(remote, 'left', surfaceSize)"), 1)
        self.assertEqual(patched.count("_sendDirectClick(remote, 'right', surfaceSize)"), 1)
        self.assertEqual(module.patch_ui(patched), patched)


PROJECT_SOURCE: Path | None = None


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description="Phase 3 UI hash hotfix regression tests")
    parser.add_argument("--project", type=Path, help="Current Phase-2-applied BLACK HYDRA project")
    args = parser.parse_args()
    if args.project is not None:
        PROJECT_SOURCE = args.project.expanduser().resolve()
    unittest.main(argv=[__file__], verbosity=2)
