#!/usr/bin/env python3
from pathlib import Path
import unittest

AI = Path(__file__).resolve().parents[2]
RUNNER = AI / "scripts/run_phase_3.sh"
ALL_RUNNER = AI / "scripts/run_all_validation.sh"


class Phase3RunnerPreflightTests(unittest.TestCase):
    def test_phase3_verifies_existing_part2_and_never_reapplies_it(self):
        source = RUNNER.read_text(encoding="utf-8")
        verify = 'verify_phase2_part2_ready.py" --project "$PROJECT"'
        self.assertIn(verify, source)
        self.assertNotIn('python3 "$P2/patcher/apply_part2.py"', source)
        self.assertLess(source.index(verify), source.index('python3 "$P1/scripts/apply_kwin_runtime_recovery.py"'))
        self.assertLess(source.index('python3 "$P1/scripts/apply_kwin_runtime_recovery.py"'),
                        source.index('python3 "$P2/patcher/apply_phase3_normalized_input.py"'))
        self.assertLess(source.index('python3 "$P2/patcher/apply_phase3_normalized_input.py"'),
                        source.index('python3 "$P1/scripts/apply_kwin_desktop_permission.py"'))

    def test_one_shot_runner_executes_phase3_before_phase4(self):
        source = ALL_RUNNER.read_text(encoding="utf-8")
        self.assertIn('bash "$HERE/run_phase_3.sh" "$PROJECT"', source)
        self.assertIn('bash "$HERE/run_phase_4.sh" "$PROJECT"', source)
        self.assertLess(source.index('bash "$HERE/run_phase_3.sh"'),
                        source.index('bash "$HERE/run_phase_4.sh"'))


if __name__ == "__main__":
    unittest.main(verbosity=2)
