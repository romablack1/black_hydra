#!/usr/bin/env python3
from __future__ import annotations

import hashlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "patcher/apply_phase3_service_hash_hotfix.py"
KNOWN = "4ffb957f432b7a7c166b870c14799d1bcd1c5d884bf00a4e889f350fee9aea99"
EXPECTED = "f5a62f2fd25a57742057b72e9109c5ddb96d00519d5eae3bb07c1f33a6cfa4dd"


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


class Phase3ServiceHashHotfixTests(unittest.TestCase):
    def make_project(self, root: Path) -> tuple[Path, bytes]:
        patcher = root / "AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py"
        patcher.parent.mkdir(parents=True, exist_ok=True)
        content = (
            f'EXPECTED_SERVICE = "{EXPECTED}"\n'
            'EXPECTED_PLUGIN_CPP = "dummy"\n'
            'KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256 = "known-cpp"\n'
            'allowed = (\n'
            '            {EXPECTED_PLUGIN_CPP, KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256}\n'
            '            if path.name == "kde_remote_desktop_eis.cc" else {EXPECTED_SERVICE}\n'
            '        )\n'
        ).encode()
        patcher.write_bytes(content)
        return patcher, content

    def run_hotfix(self, project: Path) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--project", str(project)],
            capture_output=True, text=True, check=False,
        )

    def test_exact_hash_is_added_once_and_backup_is_created(self):
        with tempfile.TemporaryDirectory(prefix="bh-phase3-service-hotfix-") as temp_dir:
            project = Path(temp_dir)
            patcher, original = self.make_project(project)

            first = self.run_hotfix(project)
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            updated = patcher.read_text()
            self.assertIn(f'KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256 = "{KNOWN}"', updated)
            self.assertIn(
                "else {EXPECTED_SERVICE, KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256}",
                updated,
            )
            self.assertIn(f'EXPECTED_SERVICE = "{EXPECTED}"', updated)
            self.assertEqual(updated.count(KNOWN), 1)

            backups = list(project.glob("_phase3_service_hash_hotfix_backup_*/AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_bytes(), original)

            second = self.run_hotfix(project)
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_phase3_service_hash_hotfix_backup_*"))), 1)

    def test_unknown_patcher_revision_fails_closed(self):
        with tempfile.TemporaryDirectory(prefix="bh-phase3-service-hotfix-unknown-") as temp_dir:
            project = Path(temp_dir)
            patcher, original = self.make_project(project)
            patcher.write_text("EXPECTED_SERVICE = 'unknown'\n", encoding="utf-8")
            before = patcher.read_bytes()
            result = self.run_hotfix(project)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("No files changed", result.stderr)
            self.assertEqual(patcher.read_bytes(), before)
            self.assertEqual(len(list(project.glob("_phase3_service_hash_hotfix_backup_*"))), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
