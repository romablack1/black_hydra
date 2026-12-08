#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/fix_phase3_normalized_test_idempotence.py"
spec = importlib.util.spec_from_file_location("phase3_test_idempotence_fixer", SCRIPT)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
assert spec.loader is not None
spec.loader.exec_module(module)

OLD = module.OLD_BLOCK
SECOND_RUN = '''            second = subprocess.run(
                ["python3", str(PATCHER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_black_hydra_phase3_backup_*"))), 1)
'''


class Phase3NormalizedTestIdempotenceTests(unittest.TestCase):
    def test_exact_v5_block_is_replaced_and_repeat_is_noop(self):
        source = OLD + "\n" + SECOND_RUN
        patched, changed = module.patch_test(source)
        self.assertTrue(changed)
        self.assertIn(module.NEW_BLOCK, patched)
        self.assertIn("PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED", patched)
        again, changed_again = module.patch_test(patched)
        self.assertFalse(changed_again)
        self.assertEqual(again, patched)

    def test_unknown_test_revision_fails_closed(self):
        with self.assertRaisesRegex(RuntimeError, "no files changed"):
            module.patch_test("# unknown version\n")

    def test_new_block_accepts_both_first_run_states_and_zero_or_one_backup(self):
        self.assertIn("first_patched", module.NEW_BLOCK)
        self.assertIn("first_already", module.NEW_BLOCK)
        self.assertIn("self.assertEqual(len(backups), 0)", module.NEW_BLOCK)
        self.assertIn("expected_backup_count = 1 if first_patched else 0", module.NEW_BLOCK)
        self.assertIn("expected_backup_count)", module.NEW_SECOND_BACKUP)
        self.assertIn("if first_patched:", module.NEW_BLOCK)
        self.assertIn("else:", module.NEW_BLOCK)


if __name__ == "__main__":
    unittest.main(verbosity=2)
