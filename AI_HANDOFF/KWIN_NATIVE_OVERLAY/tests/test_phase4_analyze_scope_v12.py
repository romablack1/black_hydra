#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "scripts/patch_phase4_analyze_scope_v12.py"
spec = importlib.util.spec_from_file_location("phase4_scope_v12", PATCHER)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
assert spec.loader is not None
spec.loader.exec_module(module)


class Phase4AnalyzeScopeV12Tests(unittest.TestCase):
    def test_scopes_analyzer_preserving_flags_and_redirection(self):
        source = (
            "#!/usr/bin/env bash\n"
            "set -Eeuo pipefail\n"
            "flutter analyze --no-pub >> \"$LOG\" 2>&1\n"
            "ANALYZE_RC=$?\n"
        )
        result, changed = module.patch_text(source)
        self.assertTrue(changed)
        self.assertIn("flutter analyze lib test --no-pub >> \"$LOG\" 2>&1", result)
        self.assertIn("ANALYZE_RC=$?", result)
        again, changed_again = module.patch_text(result)
        self.assertFalse(changed_again)
        self.assertEqual(again, result)

    def test_scopes_multiline_command(self):
        source = "flutter analyze \\\n  --no-pub > \"$ANALYZE_LOG\" 2>&1\n"
        result, changed = module.patch_text(source)
        self.assertTrue(changed)
        self.assertIn("flutter analyze lib test \\\n", result)
        self.assertIn("  --no-pub > \"$ANALYZE_LOG\" 2>&1", result)

    def test_exact_already_scoped_command_is_noop(self):
        source = f"{module.MARKER}\nflutter analyze lib test --no-pub\n"
        result, changed = module.patch_text(source)
        self.assertFalse(changed)
        self.assertEqual(result, source)

    def test_rejects_multiple_analyze_commands(self):
        source = "flutter analyze --no-pub\nflutter analyze lib\n"
        with self.assertRaisesRegex(RuntimeError, "found 2"):
            module.patch_text(source)

    def test_rejects_partially_scoped_command(self):
        source = "flutter analyze lib --no-pub\n"
        with self.assertRaisesRegex(RuntimeError, "already has a target path"):
            module.patch_text(source)

    def test_unknown_no_command_fails_closed(self):
        with self.assertRaisesRegex(RuntimeError, "found 0"):
            module.patch_text("echo 'flutter analyze --no-pub'\n")


if __name__ == "__main__":
    unittest.main(verbosity=2)
