#!/usr/bin/env python3
"""Fix the Phase-3 test to accept either a fresh patch or an already-patched copy.

The V5 test copies the user's *current* project into a temp tree. Once Phase 3
has applied successfully, the first invocation in that temp tree legitimately
returns ALREADY_APPLIED and creates no backup. The old assertion incorrectly
required PATCHED + one backup on every run.
"""
from __future__ import annotations

import argparse
import hashlib
import shutil
from datetime import datetime
from pathlib import Path

TEST_REL = Path("AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_normalized_input.py")
OLD_BLOCK = '''            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            self.assertIn("PHASE3_NORMALIZED_INPUT_PATCHED", first.stdout)

            backups = list(project.glob("_black_hydra_phase3_backup_*"))
            self.assertEqual(len(backups), 1)
            for path, old_bytes in before.items():
                saved = backups[0] / path.relative_to(project)
                self.assertTrue(saved.is_file(), f"missing backup for {path}")
                self.assertEqual(saved.read_bytes(), old_bytes, f"backup changed for {path}")
'''
NEW_BLOCK = '''            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            first_patched = "PHASE3_NORMALIZED_INPUT_PATCHED" in first.stdout
            first_already = "PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED" in first.stdout
            self.assertNotEqual(
                first_patched,
                first_already,
                "patcher must report exactly one valid state: " + first.stdout,
            )

            backups = list(project.glob("_black_hydra_phase3_backup_*"))
            if first_patched:
                self.assertEqual(len(backups), 1)
                for path, old_bytes in before.items():
                    saved = backups[0] / path.relative_to(project)
                    self.assertTrue(saved.is_file(), f"missing backup for {path}")
                    self.assertEqual(saved.read_bytes(), old_bytes, f"backup changed for {path}")
            else:
                # The test fixture was copied from an already Phase-3-patched
                # PROJECT_SOURCE. A no-op is correct and must not create backup.
                self.assertEqual(len(backups), 0)
                self.assertEqual(
                    (plugin / "common/cpp/src/kde_remote_desktop_eis.cc").read_bytes(),
                    (ROOT / "native/kde_remote_desktop_eis.cc").read_bytes(),
                )
                self.assertEqual(
                    (project / "lib/services/kde_remote_desktop_input.dart").read_bytes(),
                    (ROOT / "application/lib/services/kde_remote_desktop_input.dart").read_bytes(),
                )
            expected_backup_count = 1 if first_patched else 0
'''

OLD_SECOND_BACKUP = '            self.assertEqual(len(list(project.glob("_black_hydra_phase3_backup_*"))), 1)'
NEW_SECOND_BACKUP = '            self.assertEqual(len(list(project.glob("_black_hydra_phase3_backup_*"))), expected_backup_count)'



def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def patch_test(text: str) -> tuple[str, bool]:
    if NEW_BLOCK in text:
        return text, False
    if text.count(OLD_BLOCK) != 1:
        raise RuntimeError(
            "Phase-3 test does not match the reviewed V5 block exactly once; "
            "no files changed"
        )
    if text.count(OLD_SECOND_BACKUP) != 1:
        raise RuntimeError("Second-run backup assertion did not match exactly once; no files changed")
    updated = text.replace(OLD_BLOCK, NEW_BLOCK, 1).replace(OLD_SECOND_BACKUP, NEW_SECOND_BACKUP, 1)
    # Compile only the replacement method-body fragment, not the entire test
    # module (which starts with a future import and class indentation).
    compile(
        "def _fixture_test_block():\n"
        + "\n".join("    " + line for line in NEW_BLOCK.splitlines())
        + "\n",
        str(TEST_REL),
        "exec",
    )
    # Retain exact assertions that the second invocation is a no-op and that
    # the number of backups remains unchanged.
    if 'self.assertIn("PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED", second.stdout)' not in updated:
        raise RuntimeError("Second-run idempotence assertion was unexpectedly changed")
    if NEW_SECOND_BACKUP not in updated:
        raise RuntimeError("Second-run dynamic backup-count assertion anchor is missing")
    return updated, True


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", required=True, type=Path)
    args = ap.parse_args()
    project = args.project.expanduser().resolve()
    test_path = project / TEST_REL
    if not test_path.is_file():
        raise SystemExit(f"ERROR: Phase-3 normalized-input test missing: {test_path}")
    original = test_path.read_text(encoding="utf-8")
    updated, changed = patch_test(original)
    if not changed:
        print("PHASE3_NORMALIZED_INPUT_TEST_IDEMPOTENCE_ALREADY_FIXED")
        return 0

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = test_path.with_name(test_path.name + f".bak_phase3_idempotence_v8_{stamp}")
    shutil.copy2(test_path, backup)
    temp = test_path.with_name(test_path.name + ".v8.tmp")
    temp.write_text(updated, encoding="utf-8", newline="")
    temp.replace(test_path)
    compile(test_path.read_text(encoding="utf-8"), str(test_path), "exec")
    print(f"PHASE3_NORMALIZED_INPUT_TEST_IDEMPOTENCE_FIXED backup={backup}")
    print(f"TEST_SHA256={sha(test_path.read_bytes())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
